// OpenCode server part of the job-stream plugin: OpenCode's counterpart of a
// Claude Code Monitor running `watch-job LOG`. When a tool call in a session
// starts a `job-log` job (its result names the job's log, also from inside a
// Code Mode script), the plugin follows the job with watch-job and keeps its
// latest lines for the TUI part (tui.tsx), which shows them above the session's
// composer. A line that needs the agent (DONE, BLOCKED, or ALARM) becomes a
// synthetic message that wakes the session, the way a Monitor's notification
// wakes Claude Code; routine lines never reach the transcript.
//
// The jobs being followed are kept in the plugin's storage, so a server
// restart follows them again, and watch-job's own cursor (`LOG.seen`) resumes
// where the last watcher stopped.
import { spawn, type ChildProcess } from "node:child_process";
import { existsSync } from "node:fs";
import { createInterface } from "node:readline";
import { Plugin } from "@opencode/plugin";
import * as M from "./model";
import { JobStream } from "./rpc";
import tools from "./tools";

const PREFIX = "job/";

interface Follow {
  readonly sessionID: string;
  readonly log: string;
  title: string;
  lines: string[];
  done: boolean;
  failed: boolean;
  finishedAt?: number;
  lastAlarm?: number;
  child?: ChildProcess;
  /** The plugin instance following it, which stops it on unload. */
  readonly owner: symbol;
}

interface Saved {
  readonly sessionID: string;
  readonly log: string;
}

// One registry for the server process, so two locations loading the plugin
// never follow the same job twice.
const registry: Map<string, Follow> = ((
  globalThis as { __dotfilesJobStream?: Map<string, Follow> }
).__dotfilesJobStream ??= new Map());

/** A log a job writes: `job-log`'s, or a ci MCP job's `log` beside its meta.json. */
function isJobLog(log: string): boolean {
  if (existsSync(`${log}.job.nuon`)) return true;
  return (
    log.endsWith("/log") &&
    existsSync(`${log.slice(0, -"log".length)}meta.json`)
  );
}

function view(follow: Follow): M.JobView {
  return {
    log: follow.log,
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
        const jobs = [...registry.values()]
          .filter((follow) => follow.sessionID === sessionID)
          .map(view);
        return JSON.parse(JSON.stringify({ jobs })) as Record<string, unknown>;
      },
    });

    const changed = (sessionID: string) =>
      void registration.events
        .emit("changed", { sessionID })
        .catch(() => undefined);

    const key = (log: string) => `${PREFIX}${encodeURIComponent(log)}`;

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
      const { text, description } = M.notice(follow, line, kind);
      await ctx.session
        .synthetic({ sessionID: follow.sessionID, text, description })
        .catch((error: unknown) =>
          console.error("job-stream: notice failed", error),
        );
    }

    function finish(follow: Follow, failedJob: boolean) {
      if (follow.done) return;
      follow.done = true;
      follow.failed = failedJob;
      follow.finishedAt = Date.now();
      follow.child = undefined;
      void ctx.storage.remove(key(follow.log)).catch(() => undefined);
      changed(follow.sessionID);
    }

    function watch(sessionID: string, log: string) {
      const existing = registry.get(log);
      if (existing !== undefined && !existing.done) return;
      const follow: Follow = {
        sessionID,
        log,
        title: M.basename(log),
        lines: [],
        done: false,
        failed: false,
        owner,
      };
      registry.set(log, follow);
      void ctx.storage
        .set(key(log), { sessionID, log } satisfies Saved)
        .catch(() => undefined);

      const child = spawn(tools.watchJob, [log], {
        stdio: ["ignore", "pipe", "pipe"],
      });
      follow.child = child;
      child.on("error", (error) => {
        follow.lines = M.keep(
          follow.lines,
          `watch-job failed to start: ${error.message}`,
        );
        finish(follow, true);
      });
      createInterface({ input: child.stdout! }).on("line", (line) => {
        const name = M.title(line);
        if (name !== undefined) follow.title = name;
        else follow.lines = M.keep(follow.lines, line);
        const kind = M.wakeKind(line);
        if (kind !== undefined) void wake(follow, line, kind);
        if (kind === "done") finish(follow, M.failed(line));
        else changed(sessionID);
      });
      createInterface({ input: child.stderr! }).on("line", (line) => {
        follow.lines = M.keep(follow.lines, `watch-job: ${line}`);
        changed(sessionID);
      });
      child.on("exit", (code) => {
        // watch-job ends after its DONE line; any other end leaves the job unknown.
        if (follow.done || follow.child !== child) return;
        follow.lines = M.keep(
          follow.lines,
          `watch-job stopped (exit ${code ?? "signal"}) before the job ended`,
        );
        finish(follow, true);
      });
      changed(sessionID);
    }

    // Follow every job a tool call starts.
    const hook = await ctx.tool.hook("execute.after", (event) => {
      if (event.status !== "completed") return;
      const text = M.resultText(event.result);
      if (!text.includes("log")) return;
      for (const log of M.logCandidates(text)) {
        if (isJobLog(log)) watch(event.sessionID, log);
      }
    });

    // Follow again the jobs an earlier server was following.
    let after: string | undefined;
    do {
      const page = await ctx.storage.scan({
        prefix: PREFIX,
        ...(after !== undefined && { after }),
      });
      for (const { value } of page.entries) {
        const saved = value as Partial<Saved> | undefined;
        if (
          typeof saved?.sessionID === "string" &&
          typeof saved.log === "string"
        )
          watch(saved.sessionID, saved.log);
      }
      after = page.next;
    } while (after !== undefined);

    return async () => {
      await hook.dispose();
      for (const [log, follow] of registry) {
        if (follow.owner !== owner) continue;
        // Keep its storage entry: the next load follows it again.
        const child = follow.child;
        follow.child = undefined;
        child?.kill();
        registry.delete(log);
      }
    };
  },
});
