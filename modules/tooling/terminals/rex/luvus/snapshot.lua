-- Collect sessions, terminal blocks, OSC 7501 program status, foreground
-- process / exit info, and listening ports from one Rex server in a single
-- `rex do` invocation.
local function safe_call(method, params)
  local ok, res = pcall(rex.call, method, params)
  if ok then
    return res
  end
  return nil
end

local sessions_res = safe_call("session.list") or {}
local sessions = sessions_res.sessions or {}
local out = {}

for _, s in ipairs(sessions) do
  local sid = s.session_id
  if sid then
    local attached = pcall(rex.call, "session.attach", { session_id = sid })
    local blocks_out = {}
    if attached then
      local blist = safe_call("session.list_blocks", { session_id = sid }) or {}
      for _, b in ipairs(blist.blocks or {}) do
        if b.creator_name == "com.superlogical.terminal" and b.block_id then
          local ps = safe_call("block.method", {
            session_id = sid,
            block_id = b.block_id,
            method = "program_status",
            params = {},
          })
          local proc = safe_call("block.method", {
            session_id = sid,
            block_id = b.block_id,
            method = "process",
            params = {},
          })
          local ports = safe_call("block.method", {
            session_id = sid,
            block_id = b.block_id,
            method = "ports",
            params = {},
          })
          local title = safe_call("block.method", {
            session_id = sid,
            block_id = b.block_id,
            method = "title",
            params = {},
          })
          table.insert(blocks_out, {
            id = b.block_id,
            label = b.label or "",
            flavor = b.flavor or "",
            title = (title and title.title) or "",
            program_status = ps or { records = {} },
            process = proc or {},
            ports = (ports and ports.ports) or {},
          })
        end
      end
      pcall(rex.call, "session.detach", { session_id = sid })
    end
    table.insert(out, {
      id = sid,
      label = s.label or sid,
      blocks = blocks_out,
    })
  end
end

return { sessions = out }
