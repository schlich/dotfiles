-- Rex server action that returns the live marimo hosts-v1 discovery record for
-- a loopback port on this host, so `notebook open HOST:PATH` can bridge the
-- remote host API into the caller's local `hosts-v1` directory without SSH or
-- printing the bearer token to terminal scrollback.
rex.action{
  name        = "marimo_host_record",
  title       = "marimo: Read Host Discovery Record",
  description = "Return the live marimo hosts-v1 record listening on a loopback port.",
  category    = "notebooks",
  args        = { port = "integer" },
  run         = function(ctx, args)
    local port = tonumber(args and args.port)
    if not port or port ~= math.floor(port) or port < 1 or port > 65535 then
      return { found = false }
    end
    local res = rex.exec{ "@lookup@", tostring(math.floor(port)) }
    if not res or not res.ok or not res.stdout or res.stdout == "" then
      return { found = false }
    end
    local decoded_ok, decoded = pcall(rex.json.decode, res.stdout)
    if not decoded_ok or type(decoded) ~= "table" then
      return { found = false }
    end
    return decoded
  end,
}
