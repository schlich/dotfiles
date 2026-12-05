---
type: bug
description: OpenCode sometimes drops the nix (mcp-nixos) MCP server because its 2026-07-28 discovery probe times out before `nix run` has started the server.
generated:
  by: claude-code/opus-5.5
  at: 2026-12-05T14:30:00Z
sources:
- id: opencode
  resource: modules/tooling/ai/clients/opencode.nix
  title: OpenCode's MCP settings
- id: common
  resource: modules/tooling/ai/shared/common.nix
  title: the shared nix MCP server entry
---

# Bug: OpenCode drops the nix MCP server

## Symptom

An OpenCode session has no `nix` tools, though the server works on its own
(`mcp probe stdio nix run github:utensils/mcp-nixos --` lists `nix` and
`nix_versions`). OpenCode's log shows, for the affected directory:

``` text
mcp transport error server=nix error="Received a response for an unknown message ID: {…"id":"server-discover-probe-1"…}
mcp connect failed server=nix status.error="connection is serving the 2026-07-28 protocol; the initialize handshake is not accepted; …
Set "protocol" for this server to one of those or to "legacy"."
```

Other directories in the same OpenCode process connected to it.

## Reproduction

Start OpenCode sessions in several directories at once on 2026-12-05. The server
is launched with `nix run github:utensils/mcp-nixos --`, which takes five to ten
seconds to start, and the result varies between directories.

## Root cause

OpenCode first sends a 2026-07-28 `server/discover` probe. When the slow
`nix run` startup makes the probe time out, OpenCode falls back to `initialize`.
The server's late reply to the probe then arrives, and OpenCode decides that the
connection speaks 2026-07-28 and refuses the `initialize` handshake. The server
is dropped for that session.

## Fix

OpenCode's `nix` entry sets `protocol = "legacy"`, so OpenCode skips the probe
and opens with `initialize`. Home Manager replaces the shared entry with
OpenCode's whole (`transformedMcpServers // settings.mcp`), so the entry repeats
the shared command from `programs.mcp.servers.nix`. This stays open until a
session after the switch confirms that the server connects.

## Key references

Verified anchor points (line numbers as of 2026-12-05):

- `modules/tooling/ai/clients/opencode.nix:98` — OpenCode's `nix` entry
- `modules/tooling/ai/shared/common.nix:91` — shared `nix` MCP server
