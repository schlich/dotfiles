// What the job-stream plugin decides about a job, kept free of OpenCode and
// Node so the tests run it alone: which logs a tool result starts, which of
// watch-job's lines wake the session, and what the session is told.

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
