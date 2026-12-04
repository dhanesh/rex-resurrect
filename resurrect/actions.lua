-- init.lua integration. Adds palette/keybindable actions:
--   resurrect_save, resurrect_restore, resurrect_status
-- Usage in ~/.config/rex/init.lua:
--   pcall(function() require("resurrect.actions").setup() end)
local M = {}

-- Rex calls run(ctx, args): ctx.origin is "palette", "key" or "api" (rex do).
-- Only palette and key runs show the result on screen; rex do gets it as JSON
-- and must never wait on a question in the app.
local function wants_ui(ctx)
  return type(ctx) == "table" and (ctx.origin == "palette" or ctx.origin == "key")
    and type(rex.ui) == "table" and type(rex.ui.pick) == "function"
end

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

-- rex.ui.pick as a message box. Called straight from run: rex.ui fails under
-- pcall. Any answer, or none, is fine.
local function show(title, lines)
  local items = {}
  for i, l in ipairs(lines) do items[#items + 1] = { id = tostring(i), title = l } end
  if #items == 0 then items[1] = { id = "1", title = "Done" } end
  rex.ui.pick{ title = title, items = items, confirm = "Close" }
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
      if wants_ui(ctx) then show(M.describe(cmd, result, lines)) end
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
