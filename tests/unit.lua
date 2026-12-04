-- Unit tests for the pure parts of rex-resurrect.
-- Run with: rex do tests/unit.lua   (uses Rex's own Lua 5.1 runtime)
local here = debug.getinfo(1, "S").source:gsub("^@", "")
local root = here:match("^(.*)/tests/[^/]+$") or "."
package.path = root .. "/?.lua;" .. package.path

local util = require("resurrect.util")
local config = require("resurrect.config")
local programs = require("resurrect.programs")
local snapshot = require("resurrect.snapshot")
local plan = require("resurrect.plan")
local restore = require("resurrect.restore")
local scrollback = require("resurrect.scrollback")

-- Counters live in a table: Rex's Lua runtime can detach a local that a
-- closure assigns to once a Lua error has been caught by pcall.
local R = { passed = 0, failed = {} }
local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then R.passed = R.passed + 1 else R.failed[#R.failed + 1] = name .. ": " .. tostring(err) end
end
local function eq(a, b, msg)
  local ea, eb = rex.json.encode(a), rex.json.encode(b)
  if ea ~= eb then error((msg or "") .. " expected " .. eb .. " got " .. ea, 2) end
end

local cfg = config.merge({})

test("shell_quote leaves plain words and quotes the rest", function()
  eq(util.shell_quote("nvim"), "nvim")
  eq(util.shell_quote("src/main.go"), "src/main.go")
  eq(util.shell_quote("my file"), "'my file'")
  eq(util.shell_quote("it's"), "'it'\\''s'")
  eq(util.shell_quote("$(rm -rf ~)"), "'$(rm -rf ~)'")
  eq(util.shell_quote(""), "''")
end)

test("file_url_to_path decodes OSC 7 URLs", function()
  eq(util.file_url_to_path("file://host.local/Users/me/a%20b"), "/Users/me/a b")
  eq(util.file_url_to_path("/plain/path"), "/plain/path")
  eq(util.file_url_to_path(nil), nil)
end)

test("short_time shows the real weekday (GopherLua %a is always 'mon')", function()
  -- 1970-01-01 was a Thursday; use noon so any timezone keeps the date.
  local s = util.short_time(12 * 3600)
  assert(s:sub(1, 3) == "Thu", "got " .. s)
end)

test("default window labels are recognised", function()
  eq(util.is_default_window_label("Window 72c5e6bb"), true)
  eq(util.is_default_window_label("editor"), false)
  eq(util.is_default_window_label(nil), true)
end)

test("config clamps numbers and rejects wrong types", function()
  local warnings = {}
  local c = config.merge({ min_save_interval = 0, resync_interval = "5", on_restart = "yolo", bogus = 1 },
    function(w) warnings[#warnings + 1] = w end)
  eq(c.min_save_interval, 1)
  eq(c.resync_interval, 300)
  eq(c.on_restart, "ask")
  eq(#warnings, 3)
end)

test("config palette_result: pane by default, list allowed, anything else pane", function()
  eq(config.merge({}).palette_result, "pane")
  eq(config.merge({ palette_result = "list" }).palette_result, "list")
  local w = {}
  eq(config.merge({ palette_result = "toast" }, function(m) w[#w + 1] = m end).palette_result, "pane")
  eq(#w, 1)
end)

test("config extra/exclude programs", function()
  local c = config.merge({ extra_programs = { "ssh" }, exclude_programs = { "claude" } })
  eq(c.programs.ssh, true)
  eq(c.programs.claude, nil)
  eq(c.programs.nvim, true)
end)

local function proc(fg, shell_cwd)
  return { foreground = fg, ancestors = { { name = "zsh", argv0 = "-zsh", cwd = shell_cwd or "/home/u" } } }
end

test("identify: idle login shell", function()
  local id = programs.identify(proc({ name = "zsh", argv0 = "-zsh", cwd = "/w", pid = 5 }), cfg.programs)
  eq(id.idle, true); eq(id.cwd, "/w")
end)

test("identify: versioned binary matched by argv0", function()
  local id = programs.identify(proc({ name = "2.1.322", argv0 = "claude", path = "/x/versions/2.1.322", cwd = "/p", pid = 9 }), cfg.programs)
  eq(id.key, "claude"); eq(id.pid, 9); eq(id.cwd, "/p")
end)

test("identify: non-allowlisted program is not restorable", function()
  local id = programs.identify(proc({ name = "make", argv0 = "make", cwd = "/b", pid = 3 }), cfg.programs)
  eq(id.other, "make"); eq(id.key, nil)
end)

test("identify: missing foreground falls back to shell cwd", function()
  local id = programs.identify(proc(nil, "/s"), cfg.programs)
  eq(id.idle, true); eq(id.cwd, "/s")
end)

test("restore_argv: strategies", function()
  eq(programs.restore_argv({ key = "claude", argv = { "claude", "fix the bug" } }, "/p", cfg), { "claude", "--continue" })
  eq(programs.restore_argv({ key = "codex", argv = { "codex" } }, "/p", cfg), { "codex", "resume", "--last" })
  eq(programs.restore_argv({ key = "nvim", argv = { "nvim", "a.go" } }, "/nonexistent", cfg), { "nvim", "a.go" })
  eq(programs.restore_argv({ key = "tail", argv = { "tail", "-n", "5", "x.log" } }, "/", cfg), nil)
  eq(programs.restore_argv({ key = "tail", argv = { "tail", "-F", "x.log" } }, "/", cfg), { "tail", "-F", "x.log" })
end)

test("restore_argv: safety limits", function()
  eq(programs.restore_argv({ key = "make", argv = { "make", "deploy" } }, "/", cfg), nil, "not allowlisted")
  eq(programs.restore_argv({ key = "less", argv = { "less", "a\nrm -rf /" } }, "/", cfg), nil, "newline")
  local long = { "less" }
  for i = 1, 100 do long[#long + 1] = "f" .. i end
  eq(programs.restore_argv({ key = "less", argv = long }, "/", cfg), nil, "too many args")
  local off = config.merge({ restore_programs = false })
  eq(programs.restore_argv({ key = "less", argv = { "less", "x" } }, "/", off), nil, "disabled")
  local nostrat = config.merge({ strategies = { claude = false } })
  eq(programs.restore_argv({ key = "claude", argv = { "claude" } }, "/", nostrat), nil, "strategy=false")
  local broken = config.merge({ strategies = { less = function() error("boom") end } })
  eq(programs.restore_argv({ key = "less", argv = { "less", "x" } }, "/", broken), nil, "failing strategy")
end)

-- A window with a horizontal split whose right side is split vertically, and
-- one non-terminal block that must be dropped.
local view = {
  session_id = "session:1", label = "work", active_window_id = "window:2",
  windows = {
    { window_id = "window:1", label = "Window 0011aabb", focused_block_id = "block:b",
      layers = { { kind = "tiled", blocks = {
        { block_id = "block:a", creator_name = "com.superlogical.terminal", label = "shell" },
        { block_id = "block:b", creator_name = "com.superlogical.terminal", label = "logs" },
        { block_id = "block:c", creator_name = "com.superlogical.terminal", label = "shell" } },
        layout = { split = { direction = "horizontal", ratio = 0.6,
          before = { block_id = "block:a" },
          after = { split = { direction = "vertical", ratio = 0.5, before = { block_id = "block:b" }, after = { block_id = "block:c" } } } } } } } },
    { window_id = "window:2", label = "editor", focused_block_id = "block:d",
      layers = { { kind = "tiled", blocks = {
        { block_id = "block:d", creator_name = "com.superlogical.terminal", label = "shell" },
        { block_id = "block:x", creator_name = "com.superlogical.onboarding" } },
        layout = { split = { direction = "horizontal", ratio = 0.5, before = { block_id = "block:d" }, after = { block_id = "block:x" } } } } } },
    { window_id = "window:3", label = "only-onboarding",
      layers = { { kind = "tiled", blocks = { { block_id = "block:y", creator_name = "com.superlogical.onboarding" } },
        layout = { block_id = "block:y" } } } },
  },
}
local blocks = {
  ["block:a"] = { label = "shell", cwd = "/a" },
  ["block:b"] = { label = "logs", cwd = "/b", program = { key = "tail", argv = { "tail", "-f", "app.log" } } },
  ["block:c"] = { label = "shell", cwd = "/c" },
  ["block:d"] = { label = "shell", cwd = "/d", program = { key = "nvim", argv = { "nvim", "main.go" } } },
}

test("session_from_view keeps tree, drops non-terminal blocks and default labels", function()
  local s = snapshot.session_from_view(view, blocks)
  eq(#s.windows, 2, "window with only non-terminal blocks is dropped")
  eq(s.windows[1].label, nil)
  eq(s.windows[2].label, "editor")
  eq(s.windows[1].layout.split.ratio, 0.6)
  eq(s.windows[1].layout.split.after.split.before.block.cwd, "/b")
  eq(s.windows[2].layout.block.block_id, "block:d", "split around onboarding collapses")
  local n = 0
  snapshot.each_leaf(s.windows[1].layout, function() n = n + 1 end)
  eq(n, 3)
end)

test("create_request mirrors the layout and orders leaves like Rex", function()
  local s = snapshot.session_from_view(view, blocks)
  local req, leaves = restore.create_request(s, "work")
  eq(req.label, "work")
  eq(#req.initial_windows, 2)
  local w1 = req.initial_windows[1].layout
  eq(w1.split.direction, "horizontal")
  eq(w1.split.before.block.options.cwd, "/a")
  eq(w1.split.before.block.flavor, "com.superlogical.terminal.shell")
  eq(w1.split.after.split.after.block.options.cwd, "/c")
  eq(req.initial_windows[1].window_label, nil)
  eq(req.initial_windows[2].window_label, "editor")
  eq({ leaves[1].leaves[1].block_id, leaves[1].leaves[2].block_id, leaves[1].leaves[3].block_id }, { "block:a", "block:b", "block:c" })
end)

test("create_request never sends program commands as the pane process", function()
  local s = snapshot.session_from_view(view, blocks)
  local req = restore.create_request(s, "work")
  local text = rex.json.encode(req)
  eq(text:find("command") == nil, true)
  eq(text:find("nvim") == nil, true)
end)

test("plan: missing sessions and relaunch candidates", function()
  local s = snapshot.session_from_view(view, blocks)
  local gone = { session_id = "session:2", label = "gone", windows = s.windows }
  local snap = { saved_at = 1000, sessions = { s, gone } }
  local live = { { session_id = "session:1", label = "work", block_ids = { ["block:b"] = true, ["block:d"] = true } } }
  local probes = {}
  local function probe(_, bid)
    probes[#probes + 1] = bid
    if bid == "block:d" then return { idle = true } end
    return { key = "tail" } -- still running: must not be offered
  end
  local p = plan.build(snap, live, probe, cfg)
  eq(#p.missing, 1); eq(p.missing[1].label, "gone")
  eq(p.natively_restored, 1); eq(p.total, 2)
  eq(#p.relaunch, 1)
  eq(p.relaunch[1].block_id, "block:d")
  eq(p.relaunch[1].argv, { "nvim", "main.go" })
  eq(#probes, 2, "only allowlisted panes are probed")
  local text = plan.describe(p, 1000 + 7200)
  eq(text:find("gone", 1, true) ~= nil, true)
  eq(text:find("nvim main.go", 1, true) ~= nil, true)
  eq(text:find("2 h ago", 1, true) ~= nil, true)
end)

test("plan: matching by label when IDs changed", function()
  local s = snapshot.session_from_view(view, blocks)
  local p = plan.build({ sessions = { s } }, { { session_id = "session:new", label = "work", block_ids = {} } },
    function() return { idle = true } end, cfg)
  eq(#p.missing, 0); eq(#p.relaunch, 0)
  eq(plan.is_empty(p), true)
end)

test("plan: positional fallback when block IDs changed", function()
  local s = snapshot.session_from_view(view, blocks)
  local function tiled(layout) return { layers = { { kind = "tiled", layout = layout } } } end
  local live_view = { windows = {
    tiled({ split = { before = { block_id = "n:a" }, after = { split = { before = { block_id = "n:b" }, after = { block_id = "n:c" } } } } }),
    tiled({ block_id = "n:d" }),
  } }
  local live = { { session_id = "session:9", label = "work", block_ids = {}, view = live_view } }
  local p = plan.build({ sessions = { s } }, live, function() return { idle = true } end, cfg)
  eq(#p.relaunch, 2)
  eq(p.relaunch[1].block_id, "n:b"); eq(p.relaunch[1].argv, { "tail", "-f", "app.log" })
  eq(p.relaunch[2].block_id, "n:d"); eq(p.relaunch[2].session_id, "session:9")
  -- A window whose pane count changed is not guessed at.
  live_view.windows[1] = tiled({ split = { before = { block_id = "n:a" }, after = { block_id = "n:b" } } })
  p = plan.build({ sessions = { s } }, live, function() return { idle = true } end, cfg)
  eq(#p.relaunch, 1); eq(p.relaunch[1].block_id, "n:d")
end)

test("content_key ignores timestamps", function()
  local a = { saved_at = 1, sessions = { { session_id = "s", windows = {} } } }
  local b = { saved_at = 2, sessions = { { session_id = "s", windows = {} } } }
  eq(snapshot.content_key(a), snapshot.content_key(b))
end)

test("describe: an unchanged snapshot says when it was last known current", function()
  local p = { saved_at = 1000, checked_at = 1000 + 36000, missing = {}, relaunch = {}, total = 0, natively_restored = 0 }
  local first = plan.describe(p, 1000 + 72000):match("^[^\n]*")
  eq(first:find("still current at", 1, true) ~= nil, true, first)
  eq(first:find("(10 h ago)", 1, true) ~= nil, true, first)
  p.checked_at = nil
  first = plan.describe(p, 1000 + 72000):match("^[^\n]*")
  eq(first:find("(20 h ago)", 1, true) ~= nil, true, first)
  eq(first:find("still current", 1, true), nil, first)
end)

test("scrollback: block ids never become paths", function()
  eq(scrollback.block_id("block:01a1c990-81f2-73d0"), "01a1c990-81f2-73d0")
  eq(scrollback.block_id("block:../../etc"), nil)
  eq(scrollback.block_id("block:a/b"), nil)
  eq(scrollback.block_id(""), nil)
  eq(scrollback.block_id(nil), nil)
end)

test("scrollback: clean strips escapes, keeps the tail, drops the prompt", function()
  local raw = "one\n\27]52;c;ZXZpbA==\7two\27[31m red\n\n" .. "three\r\n\194\155x\n❯ \n\n"
  eq(scrollback.clean(raw, 10, false), "one\n]52;c;ZXZpbA==two[31m red\n\nthree\nx\n❯")
  eq(scrollback.clean(raw, 10, true), "one\n]52;c;ZXZpbA==two[31m red\n\nthree\nx")
  eq(scrollback.clean(raw, 2, true), "three\nx")
  eq(scrollback.clean("\n\n", 10, true), "")
end)

test("scrollback: replay banners are dropped, the replayed output kept", function()
  local raw = "── output from before Rex restarted · saved Mon 10:25 ──\nold\n── end of restored output ──\nnew\n❯"
  eq(scrollback.clean(raw, 10, true), "old\nnew")
end)

-- A fake server for the tracker: sessions appear without any event, as when
-- one is created while the saver is still starting.
local function fake_server()
  local srv = { sessions = {} }
  local view = { session_id = "s1", label = "work", windows = { {
    window_id = "w1",
    layers = { { kind = "tiled", layout = { block_id = "b1" },
                 blocks = { { block_id = "b1", creator_name = "com.superlogical.terminal" } } } },
  } } }
  srv.call = function(method, params)
    if method == "session.list" then
      local out = {}
      for _, sid in ipairs(srv.sessions) do out[#out + 1] = { session_id = sid } end
      return { sessions = out }
    elseif method == "session.view" and params.session_id == "s1" and #srv.sessions > 0 then
      return view
    end
    return nil, "not found"
  end
  return srv
end
local function with_fake(srv, fn)
  local real_call, real_probe = util.call, snapshot.probe_process
  util.call = srv.call
  snapshot.probe_process = function() return { ancestors = { { name = "zsh", cwd = "/tmp" } } } end
  local ok, err = pcall(fn)
  util.call, snapshot.probe_process = real_call, real_probe
  if not ok then error(err, 0) end
end
for _, case in ipairs({ { "session", "s1" }, { "block", "b1" } }) do
  test("a session missed at startup is saved on its next " .. case[1] .. " event", function()
    local srv = fake_server()
    with_fake(srv, function()
      local t = snapshot.tracker(cfg)
      t:mark_all(); assert(t:refresh())
      eq(#t:snapshot().sessions, 0, "before:")
      srv.sessions = { "s1" }  -- created before the saver listened: no session_created
      if case[1] == "session" then t:mark_session(case[2]) else t:mark_block(case[2]) end
      assert(t:refresh())
      eq(#t:snapshot().sessions, 1, "after:")
    end)
  end)
end

-- Rex's own program resume (Rex 0.1.0-preview.24 and later).
local function rex_view()
  local b = {}
  for id, v in pairs(blocks) do b[id] = v end
  b["block:d"] = { label = "shell", cwd = "/d", program = { key = "nvim", argv = { "nvim", "main.go" }, rex = true } }
  return snapshot.session_from_view(view, b)
end
test("plan: a program that reported to Rex is left to Rex in a session Rex restored", function()
  local s = rex_view()
  local live = { { session_id = "session:1", label = "work", block_ids = { ["block:b"] = true, ["block:d"] = true } } }
  local idle = function() return { idle = true } end
  local p = plan.build({ saved_at = 1, sessions = { s } }, live, idle, cfg)
  eq(#p.relaunch, 1); eq(p.relaunch[1].block_id, "block:b", "tail did not report: still ours")
  eq(p.relaunch[1].in_place, true)
  eq(p.left_to_rex, 1)
  eq(plan.describe(p, 2):find("Rex's own program resume decides about 1 program", 1, true) ~= nil, true)
  p = plan.build({ saved_at = 1, sessions = { s } }, live, idle, config.merge({ defer_to_rex = false }))
  eq(#p.relaunch, 2, "defer_to_rex = false")
end)
test("restore: a session Rex lost still gets the reported program back", function()
  local _, leaves = restore.create_request(rex_view(), "work")
  local argv = programs.restore_argv(leaves[2].leaves[1].program, "/d", cfg)
  eq(argv, { "nvim", "main.go" })
end)
test("relaunch: never types into an existing pane that is not at a prompt", function()
  local real_probe, real_call, real_sleep = snapshot.probe_process, util.call, rex.sleep
  local writes = {}
  util.call = function(method, params)
    if method == "block.method" and params.method == "write" then writes[#writes + 1] = params.args.data return {} end
    return nil, "unexpected"
  end
  rex.sleep = function() end
  local fg = "top"
  snapshot.probe_process = function() return { foreground = { argv0 = fg } } end
  local ok, err = pcall(function()
    local done, msg, skipped = restore.relaunch({ session_id = "s", block_id = "b", argv = { "top" }, in_place = true })
    eq({ done, skipped, #writes }, { false, true, 0 }, "busy pane:")
    eq(msg:find("busy", 1, true) ~= nil, true)
    fg = "-zsh"
    done = restore.relaunch({ session_id = "s", block_id = "b", argv = { "top" }, in_place = true })
    eq({ done, writes[1] }, { true, "top\r" }, "at a prompt:")
    -- A pane the restore just created still gets its command once the wait ends.
    fg = "top"; writes = {}
    done = restore.relaunch({ session_id = "s", block_id = "n", argv = { "less", "x" } })
    eq({ done, writes[1] }, { true, "less x\r" }, "new pane:")
  end)
  snapshot.probe_process, util.call, rex.sleep = real_probe, real_call, real_sleep
  if not ok then error(err, 0) end
end)
test("tracker: notes programs that reported to Rex, and stops asking an older Rex", function()
  local srv = fake_server(); srv.sessions = { "s1" }
  local real_records, real_argv = snapshot.resume_records, programs.read_argv
  local asked, answer = 0, { records = { { chosen = true, trusted = false, untrusted_reason = "no_rule" } } }
  snapshot.resume_records = function() asked = asked + 1 if answer then return answer end return nil, 'block 1 has no method "program_resume_records"' end
  programs.read_argv = function() return { "nvim", "x" } end
  local ok, err = pcall(function()
    with_fake(srv, function()
      snapshot.probe_process = function() return { foreground = { argv0 = "nvim", pid = 7, cwd = "/tmp" } } end
      local t = snapshot.tracker(cfg)
      t:mark_all(); assert(t:refresh())
      local leaf = t:snapshot().sessions[1].windows[1].layout.block
      eq(leaf.program.rex, true, "untrusted record still counts:")
      answer = nil
      local t2 = snapshot.tracker(cfg)
      t2:mark_all(); assert(t2:refresh()); t2:mark_all(); assert(t2:refresh())
      eq(t2:snapshot().sessions[1].windows[1].layout.block.program.rex, nil, "older Rex:")
    end)
  end)
  snapshot.resume_records, programs.read_argv = real_records, real_argv
  if not ok then error(err, 0) end
  eq(asked, 2, "older Rex is asked once")
end)

test("actions: palette results read as a sentence", function()
  local actions = require("resurrect.actions")
  local t, l = actions.describe("save", { ok = true, changed = false, sessions = 2, windows = 3, panes = 4 })
  eq(t, "Saved 2 sessions, 3 windows, 4 panes"); eq(l, { "Nothing changed since the last save." })
  t, l = actions.describe("restore", { ok = true, created = 0, relaunched = 0 },
    { "Nothing to restore: everything in the snapshot is already open." })
  eq(t, "Nothing to restore"); eq(#l, 1)
  t = actions.describe("restore", { ok = true, created = 1, relaunched = 2, errors = {} })
  eq(t, "Restored 1 sessions, 2 programs")
  t, l = actions.describe("restore", { ok = false, error = "no snapshot has been saved yet" })
  eq(t, "Nothing restored"); eq(l, { "no snapshot has been saved yet" })
  t, l = actions.describe("status", { on_restart = "ask", history = 0, state_dir = "/s" })
  eq(t, "Nothing saved yet"); eq(l, { "On restart: ask", "0 older snapshots in /s" })
end)

test("actions: the notice pane floats top-right, unfocused, and runs no shell", function()
  local actions = require("resurrect.actions")
  local l = actions.notice_layer("session:x", "Saved", { "a", "b" }, 5)
  eq(l.session_id, "session:x"); eq(l.focus, false)
  eq(l.bounds[1] + l.bounds[3] <= 1, true, "fits")
  eq(l.bounds[1] >= 0.5 and l.bounds[2] < 0.1, true, "top-right")
  local o = l.layout.block.options
  eq(o.shell, "none"); eq(l.layout.block.label, "rex-resurrect-notice")
  eq({ o.command[5], o.command[6], o.command[7], o.command[8] }, { "5", "Saved", "a", "b" })
end)

test("regression: runtime keeps table state across caught errors", function()
  local st = { n = 0 }
  local function inc() st.n = st.n + 1 end
  for i = 1, 5 do pcall(function() inc(); if i == 2 then pcall(error, "x") end end) end
  eq(st.n, 5)
end)

print(string.format("%d passed, %d failed", R.passed, #R.failed))
for _, f in ipairs(R.failed) do print("FAIL " .. f) end
if #R.failed > 0 then rex.stop(1) end
return { passed = R.passed, failed = #R.failed }
