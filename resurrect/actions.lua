-- init.lua integration. Adds palette/keybindable actions:
--   resurrect_save, resurrect_restore, resurrect_status
-- Usage in ~/.config/rex/init.lua:
--   pcall(function() require("resurrect.actions").setup() end)
local M = {}

-- Rex calls run(ctx, args): ctx.origin is "palette", "key" or "api" (rex do).
-- Only palette and key runs show the result on screen; rex do gets it as JSON
-- and never opens anything.
local function wants_ui(ctx)
  return type(ctx) == "table" and (ctx.origin == "palette" or ctx.origin == "key")
end

M.NOTICE_LABEL = "rex-resurrect-notice"
M.NOTICE_SECONDS = 5
M.NOTICE_SECONDS_ERRORS = 15

-- One screen of text for a result: a title and its lines.
function M.describe(cmd, r, lines)
  r = type(r) == "table" and r or {}
  local out = {}
  for _, l in ipairs(lines or {}) do out[#out + 1] = l end
  local title
  if cmd == "save" then
    if r.ok then
      title = string.format("Saved %d sessions, %d windows, %d panes", r.sessions or 0, r.windows or 0, r.panes or 0)
      if r.changed == false then out[#out + 1] = "Nothing changed since the last save." end
    else
      title = "Save failed: " .. tostring(r.error)
    end
  elseif cmd == "restore" then
    if r.ok == false and #out == 0 then out[#out + 1] = tostring(r.error) end
    if (r.created or 0) + (r.relaunched or 0) > 0 then
      title = string.format("Restored %d sessions, %d programs", r.created or 0, r.relaunched or 0)
    elseif r.ok == false then
      title = "Nothing restored"
    else
      title = "Nothing to restore"
    end
    for _, e in ipairs(r.errors or {}) do out[#out + 1] = "✗ " .. tostring(e) end
  elseif cmd == "status" then
    if r.saved_at then
      title = string.format("Saved %s: %d sessions, %d windows, %d panes",
        r.saved or r.saved_at, r.sessions or 0, r.windows or 0, r.panes or 0)
      out[#out + 1] = "Saved at " .. r.saved_at .. (r.checked and (", still current " .. r.checked) or "")
    else
      title = "Nothing saved yet"
    end
    out[#out + 1] = "On restart: " .. tostring(r.on_restart)
    if r.pending then out[#out + 1] = "A restore is waiting: Resurrect: Restore Saved Sessions" end
    out[#out + 1] = string.format("%d older snapshots in %s", r.history or 0, tostring(r.state_dir))
  end
  return title or ("Resurrect: " .. cmd), out
end

-- The small floating pane in the top-right corner that shows a result and
-- closes itself: its program prints the text, waits, and exits, and Rex closes
-- a terminal whose program has exited. It never takes focus.
local NOTICE_SH = [[
secs=$1; shift
# Clear first: on macOS, login(1) has already printed "Last login: ...".
printf '\033[H\033[2J\033[?25l\n \033[1m%s\033[0m\n' "$1"; shift
for l in "$@"; do printf ' %s\n' "$l"; done
sleep "$secs"
]]

function M.notice_layer(session_id, title, lines, secs)
  local argv = { "/bin/sh", "-c", NOTICE_SH, "rex-resurrect", tostring(secs), title }
  for _, l in ipairs(lines) do argv[#argv + 1] = l end
  local h = math.min(0.6, math.max(0.15, 0.045 * (#lines + 3)))
  return {
    session_id = session_id,
    bounds = { 0.6, 0.02, 0.38, h },
    focus = false,
    layout = { block = {
      flavor = "com.superlogical.terminal.shell",
      label = M.NOTICE_LABEL,
      options = { shell = "none", command = argv },
    } },
  }
end

local function show_pane(ctx, title, lines, secs)
  if not ctx.session_id then return false end
  return require("resurrect.util").call("session.new_layer", M.notice_layer(ctx.session_id, title, lines, secs)) ~= nil
end

-- rex.ui fails under pcall, so this is called straight from run. A server
-- older than its apps refuses it ("unsupported"); then the pane is used.
local function show_list(title, lines)
  if type(rex.ui) ~= "table" or type(rex.ui.pick) ~= "function" then return false end
  local items = {}
  for i, l in ipairs(lines) do items[#items + 1] = { id = tostring(i), title = l } end
  if #items == 0 then items[1] = { id = "1", title = "Done" } end
  local r, why = rex.ui.pick{ title = title, items = items, confirm = "Close" }
  return r ~= nil or why == "cancelled" or why == "timeout"
end

-- palette_result (resurrect-config.lua) picks the first choice; the other is
-- the fallback.
local function show(ctx, mode, title, lines, secs)
  if mode == "list" then
    if not show_list(title, lines) then show_pane(ctx, title, lines, secs) end
  elseif not show_pane(ctx, title, lines, secs) then
    show_list(title, lines)
  end
end

function M.setup()
  local function run(cmd)
    return function(ctx, args)
      -- Only one table and no origin: take it as the arguments.
      if args == nil and type(ctx) == "table" and ctx.origin == nil then args, ctx = ctx, nil end
      local commands = require("resurrect.commands")
      local lines = {}
      local result = commands.run(cmd, args or {}, function(line) lines[#lines + 1] = line end)
      if #lines > 0 and type(result) == "table" then result.log = lines end
      if wants_ui(ctx) then
        local title, out = M.describe(cmd, result, lines)
        local failed = type(result) == "table" and (result.ok == false or #(result.errors or {}) > 0)
        local mode = require("resurrect.config").load().palette_result
        show(ctx, mode, title, out, failed and M.NOTICE_SECONDS_ERRORS or M.NOTICE_SECONDS)
      end
      return result
    end
  end
  rex.action{ name = "resurrect_save", title = "Resurrect: Save Now", run = run("save") }
  -- from: "last", "history" (newest archived) or a snapshot file name.
  rex.action{ name = "resurrect_restore", title = "Resurrect: Restore Saved Sessions",
    args = { from = "string?" }, run = run("restore") }
  rex.action{ name = "resurrect_status", title = "Resurrect: Status", run = run("status") }
end

return M
