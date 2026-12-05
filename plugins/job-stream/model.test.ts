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

describe("cross.stream frames", () => {
  test("parses xs cat's lines and skips the rest", () => {
    const line = JSON.stringify({
      topic: "job.abc.done",
      id: "03hd",
      hash: null,
      meta: { outcome: { exit_code: 0 } },
      ttl: "forever",
    });
    expect(M.parseFrame(line)).toEqual({
      id: "03hd",
      topic: "job.abc.done",
      meta: { outcome: { exit_code: 0 } },
    });
    expect(M.parseFrame("not json")).toBeUndefined();
    expect(M.parseFrame('{"topic":"x"}')).toBeUndefined();
  });

  test("splits a job's topic from its event", () => {
    expect(M.jobTopic("job.973b-89.status")).toEqual({
      job: "job.973b-89",
      event: "status",
    });
    expect(M.jobTopic("rex.block.exited")).toBeUndefined();
    expect(M.jobTopic("job.x.other")).toBeUndefined();
  });

  test("status reports read as watch-job's lines; only blocked wakes", () => {
    expect(M.statusLine({ state: "working", id: "gate", msg: "Building" })).toEqual({
      line: "▶ gate: Building",
    });
    expect(M.statusLine({ state: "done", id: "gate" })).toEqual({ line: "✓ gate" });
    expect(M.statusLine({ state: "error", id: "gate", msg: "boom" })).toEqual({
      line: "✗ gate: boom",
    });
    expect(M.statusLine({ state: "blocked", id: "land", msg: "approve" })).toEqual({
      line: "⏸ BLOCKED land: approve",
      wake: "blocked",
    });
    expect(M.statusLine({ state: "clear" })).toBeUndefined();
  });

  test("a job's end reads as a DONE line that wakes the session", () => {
    const line = M.doneLine({ exit_code: 0 }, 0, 872_000);
    expect(line).toBe("✓ DONE exit 0 after 14min 32sec");
    expect(M.wakeKind(line)).toBe("done");
    const failedLine = M.doneLine({ exit_code: 3, error: "boom" }, undefined, 0);
    expect(failedLine).toBe("✗ DONE exit 3: boom");
    expect(M.failed(failedLine)).toBe(true);
    expect(M.failed(M.lostLine(1))).toBe(true);
    expect(M.duration(3_789_000)).toBe("1hr 3min 9sec");
  });

  test("reads job-runner's NUON files", () => {
    const job = M.parseJobFile(
      '{pid: 616694, topic: "job.973b", task: "rex job:t130.log: nix build \\"path:.\\"", cwd: "/w/luvus-t130", started: 2026-12-05T14:19:27.114606516-06:00, thread: null, rex: {session: null, block: "block:01a247dc-90db-7c9c-a187-a62f35202f8d", label: "job:t130.log"}}',
    );
    expect(job.topic).toBe("job.973b");
    expect(job.cwd).toBe("/w/luvus-t130");
    expect(job.block).toBe("block:01a247dc-90db-7c9c-a187-a62f35202f8d");
    expect(job.startedMs).toBe(Date.parse("2026-12-05T14:19:27.114606516-06:00"));
    expect(M.jobTitle(job, "t130.log").startsWith('nix build "path:." · luvus-t130 · since ')).toBe(true);
    expect(M.parseDoneFile("{exit_code: 0}")).toEqual({ exit_code: 0 });
    expect(M.parseDoneFile('{exit_code: 1, error: "exited with code 1"}')).toEqual({
      exit_code: 1,
      error: "exited with code 1",
    });
  });

  test("follows only the blocks a result created", () => {
    const id = "block:01a247e2-fa6b-77c3-b77b-f9afcf86eb48";
    const created = JSON.stringify({ output: JSON.stringify({ window_id: "w", block_ids: [id] }) });
    expect(M.blockCandidates(created)).toEqual([id]);
    expect(M.blockCandidates(JSON.stringify({ blocks: [{ block_id: id }] }))).toEqual([]);
    expect(M.blockLine({ exit_code: 3, error: "exit status 3" })).toBe(
      "✗ DONE exit 3: exit status 3",
    );
    expect(M.blockLine({ exit_code: 0 })).toBe("✓ DONE exit 0");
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
