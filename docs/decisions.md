# Decisions

Decisions made by the project owner, newest last.

| Date | Decision | Notes |
|---|---|---|
| 2026-11-12 | Complement Rex's native restore instead of replacing it | The plugin stays silent when Rex restored everything, and only adds what Rex skipped. |
| 2026-11-12 | Reopen programs from a safe allowlist only | Anything not on the list comes back as a shell in the right folder, and its arguments are never written to disk. |
| 2026-11-23 | Distribute through GitHub releases (`get.sh`) and a Homebrew tap | Repo `dhanesh/rex-resurrect`, tap `dhanesh/homebrew-tap`. Not yet published. |
| 2026-11-24 | Plain shell blocks get their history and output back: build both | An opt-in shell hook (zsh, bash) keeps per-block history and saves recent output, which is printed once after a restart. Unlike the snapshot, these files can contain any command's arguments and output, so they are kept only for hooked blocks (mode 0700). |
| 2026-11-24 | Fix the misleading snapshot age now | The prompt says when an unchanged snapshot was last confirmed current, not just when it last changed. |
| 2026-11-24 | Publish: public repo `dhanesh/rex-resurrect`, MIT license, first release `v0.1.1` | v0.1.0 stays an unreleased tag (its tree has no `get.sh`). Commits use the GitHub no-reply address. |
| 2026-11-24 | Make the documentation complete for anyone to install and use | README covers requirements, each install method, checking it works, updating, removing, files, and troubleshooting. |
| 2026-11-24 | Verify what v0.1.1 left unverified (own zsh config, Homebrew on macOS and Linux, `brew audit`), fix what that finds, and send the fixes as a pull request | Fixes go to v0.1.2, released after the PR is merged. |
| 2026-11-24 | Verify the two items left unverified: `brew upgrade` from v0.1.1, and `brew services` starting the saver at login | Done before release, without publishing: a locally built v0.1.2 archive stands in for the release, in a throwaway VM and on the Mac (restored afterwards). Login: a PAM login session in the VM with linger off, and launchd's bootstrap of the agent on the Mac. |
| 2026-11-24 | PR #1 merged: release v0.1.2 and update the tap | Released from `main`; `brew upgrade` from v0.1.1 and the one-line install were checked against the published release. |
| 2026-11-24 | Remove the Gmail address from the public history; turn on GitHub email privacy and blocking pushes that expose it | `main` rewritten from the PR #1 merge commit onward (same trees, messages, dates; author email now the no-reply address); v0.1.2 tag moved, published archive unchanged (contents identical). |
| 2026-11-29 | Test rex-resurrect on Rex 0.1.0-preview.25 (its own program resume) and adapt in a PR | Tested in throwaway VMs and containers only; the Mac keeps preview.23. |
| 2026-11-30 | Test what PR #2 left untested (real Claude Code with Rex's hook) before going further | Tested on the Mac against a throwaway Rex preview.25 server (downloaded to the scratchpad); the installed preview.23 and the real server untouched. Found and fixed in PR #2: Claude reports after rex-resurrect's first look, so the saver now listens for Rex's `program_resume_changed`. |
| 2026-11-30 | PR #2 merged: release v0.1.3 and update the tap | Released from `main` the same way as v0.1.2. |
| 2026-12-01 | Upgrade Rex on the Mac and retest | Rex.app had already staged server preview.25 (build 2181); it takes over when the server restarts, which ends every program in the session, so that restart is left to the user. Live rex-resurrect updated to v0.1.3 first; that update hit the launchd "Bootstrap failed: 5" race in install.sh, fixed locally with the no-systemd Linux case (not yet pushed). |
| 2026-12-01 | PR #3 merged: release v0.1.4 and update the tap | Released from `main` the same way as v0.1.3. |
| 2026-12-02 | Install rex-resurrect from Homebrew on the Mac and make sure it all works before the Rex server restart | brew install dhanesh/tap/rex-resurrect (v0.1.4), rex-resurrect setup (retired the one-line install's launchd agent, linked the plugin), brew services start. One saver, saving; snapshot holds all 10 windows with each Claude's --resume command. |
| 2026-12-04 | User: no restore prompt seen since the first few times, and palette actions do nothing (this Mac and others) | Found: this Mac's server hasn't restarted since 25 Nov (no prompt was due); the Air has no rex-resurrect installed at all; palette actions ran but showed nothing, and `rex do … from=` was ignored (Rex calls run(ctx, args)). Fixed both in the repo (uncommitted, unreleased); tested on preview.23 and on Rex 1.0.1, now staged by Rex.app. |
| 2026-12-04 | PR #4 merged: release v0.1.5 and update the tap | Released from `main` the same way as v0.1.4. |
| 2026-12-04 | Check the latest Rex (1.0.1) docs, skill and API so the Homebrew setup covers everything rex-resurrect needs | Read the 1.0.1 docs and CLI help. Init.lua still cannot run a background service, so brew services stays. Fixed on branch rex-1.0-fit: handler (ctx, ev), restore args schema, setup hints for the Claude hook and the brew saver. Not committed: the PR waits for the user. |
| 2026-12-04 | PR #5 merged: release v0.1.6 and update the tap | Released from `main` the same way as v0.1.5. |
