// OpenCode server part of the job-stream plugin: OpenCode's counterpart of a
// Claude Code Monitor. When a tool call in a session starts a `job-log` job
// (its result names the job's log, also from inside a Code Mode script) or a
// Rex terminal (its result names the block), the plugin follows it and keeps
// its latest lines for the TUI part (tui.tsx), which shows them above the
// session's composer. A line that needs the agent (DONE, BLOCKED, or ALARM)
// becomes a synthetic message that wakes the session; routine lines never
// reach the transcript.
//
// Nothing is polled. One `xs cat --follow` per server reads cross.stream:
// job-runner appends `job.<uuid>.start`, `.status` (each OSC 7501 report as
// it is written) and `.done`, and rex-xs appends `rex.block.exited` when a
// Rex terminal's command ends. A job registered after some of its frames
// passed reads what it missed from its files once. Jobs of the ci MCP server,
// which writes no frames, are still followed with watch-job.
//
// The jobs being followed, and the last frame read, are kept in the plugin's
// storage, so a server restart follows them again from where it stopped.
import { spawn, type ChildProcess } from "node:child_process";
import { existsSync, readFileSync } from "node:fs";
import { createInterface } from "node:readline";
import { Plugin } from "@opencode/plugin";
import * as M from "./model";
import { JobStream } from "./rpc";
import tools from "./tools";

const PREFIX = "job/";
const CURSOR = "cursor";
const RESPAWN_MS = 5_000;
/** How long a named log may go without its LOG.job.nuon before it is dropped. */
const PENDING_MS = 60_000;

type Kind = "job" | "block" | "ci";

interface Follow {
  readonly sessionID: string;
  /** The log for a job, the block ID for a Rex terminal. */
  readonly key: string;
  readonly kind: Kind;
  title: string;
  lines: string[];
  done: boolean;
  failed: boolean;
  finishedAt?: number;
  lastAlarm?: number;
  /** A job's cross.stream topic, `job.<uuid>`, once known. */
  topic?: string;
  /** The Rex block a job runs in, or the block followed. */
  block?: string;
  startedMs?: number;
  /** watch-job, for a ci job. */
  child?: ChildProcess;
  readonly owner: symbol;
}

interface Saved {
  readonly sessionID: string;
  readonly key: string;
  readonly kind: Kind;
}

interface Shared {
  readonly follows: Map<string, Follow>;
  readonly byTopic: Map<string, Follow>;
  readonly byBlock: Map<string, Follow>;
  reader?: ChildProcess;
}

// One registry for the server process, so two locations loading the plugin
// never follow the same job twice.
const shared: Shared = ((
  globalThis as { __dotfilesJobStream2?: Shared }
).__dotfilesJobStream2 ??= {
  follows: new Map(),
  byTopic: new Map(),
  byBlock: new Map(),
});

function store(): string {
  return (
    process.env["XS_ADDR"] ??
    `${process.env["HOME"] ?? ""}/.local/share/cross.stream/store`
  );
}

function read(path: string): string | undefined {
  try {
    return readFileSync(path, "utf8");
  } catch {
    return undefined;
  }
}

/** A ci MCP job's `log` beside its meta.json, which writes no frames. */
function isCiLog(log: string): boolean {
  return (
    log.endsWith("/log") &&
    existsSync(`${log.slice(0, -"log".length)}meta.json`)
  );
}

function view(follow: Follow): M.JobView {
  return {
    log: follow.key,
    title: follow.title,
    lines: follow.lines.slice(-M.SHOW_LINES),
    done: follow.done,
    failed: follow.failed,
    ...(follow.finishedAt !== undefined && { finishedAt: follow.finishedAt }),
  };
}

export default Plugin.define({
  id: "dotfiles.job-stream",
  async setup(ctx) {
    const owner = Symbol("job-stream");

    const registration = await ctx.rpc.register(JobStream, {
      jobs: async (input) => {
        const { sessionID } = input as { sessionID: string };
        const jobs = [...shared.follows.values()]
          .filter((follow) => follow.sessionID === sessionID)
          .map(view);
        return JSON.parse(JSON.stringify({ jobs })) as Record<string, unknown>;
      },
    });

    const changed = (sessionID: string) =>
      void registration.events
        .emit("changed", { sessionID })
        .catch(() => undefined);

    const key = (name: string) => `${PREFIX}${encodeURIComponent(name)}`;

    async function wake(follow: Follow, line: string, kind: M.WakeKind) {
      if (kind === "alarm") {
        const now = Date.now();
        if (
          follow.lastAlarm !== undefined &&
          now - follow.lastAlarm < M.ALARM_QUIET_MS
        )
          return;
        follow.lastAlarm = now;
      }
      const { text, description } = M.notice(
        { log: follow.kind === "block" ? `Rex ${follow.key}` : follow.key, title: follow.title, lines: follow.lines },
        line,
        kind,
      );
      await ctx.session
        .synthetic({ sessionID: follow.sessionID, text, description })
        .catch((error: unknown) =>
          console.error("job-stream: notice failed", error),
        );
    }

    /** Shows a line, and wakes the session when it asks to. */
    function say(follow: Follow, line: string, kind?: M.WakeKind) {
      if (follow.done) return;
      follow.lines = M.keep(follow.lines, line);
      if (kind !== undefined) void wake(follow, line, kind);
      changed(follow.sessionID);
    }

    function finish(follow: Follow, line: string) {
      if (follow.done) return;
      say(follow, line, "done");
      follow.done = true;
      follow.failed = M.failed(line);
      follow.finishedAt = Date.now();
      follow.child = undefined;
      if (follow.topic !== undefined) shared.byTopic.delete(follow.topic);
      if (follow.block !== undefined) shared.byBlock.delete(follow.block);
      void ctx.storage.remove(key(follow.key)).catch(() => undefined);
      changed(follow.sessionID);
    }

    function remember(follow: Follow) {
      void ctx.storage
        .set(key(follow.key), {
          sessionID: follow.sessionID,
          key: follow.key,
          kind: follow.kind,
        } satisfies Saved)
        .catch(() => undefined);
    }

    function blank(sessionID: string, name: string, kind: Kind): Follow {
      return {
        sessionID,
        key: name,
        kind,
        title: kind === "block" ? name : M.basename(name),
        lines: [],
        done: false,
        failed: false,
        owner,
      };
    }

    /** Ties a job to its topic and block, from LOG.job.nuon once it exists. */
    function bind(follow: Follow): boolean {
      const text = read(`${follow.key}.job.nuon`);
      if (text === undefined) return false;
      const job = M.parseJobFile(text);
      follow.title = M.jobTitle(job, M.basename(follow.key));
      if (job.startedMs !== undefined) follow.startedMs = job.startedMs;
      if (job.topic !== undefined) {
        follow.topic = job.topic;
        shared.byTopic.set(job.topic, follow);
      }
      if (job.block !== undefined) {
        follow.block = job.block;
        // The job's own end supersedes its terminal's exit.
        shared.byBlock.delete(job.block);
        shared.byBlock.set(job.block, follow);
      }
      return job.topic !== undefined;
    }

    /** What a job registered late missed: its reports so far, and its end. */
    function catchUp(follow: Follow) {
      for (const line of (read(`${follow.key}.status.jsonl`) ?? "").split("\n")) {
        if (line.trim() === "") continue;
        try {
          const shown = M.statusLine(JSON.parse(line) as M.Status);
          if (shown !== undefined) follow.lines = M.keep(follow.lines, shown.line);
        } catch {
          // a partial line is the runner still writing it
        }
      }
      const done = read(`${follow.key}.done.nuon`);
      if (done !== undefined)
        finish(follow, M.doneLine(M.parseDoneFile(done), follow.startedMs, Date.now()));
    }

    function forget(follow: Follow) {
      if (shared.follows.get(follow.key) === follow) shared.follows.delete(follow.key);
      void ctx.storage.remove(key(follow.key)).catch(() => undefined);
      changed(follow.sessionID);
    }

    function followJob(sessionID: string, log: string) {
      const existing = shared.follows.get(log);
      if (existing !== undefined && !existing.done) return;
      const follow = blank(sessionID, log, "job");
      shared.follows.set(log, follow);
      remember(follow);
      if (bind(follow)) catchUp(follow);
      else
        // job-log names the log before its runner writes LOG.job.nuon; a log
        // that never gets one belongs to no job.
        setTimeout(() => {
          if (follow.topic === undefined && !follow.done && !bind(follow)) forget(follow);
        }, PENDING_MS);
      changed(sessionID);
    }

    function followBlock(sessionID: string, block: string) {
      // A job's own block, or one already followed.
      if (shared.byBlock.has(block)) return;
      const existing = shared.follows.get(block);
      if (existing !== undefined && !existing.done) return;
      const follow = blank(sessionID, block, "block");
      follow.block = block;
      shared.follows.set(block, follow);
      shared.byBlock.set(block, follow);
      remember(follow);
      changed(sessionID);
    }

    function followCi(sessionID: string, log: string) {
      const existing = shared.follows.get(log);
      if (existing !== undefined && !existing.done) return;
      const follow = blank(sessionID, log, "ci");
      shared.follows.set(log, follow);
      remember(follow);
      const child = spawn(tools.watchJob, [log], { stdio: ["ignore", "pipe", "pipe"] });
      follow.child = child;
      child.on("error", (error) =>
        finish(follow, `✗ DONE lost: watch-job failed to start: ${error.message}`),
      );
      createInterface({ input: child.stdout! }).on("line", (line) => {
        const name = M.title(line);
        if (name !== undefined) {
          follow.title = name;
          changed(sessionID);
          return;
        }
        const kind = M.wakeKind(line);
        if (kind === "done") finish(follow, line);
        else say(follow, line, kind);
      });
      child.on("exit", (code) => {
        if (follow.done || follow.child !== child) return;
        finish(follow, `✗ DONE lost: watch-job stopped (exit ${code ?? "signal"}) before the job ended`);
      });
      changed(sessionID);
    }

    function onFrame(frame: M.Frame) {
      const job = M.jobTopic(frame.topic);
      if (job !== undefined) {
        let follow = shared.byTopic.get(job.job);
        if (follow === undefined && job.event === "start") {
          // The start can arrive before LOG.job.nuon was read.
          const log = frame.meta["log"];
          const pending = typeof log === "string" ? shared.follows.get(log) : undefined;
          if (pending !== undefined && pending.kind === "job" && !pending.done) {
            bind(pending);
            follow = pending;
          }
        }
        if (follow === undefined || follow.done) return;
        if (job.event === "status") {
          const shown = M.statusLine(frame.meta as M.Status);
          if (shown !== undefined) say(follow, shown.line, shown.wake);
        } else if (job.event === "done") {
          const outcome = (frame.meta["outcome"] ?? {}) as M.Outcome;
          finish(follow, M.doneLine(outcome, follow.startedMs, Date.now()));
        } else {
          changed(follow.sessionID);
        }
        return;
      }
      if (frame.topic === "rex.block.exited") {
        const block = frame.meta["block_id"];
        if (typeof block !== "string") return;
        const follow = shared.byBlock.get(block);
        if (follow === undefined || follow.done) return;
        if (follow.kind === "job") {
          // The runner is the block's program: its exit before the job's
          // done frame means the job ended without a result.
          finish(follow, M.lostLine(frame.meta["exit_code"]));
        } else {
          const label = frame.meta["label"];
          if (typeof label === "string") follow.title = label;
          finish(follow, M.blockLine(frame.meta));
        }
      }
    }

    // One reader of cross.stream for the server, resumed from the last frame.
    async function startReader() {
      if (shared.reader !== undefined) return;
      const saved = (await ctx.storage.get(CURSOR).catch(() => undefined)) as
        | string
        | undefined;
      const args = [
        "cat",
        store(),
        "--follow",
        "--topic",
        M.TOPICS,
        ...(typeof saved === "string" ? ["--after", saved] : ["--new"]),
      ];
      const reader = spawn(tools.xs, args, { stdio: ["ignore", "pipe", "pipe"] });
      shared.reader = reader;
      let last: string | undefined;
      createInterface({ input: reader.stdout! }).on("line", (line) => {
        const frame = M.parseFrame(line);
        if (frame === undefined) return;
        onFrame(frame);
        last = frame.id;
        void ctx.storage.set(CURSOR, last).catch(() => undefined);
      });
      createInterface({ input: reader.stderr! }).on("line", (line) =>
        console.error(`job-stream: xs: ${line}`),
      );
      const restart = () => {
        if (shared.reader !== reader) return;
        shared.reader = undefined;
        setTimeout(() => void startReader(), RESPAWN_MS);
      };
      reader.on("error", restart);
      reader.on("exit", restart);
    }

    // Follow every job and Rex terminal a tool call starts.
    const hook = await ctx.tool.hook("execute.after", (event) => {
      if (event.status !== "completed") return;
      const text = M.resultText(event.result);
      if (text.includes("log")) {
        for (const log of M.logCandidates(text)) {
          if (existsSync(`${log}.job.nuon`) || existsSync(log)) {
            if (isCiLog(log)) followCi(event.sessionID, log);
            else if (!log.endsWith("/log")) followJob(event.sessionID, log);
          }
        }
      }
      if (text.includes("block:")) {
        for (const block of M.blockCandidates(text)) followBlock(event.sessionID, block);
      }
    });

    // Follow again what an earlier server was following.
    let after: string | undefined;
    do {
      const page = await ctx.storage.scan({
        prefix: PREFIX,
        ...(after !== undefined && { after }),
      });
      for (const { value } of page.entries) {
        const saved = value as Partial<Saved> & { log?: string } | undefined;
        if (typeof saved?.sessionID !== "string") continue;
        const name = saved.key ?? saved.log;
        if (typeof name !== "string") continue;
        if (saved.kind === "block") followBlock(saved.sessionID, name);
        else if (saved.kind === "ci" || isCiLog(name)) followCi(saved.sessionID, name);
        else followJob(saved.sessionID, name);
      }
      after = page.next;
    } while (after !== undefined);

    await startReader();

    return async () => {
      await hook.dispose();
      for (const [name, follow] of shared.follows) {
        if (follow.owner !== owner) continue;
        // Keep its storage entry: the next load follows it again.
        const child = follow.child;
        follow.child = undefined;
        child?.kill();
        shared.follows.delete(name);
        if (follow.topic !== undefined) shared.byTopic.delete(follow.topic);
        if (follow.block !== undefined) shared.byBlock.delete(follow.block);
      }
      const reader = shared.reader;
      shared.reader = undefined;
      reader?.kill();
    };
  },
});
