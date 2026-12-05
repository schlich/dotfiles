// Runs against the plugin as plugins.nix generates it, copied next to this
// file as jj-shell-environment.ts by the opencode-jj-shell-environment check.
import { expect, test } from "bun:test";
import { readFileSync } from "node:fs";

const source = readFileSync(
  new URL("./jj-shell-environment.ts", import.meta.url),
  "utf8",
);
const prefixes: Record<string, string> = JSON.parse(
  source.match(/const WRAPPER_PREFIXES[^=]*= (\{.*\});/)![1],
);
const prefix = prefixes.LD_LIBRARY_PATH;

type Hook = (event: { env: Record<string, string | undefined> }) => void;
type Server = Record<string, unknown> & { type: string; command?: string[] };

async function load(env: Record<string, string | undefined>) {
  const saved = process.env.LD_LIBRARY_PATH;
  if (env.LD_LIBRARY_PATH === undefined) delete process.env.LD_LIBRARY_PATH;
  else process.env.LD_LIBRARY_PATH = env.LD_LIBRARY_PATH;
  const servers: Record<string, Server> = {
    local: { type: "local", command: ["nu", "--mcp"] },
    pinned: {
      type: "local",
      command: ["pinned"],
      environment: { LD_LIBRARY_PATH: "/mine" },
    },
    remote: { type: "remote", url: "https://example.com" },
  };
  let hook: Hook | undefined;
  const plugin = (await import(`./jj-shell-environment.ts?${Math.random()}`))
    .default;
  await plugin.setup({
    shell: { hook: async (_: string, callback: Hook) => (hook = callback) },
    mcp: {
      transform: async (callback: (editor: unknown) => void) => {
        // Run twice: a reapplied transform must not wrap again.
        for (let round = 0; round < 2; round++)
          callback({
            list: () => Object.entries(servers),
            update: (name: string, update: (server: Server) => void) =>
              update(servers[name]),
          });
      },
    },
  });
  if (saved === undefined) delete process.env.LD_LIBRARY_PATH;
  else process.env.LD_LIBRARY_PATH = saved;
  const shell = (value: string | undefined) => {
    const event = { env: { LD_LIBRARY_PATH: value, HOME: "/home" } };
    hook!(event);
    return event.env;
  };
  return { plugin, servers, shell };
}

test("the wrapper's LD_LIBRARY_PATH prefix was found", () => {
  // nixpkgs' opencode wrapper prefixes LD_LIBRARY_PATH on Linux. If it
  // stops, this plugin has nothing left to undo: drop it and this test.
  expect(prefix).toMatch(/^\/nix\/store\//);
});

test("an OpenCode 2 plugin definition", async () => {
  const { plugin } = await load({});
  expect(plugin.id).toBe("jj-shell-environment");
  expect(typeof plugin.setup).toBe("function");
});

test("shells lose the prefix and keep the rest", async () => {
  const { shell } = await load({});
  const env = shell(`${prefix}:/parent/lib`);
  expect(env.LD_LIBRARY_PATH).toBe("/parent/lib");
  expect(env).toMatchObject({ JJ_EDITOR: "true", PAGER: "cat", HOME: "/home" });
});

test("shells lose a variable that only the wrapper set", async () => {
  const { shell } = await load({});
  expect("LD_LIBRARY_PATH" in shell(prefix)).toBe(false);
  expect(shell("/other/lib").LD_LIBRARY_PATH).toBe("/other/lib");
  expect("LD_LIBRARY_PATH" in shell(undefined)).toBe(true);
});

test("local MCP servers start through env without the prefix", async () => {
  const unset = await load({ LD_LIBRARY_PATH: prefix });
  expect(unset.servers.local.command).toEqual([
    "/usr/bin/env",
    "-u",
    "LD_LIBRARY_PATH",
    "nu",
    "--mcp",
  ]);
  expect(unset.servers.pinned.command).toEqual(["pinned"]);
  expect(unset.servers.remote.command).toBeUndefined();

  const kept = await load({ LD_LIBRARY_PATH: `${prefix}:/parent/lib` });
  expect(kept.servers.local.command).toEqual([
    "/usr/bin/env",
    "LD_LIBRARY_PATH=/parent/lib",
    "nu",
    "--mcp",
  ]);

  const untouched = await load({ LD_LIBRARY_PATH: "/parent/lib" });
  expect(untouched.servers.local.command).toEqual(["nu", "--mcp"]);
});
