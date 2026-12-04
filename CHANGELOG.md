# Changelog

## v0.1.8 — 2026-12-05

* **Setup asks to add the shell hook** (per-pane history and output) to
  `~/.zshrc` or `~/.bashrc`, between markers, with a backup. Answer `y` to add
  it; Enter skips it. `--shell-hook` adds it without asking, `--no-shell-hook`
  never asks, and with no terminal the line is printed as before. Removing
  rex-resurrect takes the block out again.

## v0.1.7 — 2026-12-04

* **Palette results show in a small floating pane** at the top right of the
  window, which closes itself after 5 seconds (15 when a restore reports
  errors) and never takes focus. The `rex.ui` list from v0.1.5 needs a Rex
  server and app of matching versions; a server older than its apps refuses
  it ("unsupported"), which is why nothing appeared.
* **New setting `palette_result`**: `"pane"` (default) or `"list"`, Rex's
  palette-style list (`rex.ui`) that you close yourself. Each falls back to
  the other when it can't be shown. Read each time an action runs.

## v0.1.6 — 2026-12-04

* Checked against Rex 1.0.1's documentation and API:
  * The saver's event handlers take Rex's `(ctx, ev)`; they read the
    context's IDs before, which only matched by coincidence.
  * `resurrect_restore` declares its `from` argument, so Rex rejects a
    misspelled one instead of ignoring it.
  * Setup says when Claude Code's Rex hook (`rex skill setup`) is missing:
    without it Rex can't resume Claude itself, and rex-resurrect reopens it
    with `claude --continue`.
  * With Homebrew, setup says whether the saver is running or still needs
    `brew services start rex-resurrect`.

## v0.1.5 — 2026-12-04

* **Fix: palette actions showed nothing.** Save, Restore and Status ran but
  returned their result to nowhere; from the palette or a key they now show
  it (for example "Nothing to restore" or "Saved 2 sessions, …"). `rex do`
  still prints JSON and never waits on the app.
* **Fix: `rex do resurrect_restore from=…` ignored `from`.** Rex passes an
  action's context first and its arguments second; the arguments now reach
  the command.
* Tested with Rex 1.0.1.

## v0.1.4 — 2026-12-01

* **Fix: updating on macOS could leave the saver stopped.** `install.sh`
  (and so `get.sh`) loaded the new launch agent while launchd was still
  removing the old one, which fails with "Bootstrap failed: 5". It now waits
  for the old one to go and retries.
* **Fix: `install.sh` failed on Linux without systemd** (containers, Alpine
  with OpenRC, WSL without systemd) after it had installed the plugin. It now
  says how to start the saver and finishes.

## v0.1.3 — 2026-11-30

* **Works with Rex's own program resume** (Rex 0.1.0-preview.24 and later).
  A program that has reported to Rex how to resume it, such as Claude Code
  through Rex's hook, is left to Rex in the sessions Rex restored, so your
  Rex resume rules decide, and rex-resurrect never brings back something they
  leave out. Programs that never reported are reopened as before, and so is
  everything in a session Rex lost. `defer_to_rex = false` turns this off.
  The saver notices a report the moment Rex does (Rex's
  `program_resume_changed` event), since Claude Code reports a few seconds
  after it starts. Checked with real Claude Code and Rex's hook.
* **Fix: a command is never typed into a busy pane.** Reopening a program in
  an existing pane used to type the command after 4 seconds even if no shell
  prompt had appeared, so it could land in a program that Rex, or you, had
  started there meanwhile. Now such a pane is skipped.
* Tests: `tests/rex-resume.sh` runs rex-resurrect next to Rex's program
  resume, with a program that reports itself seconds after it starts, as
  Claude Code does; `tests/linux.sh` runs it too.

## v0.1.2 — 2026-11-24

* **Fix: a session created while the saver was starting could go unsaved**
  for up to 5 minutes. This happens most often at login, when Rex and the
  saver start together. An event about a session or pane the saver hasn't
  seen now makes it re-read the session list.
* **Fix: stopping the saver no longer marks it as failed** under systemd
  (`systemctl --user stop`, `brew services stop`). The saver now exits 0 when
  it is stopped.
* `rex-resurrect help` lists only the commands.
* Homebrew on Linux is tested (install, `brew test`, `setup`,
  `brew services`, removal), and `brew audit --strict --online` passes.
  Upgrading from v0.1.1 (`brew upgrade` then `brew services restart`) and
  the saver starting at login are tested on macOS and Linux.
* Tests: `tests/shell-e2e.sh` can run after your own zsh config
  (`RR_TEST_RC=~/.zshrc`, read only), and no longer depends on timing in two
  places. `tests/systemd.sh` checks for a clean stop. The VM tests run from
  their own checkout instead of a fixed `~/rr`.

## v0.1.1 — 2026-11-24

First public release.

* **Shell history and output (optional).** A zsh or bash hook gives each
  plain shell block its own command history and saves its recent output.
  After Rex restarts, up-arrow starts with that block's commands, and the
  old output is printed once, dimmed. Nothing is run again.
* **Clearer snapshot age.** When nothing changed for a while, the restore
  prompt now says when the snapshot was last confirmed current, not only
  when it last changed ("snapshot from Mon 00:40, still current at Mon 10:25").
* **New install methods.** `get.sh` (a one-line install from the latest
  GitHub release, checked against `SHA256SUMS`) and a Homebrew formula
  (`brew install dhanesh/tap/rex-resurrect`).
* New options: `confirm_interval`, `scrollback_lines`, `scrollback_poll`.
* MIT license.

## v0.1.0 — 2026-11-12

Initial version, not released as a download: event-driven saver, restore
prompt after a server restart, program allowlist, `install.sh` for macOS
(launchd), Linux (systemd) and FreeBSD (`daemon(8)` + cron).
