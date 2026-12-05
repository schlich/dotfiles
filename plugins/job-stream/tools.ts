// The programs the plugin runs. modules/tooling/ai/shared/plugins.nix replaces
// this file with store paths; a checkout finds them on PATH.
export default {
  /** cross.stream's CLI, whose `cat --follow` the plugin reads. */
  xs: "xs",
};
