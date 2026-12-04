#!/bin/sh
# install.sh asks before adding the shell hook, and uninstall.sh takes it out.
# Runs in a throwaway HOME with a stub rex, and always with --no-service, so it
# never touches the real rc files, Rex or the saver.
#   sh tests/shell-hook.sh
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin"
cat >"$T/bin/rex" <<'EOF'
#!/bin/sh
# config check passes; everything else (reload, skill status) has no server.
for a in "$@"; do [ "$a" = check ] && exit 0; done
exit 1
EOF
chmod +x "$T/bin/rex"

pass=0 fail=0
ok() { pass=$((pass + 1)); echo "ok   $1"; }
no() { fail=$((fail + 1)); echo "FAIL $1"; }
check() { if eval "$2"; then ok "$1"; else no "$1"; fi; }

fresh() { rm -rf "$T/home"; mkdir -p "$T/home"; }
env_run() {
  env -i HOME="$T/home" SHELL=/bin/zsh PATH="$T/bin:/usr/bin:/bin" \
    XDG_CONFIG_HOME="$T/home/.config" XDG_STATE_HOME="$T/home/.state" TERM=dumb "$@"
}
# Run with a terminal on stdin/stdout, typing $1 once the question shows
# (script(1) can't do this: it sends EOF as soon as its input ends).
tty_run() {
  answer=$1; shift
  env_run python3 -c '
import os, pty, sys
pid, fd = pty.fork()
if pid == 0:
    os.execvp(sys.argv[2], sys.argv[2:])
out, sent = b"", False
while True:
    try:
        chunk = os.read(fd, 4096)
    except OSError:
        break
    if not chunk:
        break
    out += chunk
    if not sent and b"[y/N]" in out:
        os.write(fd, sys.argv[1].encode() + b"\n")
        sent = True
os.waitpid(pid, 0)
sys.stdout.write(out.decode(errors="replace"))
' "$answer" "$@"
}
RC=$T/home/.zshrc
blocks() { grep -cx '# >>> rex-resurrect >>>' "$RC" 2>/dev/null || true; }

echo "1. no terminal, no flag: prints the line, changes nothing"
fresh
out=$(env_run sh "$ROOT/install.sh" --no-service </dev/null 2>&1)
check "rc file not created" '[ ! -e "$RC" ]'
check "hint printed" 'echo "$out" | grep -q "add to ~/.zshrc"'

echo "2. --shell-hook adds it once"
fresh; printf 'export KEEP=1\n' >"$RC"
env_run sh "$ROOT/install.sh" --no-service --shell-hook </dev/null >/dev/null 2>&1
env_run sh "$ROOT/install.sh" --no-service --shell-hook </dev/null >/dev/null 2>&1
check "one block after two installs" '[ "$(blocks)" = 1 ]'
check "existing content kept" 'grep -qx "export KEEP=1" "$RC"'
check "backup made" 'ls "$T/home"/.zshrc.bak-* >/dev/null 2>&1'
check "line uses \$HOME" 'grep -qF "[ -r \"\$HOME/.config/rex/resurrect/shell/rex-resurrect.zsh\" ]" "$RC"'
line=$(grep -F 'rex-resurrect.zsh' "$RC")
check "the line finds the hook file" 'env_run sh -c "$(echo "$line" | sed "s/ && .*//")"'
check "zsh parses the rc file" '! command -v zsh >/dev/null || zsh -n "$RC"'

echo "3. in a terminal: y adds it, Enter doesn't"
fresh
out=$(tty_run y sh "$ROOT/install.sh" --no-service 2>&1)
check "asked" 'echo "$out" | grep -q "Add it to ~/.zshrc? \[y/N\]"'
check "y adds the block" '[ "$(blocks)" = 1 ]'
out=$(tty_run y sh "$ROOT/install.sh" --no-service 2>&1)
check "not asked again once added" '! echo "$out" | grep -q "Add it to"'
fresh
tty_run "" sh "$ROOT/install.sh" --no-service >/dev/null 2>&1
check "Enter adds nothing" '[ ! -e "$RC" ]'
fresh
out=$(tty_run y sh "$ROOT/install.sh" --no-service --no-shell-hook 2>&1)
check "--no-shell-hook never asks" '! echo "$out" | grep -q "Add it to" && [ ! -e "$RC" ]'

echo "4. uninstall takes the block out, keeps the rest and the symlink"
fresh; mkdir -p "$T/home/dotfiles"; printf 'export KEEP=1\n' >"$T/home/dotfiles/zshrc"
ln -s "$T/home/dotfiles/zshrc" "$RC"
env_run sh "$ROOT/install.sh" --no-service --shell-hook </dev/null >/dev/null 2>&1
check "added through the symlink" '[ "$(grep -c rex-resurrect.zsh "$T/home/dotfiles/zshrc")" = 1 ]'
out=$(env_run sh "$ROOT/uninstall.sh" --no-service 2>&1)
check "block removed" '! grep -q rex-resurrect "$RC"'
check "rest kept" 'grep -qx "export KEEP=1" "$RC"'
check "still a symlink" '[ -L "$RC" ]'
check "uninstall says so" 'echo "$out" | grep -q "removed the shell hook"'

echo "5. a line added by hand is left alone"
fresh
printf '%s\n' '[ -r ~/.config/rex/resurrect/shell/rex-resurrect.zsh ] && . ~/.config/rex/resurrect/shell/rex-resurrect.zsh' >"$RC"
out=$(tty_run y sh "$ROOT/install.sh" --no-service 2>&1)
check "not asked when the hook is already there" '! echo "$out" | grep -q "Add it to"'
env_run sh "$ROOT/uninstall.sh" --no-service >/dev/null 2>&1
check "hand-added line stays" 'grep -q rex-resurrect.zsh "$RC"'

echo "$pass passed, $fail failed"
[ "$fail" = 0 ]
