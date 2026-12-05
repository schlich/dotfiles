// The job-stream RPC: how the server part (index.ts) hands each session's
// jobs to the TUI part (tui.tsx).
import { Rpc } from "@opencode/plugin/rpc";

const string = { type: "string" } as const;

export const JobStream = Rpc.define({
  id: "dotfiles-job-stream",
  methods: {
    /** The jobs a session started, as `{ jobs: JobView[] }`. */
    jobs: {
      input: {
        type: "object",
        properties: { sessionID: string },
        required: ["sessionID"],
        additionalProperties: false,
      },
      output: { type: "object" },
    },
  },
  events: {
    /** One of the session's jobs printed a line or ended: ask `jobs` again. */
    changed: {
      schema: {
        type: "object",
        properties: { sessionID: string },
        required: ["sessionID"],
      },
    },
  },
});
