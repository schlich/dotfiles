// Shapes the environment of the processes OpenCode starts: its shell
// commands and its local MCP servers.
//
// - Shell commands get a no-op JJ editor and an unpaginated pager, so an
//   agent's jj or git call never blocks on an editor or pager.
// - Both lose what nixpkgs' opencode wrapper prepends for OpenCode itself.
//   It prefixes LD_LIBRARY_PATH with gcc's and wayland's libraries, which
//   OpenCode needs but which break programs built against another glibc
//   when they inherit them. Removing the prefix gives each process the value
//   OpenCode was started with, or none, however OpenCode was started: the
//   desktop app's background service runs its own copy of that wrapper.
//
// OpenCode 2 loads a server plugin whose default export has an `id` and a
// `setup` function. The object is written out rather than built with
// `Plugin.define`, so the plugin needs no package at runtime.

type Env = Record<string, string | undefined>;

type LocalServer = {
  type: "local";
  command: string[];
  environment?: Record<string, string>;
};

type Context = {
  shell: {
    hook(
      name: "create.before",
      callback: (event: { env: Env }) => void,
    ): Promise<unknown>;
  };
  mcp: {
    transform(
      callback: (editor: {
        list(): readonly (readonly [string, { type: string }])[];
        update(name: string, update: (config: LocalServer) => void): void;
      }) => void,
    ): Promise<unknown>;
  };
};

// What the wrapper prepends, by variable, with ":" as the separator.
// modules/tooling/ai/shared/plugins.nix fills this in from pkgs.opencode's
// wrapper; left empty, the plugin changes no inherited variable.
const WRAPPER_PREFIXES: Record<string, string> = {}; // @wrapper-prefixes@

// Every NixOS system has it, whatever PATH OpenCode inherited.
const ENV_PROGRAM = "/usr/bin/env";

// The value a variable had before the wrapper prepended to it: a string, or
// null when it was unset.
function withoutPrefix(value: string | undefined, prefix: string) {
  if (value === undefined) return null;
  let rest = value;
  while (rest === prefix || rest.startsWith(`${prefix}:`)) {
    rest = rest.slice(prefix.length + 1);
  }
  return rest === "" ? null : rest;
}

// The variables to restore, with the values to restore them to.
function restored(env: Env): Record<string, string | null> {
  const changes: Record<string, string | null> = {};
  for (const [name, prefix] of Object.entries(WRAPPER_PREFIXES)) {
    const value = env[name];
    const original = withoutPrefix(value, prefix);
    if ((original ?? undefined) !== value) changes[name] = original;
  }
  return changes;
}

// The `env` arguments that apply those changes, except to a variable the
// server's own configuration sets.
function envArguments(
  changes: Record<string, string | null>,
  configured: Record<string, string>,
): string[] {
  const unset: string[] = [];
  const assign: string[] = [];
  for (const [name, value] of Object.entries(changes)) {
    if (name in configured) continue;
    if (value === null) unset.push("-u", name);
    else assign.push(`${name}=${value}`);
  }
  if (unset.length === 0 && assign.length === 0) return [];
  return [ENV_PROGRAM, ...unset, ...assign];
}

function startsWith(command: string[], prefix: string[]): boolean {
  return prefix.every((part, index) => command[index] === part);
}

export default {
  id: "jj-shell-environment",
  async setup(ctx: Context) {
    await ctx.shell.hook("create.before", (event) => {
      event.env.JJ_EDITOR = "true";
      event.env.PAGER = "cat";
      for (const [name, value] of Object.entries(restored(event.env))) {
        if (value === null) delete event.env[name];
        else event.env[name] = value;
      }
    });

    // Local MCP servers inherit OpenCode's own environment plus their
    // configured `environment`, which can add variables but not remove
    // them, so start each through `env`.
    const changes = restored(process.env);
    if (Object.keys(changes).length === 0) return;
    await ctx.mcp.transform((editor) => {
      for (const [name, server] of editor.list()) {
        if (server.type !== "local") continue;
        editor.update(name, (config) => {
          const prefix = envArguments(changes, config.environment ?? {});
          // OpenCode starts an `opencode` server as Bun; keep its check.
          if (prefix.length === 0 || config.command[0] === "opencode") return;
          if (startsWith(config.command, prefix)) return;
          config.command = [...prefix, ...config.command];
        });
      }
    });
  },
};
