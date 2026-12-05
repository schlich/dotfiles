{ inputs }:

{
  archify = "${inputs.archify}/archify";
  async-command-runner = ../../../../.agents/skills/async-command-runner;
  autoresearch = "${inputs.autoresearch}/.agents/skills/autoresearch";
  marimo-pair = "${inputs.marimo-pair}/skills/marimo-pair";
  bash-feedback = ../../../../.agents/skills/bash-feedback;
  ci = inputs.ci.lib.skills.ci;
  datastar = ../../../../.agents/skills/datastar;
  flake-add = ../../../../.agents/skills/flake-add;
  jj = ../../../../.agents/skills/jj;
  jj-graph-workflow = ../../../../.agents/skills/jj-graph-workflow;
  nushell = ../../../../.agents/skills/nushell;
  nushell-plugin-builder = ../../../../.agents/skills/nushell/plugin-builder;
  nushell-text-processing = ../../../../.agents/skills/nushell/text-processing;
  rlm = ../../../../.agents/skills/rlm;
  typesafe-ai = "${inputs.typesafe-skills}/skills/typesafe-ai";
  # The repository root is the skill (SKILL.md beside scripts/ and references/).
  jevify = "${inputs.jevify}";
  modern-web-guidance = "${inputs.modern-web-guidance}/skills/modern-web-guidance";
}
# Effective HTML's skills link to each other as siblings (../NAME/SKILL.md),
# so each keeps its upstream directory name.
// inputs.nixpkgs.lib.genAttrs [
  "html"
  "big-pics-little-words"
  "design-artifact"
  "html-wireframe"
  "html-prototype"
  "html-plan"
  "html-diagram"
] (name: "${inputs.effective-html}/skills/${name}")
# Antithesis's skills for setting up, launching, and triaging Antithesis runs.
// inputs.nixpkgs.lib.genAttrs [
  "antithesis-debug"
  "antithesis-documentation"
  "antithesis-feature-workload"
  "antithesis-launch"
  "antithesis-mutation-testing"
  "antithesis-research"
  "antithesis-review-inputs"
  "antithesis-setup"
  "antithesis-setup-k8s"
  "antithesis-skills-feedback"
  "antithesis-triage"
  "antithesis-workload"
] (name: "${inputs.antithesis-skills}/${name}")
# Hegel's skills for writing and reviewing property-based tests.
// inputs.nixpkgs.lib.genAttrs [
  "hegel"
  "hegel-review"
] (name: "${inputs.hegel-skill}/skills/${name}")
# Baygent's Bayesian modeling skills (PyMC, BayesFlow, CausalPy), one per
# top-level directory.
// inputs.nixpkgs.lib.genAttrs [
  "amortized-workflow"
  "bayesian-workflow"
  "causal-inference"
] (name: "${inputs.baygent-skills}/${name}")
# HumanLayer ships each skill inside its own Claude plugin.
// inputs.nixpkgs.lib.genAttrs [
  "show-me"
] (name: "${inputs.humanlayer-skills}/plugins/${name}/skills/${name}")
# Stately's skills for finding implicit state machines, checking flows,
# state management, XState v5/v6, and symbolic README references.
// inputs.nixpkgs.lib.genAttrs [
  "readme"
  "state-management"
  "stately"
  "xstate-v5"
  "xstate-v6"
] (name: "${inputs.stately-skills}/skills/${name}")
