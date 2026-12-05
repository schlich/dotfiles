// The programs the plugin runs. modules/tooling/ai/shared/plugins.nix replaces
// this file with store paths; a checkout finds them on PATH.
export default {
  /** cross.stream's CLI, whose `cat --follow` the plugin reads. */
  xs: "xs",
  /** For the ci MCP server's jobs, which write no cross.stream frames. */
  watchJob: "watch-job",
};
