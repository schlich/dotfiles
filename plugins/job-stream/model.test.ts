import { describe, expect, test } from "bun:test";
import * as M from "./model";

describe("logCandidates", () => {
  test("finds job-log's record in an evaluate result", () => {
    const reply = JSON.stringify({
      output: { job: 3, log: "/tmp/s/build.log", mode: "rex" },
    });
    const result = { content: [{ type: "text", text: reply }] };
    expect(M.logCandidates(M.resultText(result))).toEqual(["/tmp/s/build.log"]);
  });

  test("finds it when a Code Mode script passed the reply on", () => {
    const inner = JSON.stringify({
      history_index: 4,
      output: { job: 1, log: "/tmp/a.log" },
    });
    const outer = { content: JSON.stringify({ result: inner }) };
    expect(M.logCandidates(M.resultText(outer))).toEqual(["/tmp/a.log"]);
  });

  test("reads NUON", () => {
    expect(M.logCandidates("{job: 2, log: /tmp/b.log}")).toEqual([
      "/tmp/b.log",
    ]);
  });

  test("ignores relative paths and other fields", () => {
    expect(
      M.logCandidates('{"log": "build.log", "catalog": "/tmp/x"}'),
    ).toEqual([]);
  });
});

describe("wakeKind", () => {
  test("DONE, BLOCKED and ALARM wake the session", () => {
    expect(M.wakeKind("✓ DONE exit 0 after 14min 32sec")).toBe("done");
    expect(M.wakeKind("✗ DONE lost: owner 42 exited without a result")).toBe(
      "done",
    );
    expect(M.wakeKind("⏸ BLOCKED land: Waiting for approval")).toBe("blocked");
    expect(M.wakeKind("⚠ ALARM: error: evaluation worker 1 was killed")).toBe(
      "alarm",
    );
  });

  test("routine lines do not", () => {
    for (const line of [
      "▶ closures: Proving",
      "✓ preflight 40sec",
      "  · hooks: 6 passed",
      "⋯ STILL build 5min",
    ])
      expect(M.wakeKind(line)).toBeUndefined();
  });

  test("a failed DONE reads as failed", () => {
    expect(M.failed("✗ DONE exit 3 after 1sec: boom")).toBe(true);
    expect(M.failed("✓ DONE exit 0 after 1sec")).toBe(false);
  });
});

test("the JOB line names the job", () => {
  expect(M.title("JOB: nix build · dotfiles · since 17:10")).toBe(
    "nix build · dotfiles · since 17:10",
  );
  expect(M.title("▶ build")).toBeUndefined();
});

test("keep holds the last lines only", () => {
  let lines: string[] = [];
  for (let i = 0; i < M.KEEP_LINES + 3; i++) lines = M.keep(lines, String(i));
  expect(lines).toHaveLength(M.KEEP_LINES);
  expect(lines.at(-1)).toBe(String(M.KEEP_LINES + 2));
});

test("a finished job lingers, then leaves the view", () => {
  const job = {
    log: "/l",
    title: "t",
    lines: [],
    done: true,
    failed: false,
    finishedAt: 1_000,
  };
  expect(M.visible(job, 1_000 + M.LINGER_MS - 1)).toBe(true);
  expect(M.visible(job, 1_000 + M.LINGER_MS)).toBe(false);
  expect(M.visible({ ...job, done: false }, 10 ** 12)).toBe(true);
});

test("a notice carries the job, the lines before, and the log", () => {
  const done = "✗ DONE exit 3 after 1sec: boom";
  const { text, description } = M.notice(
    {
      log: "/tmp/s/build.log",
      title: "nix build · dotfiles",
      lines: ["=== build", "error: boom", done],
    },
    done,
    "done",
  );
  expect(text).toBe(
    [
      "[job-stream] A background job ended.",
      "Job: nix build · dotfiles",
      "",
      "=== build",
      "error: boom",
      "",
      done,
      "",
      "Log: /tmp/s/build.log",
    ].join("\n"),
  );
  expect(description).toBe(`job build.log: ${done}`);
});
