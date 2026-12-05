// What the job-stream plugin decides about a job, kept free of OpenCode and
// Node so the tests run it alone: which logs and Rex blocks a tool result
// starts, how cross.stream's job and block frames read as lines, which lines
// wake the session, and what the session is told.

/** Lines kept for each job. */
export const KEEP_LINES = 12;
/** Lines the TUI shows under each job's name. */
export const SHOW_LINES = 4;
/** Lines of context a notice carries before the line that raised it. */
export const NOTICE_LINES = 8;
/** How long a finished job stays above the composer. */
export const LINGER_MS = 2 * 60_000;
/** Alarms after the first wake the session at most this often. */
export const ALARM_QUIET_MS = 5 * 60_000;

export type WakeKind = "done" | "blocked" | "alarm";

/** One job as the front ends draw it. */
export interface JobView {
  readonly log: string;
  /** watch-job's `JOB:` line without the label, or the log's name until it arrives. */
  readonly title: string;
  readonly lines: readonly string[];
  readonly done: boolean;
  readonly failed: boolean;
  readonly finishedAt?: number;
}

// `"log": "/path"` in JSON, also when the JSON sits escaped inside another
// string, as an MCP result's text does, and `log: /path` in NUON.
const LOG_FIELD =
  /(?:\\*"log\\*"\s*:\s*\\*"|(?:^|[\s{,])log:\s*['"]?)(\/[^"'\\\s,}]+)/g;

/**
 * The absolute paths a tool result names as a `log`: `job-log`'s `{job, log}`
 * record, whether the evaluate tool returned it directly or a Code Mode script
 * passed it on. The caller keeps those a job really writes.
 */
export function logCandidates(text: string): string[] {
  const found = new Set<string>();
  for (const match of text.matchAll(LOG_FIELD)) {
    const path = match[1];
    if (path !== undefined) found.add(path);
  }
  return [...found];
}

/** The text of whatever a tool hook carries, for `logCandidates`. */
export function resultText(result: unknown): string {
  if (typeof result === "string") return result;
  try {
    return JSON.stringify(result) ?? "";
  } catch {
    return "";
  }
}

// --- cross.stream -----------------------------------------------------------

/** One frame as `xs cat` prints it. */
export interface Frame {
  readonly id: string;
  readonly topic: string;
  readonly meta: Record<string, unknown>;
}

/** The topics the plugin follows: job-runner's jobs and rex-xs's blocks. */
export const TOPICS = "job.*,rex.block.*";

export function parseFrame(line: string): Frame | undefined {
  try {
    const value = JSON.parse(line) as Partial<Frame>;
    if (typeof value.id !== "string" || typeof value.topic !== "string")
      return undefined;
    const meta =
      value.meta !== null && typeof value.meta === "object" ? value.meta : {};
    return { id: value.id, topic: value.topic, meta };
  } catch {
    return undefined;
  }
}

/** `job.<uuid>.<start|status|done>`, split into the job's topic and the event. */
export function jobTopic(
  topic: string,
): { job: string; event: "start" | "status" | "done" } | undefined {
  const match = /^(job\.[^.]+)\.(start|status|done)$/.exec(topic);
  if (match === null) return undefined;
  return { job: match[1]!, event: match[2] as "start" | "status" | "done" };
}

/** An OSC 7501 report as pst writes it to PST_FILE, and job-runner passes on. */
export interface Status {
  readonly state?: string;
  readonly id?: string;
  readonly msg?: string;
  readonly title?: string;
}

/**
 * The line a status report shows, as watch-job prints it, and whether it
 * wakes the session: only a blocked report does; the job's end follows the
 * others.
 */
export function statusLine(
  status: Status,
): { line: string; wake?: WakeKind } | undefined {
  const id = status.id ?? status.title ?? "";
  const msg = status.msg ?? "";
  const joined = [id, msg].filter((part) => part !== "").join(": ");
  switch (status.state) {
    case "working":
      return { line: `▶ ${joined}` };
    case "done":
      return { line: `✓ ${joined}` };
    case "error":
      return { line: `✗ ${joined}` };
    case "blocked":
      return { line: `⏸ BLOCKED ${joined}`, wake: "blocked" };
    default:
      return undefined;
  }
}

/** A duration as Nushell writes one: `14min 32sec`, `1hr 3min 9sec`. */
export function duration(ms: number): string {
  let seconds = Math.max(0, Math.round(ms / 1000));
  const hours = Math.floor(seconds / 3600);
  seconds -= hours * 3600;
  const minutes = Math.floor(seconds / 60);
  seconds -= minutes * 60;
  const parts = [
    ...(hours > 0 ? [`${hours}hr`] : []),
    ...(minutes > 0 ? [`${minutes}min`] : []),
    `${seconds}sec`,
  ];
  return parts.join(" ");
}

export interface Outcome {
  readonly exit_code?: number;
  readonly error?: string;
}

/** The line a job's end shows: watch-job's DONE line. */
export function doneLine(
  outcome: Outcome,
  startedMs: number | undefined,
  endedMs: number,
): string {
  const code = outcome.exit_code ?? "?";
  const after =
    startedMs === undefined ? "" : ` after ${duration(endedMs - startedMs)}`;
  const head = code === 0 ? "✓ DONE" : "✗ DONE";
  return `${head} exit ${code}${after}${outcome.error ? `: ${outcome.error}` : ""}`;
}

/** A job's Rex terminal exited without the job reporting its end. */
export function lostLine(exitCode: unknown): string {
  return `✗ DONE lost: its Rex terminal exited (exit ${exitCode ?? "?"}) without a result`;
}

/** What `job-runner` writes to `LOG.job.nuon`, read without a NUON parser. */
export interface JobFile {
  readonly topic?: string;
  readonly task?: string;
  readonly cwd?: string;
  readonly startedMs?: number;
  readonly block?: string;
}

function nuonString(text: string, field: string): string | undefined {
  const match = new RegExp(`(?:^|[{,\\s])${field}:\\s*("(?:[^"\\\\]|\\\\.)*"|[^,}\\s]+)`).exec(text);
  if (match === null) return undefined;
  const raw = match[1]!;
  if (raw === "null") return undefined;
  if (raw.startsWith('"')) {
    try {
      return JSON.parse(raw) as string;
    } catch {
      return raw.slice(1, -1);
    }
  }
  return raw;
}

export function parseJobFile(text: string): JobFile {
  const started = nuonString(text, "started");
  const startedMs = started === undefined ? NaN : Date.parse(started);
  const block = /block:\s*"(block:[^"]+)"/.exec(text)?.[1];
  return {
    ...(nuonString(text, "topic") !== undefined && { topic: nuonString(text, "topic") }),
    ...(nuonString(text, "task") !== undefined && { task: nuonString(text, "task") }),
    ...(nuonString(text, "cwd") !== undefined && { cwd: nuonString(text, "cwd") }),
    ...(!Number.isNaN(startedMs) && { startedMs }),
    ...(block !== undefined && { block }),
  };
}

/** What `job-runner` writes to `LOG.done.nuon`. */
export function parseDoneFile(text: string): Outcome {
  const code = /exit_code:\s*(-?\d+)/.exec(text)?.[1];
  const error = nuonString(text, "error");
  return {
    ...(code !== undefined && { exit_code: Number(code) }),
    ...(error !== undefined && { error }),
  };
}

/** A job's name as watch-job's JOB line gives it: what it runs, where, since when. */
export function jobTitle(job: JobFile, fallback: string): string {
  const task = (job.task ?? fallback).replace(/^rex job:\S+: /, "");
  const where = job.cwd === undefined ? [] : [basename(job.cwd)];
  const since =
    job.startedMs === undefined
      ? []
      : [
          `since ${new Date(job.startedMs).toTimeString().slice(0, 5)}`,
        ];
  return [task, ...where, ...since].join(" · ");
}

const BLOCK_ID =
  /block:[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/g;

/**
 * The Rex blocks a tool result created: those in `rex run --json`'s
 * `block_ids`, also when that JSON sits escaped inside another string. Block
 * IDs a result merely lists, as `rex block ls` does, are not followed.
 */
export function blockCandidates(text: string): string[] {
  const found = new Set<string>();
  for (const list of text.matchAll(/\\*"block_ids\\*"\s*:\s*\[([^\]]*)\]/g)) {
    for (const id of list[1]!.match(BLOCK_ID) ?? []) found.add(id);
  }
  return [...found];
}

/** The DONE line for a Rex block's exit, as rex-xs reports it. */
export function blockLine(meta: Record<string, unknown>): string {
  const code = meta["exit_code"];
  const error = meta["error"];
  const head = code === 0 ? "✓ DONE" : "✗ DONE";
  return `${head} exit ${code ?? "?"}${typeof error === "string" && code !== 0 ? `: ${error}` : ""}`;
}

/** Whether a watch-job line should wake the session, and why. */
export function wakeKind(line: string): WakeKind | undefined {
  if (/^[✓✗] DONE\b/u.test(line)) return "done";
  if (line.startsWith("⏸ BLOCKED")) return "blocked";
  if (line.startsWith("⚠ ALARM")) return "alarm";
  return undefined;
}

/** Whether a DONE line reports failure: a nonzero exit or a lost job. */
export function failed(line: string): boolean {
  return line.startsWith("✗ DONE");
}

/** The job's name: watch-job's JOB line without its label. */
export function title(line: string): string | undefined {
  return line.startsWith("JOB: ") ? line.slice("JOB: ".length) : undefined;
}

export function basename(path: string): string {
  return path.split("/").pop() ?? path;
}

/** Appends a line, keeping the last `KEEP_LINES`. */
export function keep(lines: readonly string[], line: string): string[] {
  return [...lines, line].slice(-KEEP_LINES);
}

/** Whether the TUI still shows a job: while it runs, and a while after. */
export function visible(job: JobView, now: number): boolean {
  return !job.done || now - (job.finishedAt ?? now) < LINGER_MS;
}

const HEADINGS: Record<WakeKind, string> = {
  done: "A background job ended.",
  blocked: "A background job is blocked and waits for a decision.",
  alarm: "A background job logged trouble it did not report.",
};

/**
 * The synthetic message that wakes the session: what happened, the lines
 * before it, and where the full log is. `description` is the short label the
 * transcript shows instead of the text.
 */
export function notice(
  job: {
    readonly log: string;
    readonly title: string;
    readonly lines: readonly string[];
  },
  line: string,
  kind: WakeKind,
): { text: string; description: string } {
  const before = job.lines.filter((one) => one !== line).slice(-NOTICE_LINES);
  const text = [
    `[job-stream] ${HEADINGS[kind]}`,
    `Job: ${job.title}`,
    ...(before.length > 0 ? ["", ...before] : []),
    "",
    line,
    "",
    `Log: ${job.log}`,
  ].join("\n");
  return { text, description: `job ${basename(job.log)}: ${line}` };
}
