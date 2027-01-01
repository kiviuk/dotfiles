#!/usr/bin/env bash
# Tests for dotfiles.sh. Uses temporary directories only.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="$SCRIPT_DIR/dotfiles.sh"
TMP="$(mktemp -d /tmp/dotfiles-test.XXXXXX)"
THOME="$TMP/home"
TREPO="$TMP/repo"
TBARE="$TMP/remote.git"

export GIT_AUTHOR_NAME="dotfiles test"
export GIT_AUTHOR_EMAIL="test@example.invalid"
export GIT_COMMITTER_NAME="dotfiles test"
export GIT_COMMITTER_EMAIL="test@example.invalid"
export GIT_CONFIG_NOSYSTEM=1

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  printf 'temp dir kept for review: %s\n' "$TMP" >&2
  exit 1
}

pass() {
  printf 'ok: %s\n' "$*"
}

run() {
  HOME="$THOME" DOTFILES_REMOTE="$TBARE" bash "$TREPO/dotfiles.sh" "$@"
}

mkdir -p "$TREPO" \
  "$THOME/.config/hypr" \
  "$THOME/.config/waybar" \
  "$THOME/.config/gtk-3.0" \
  "$THOME/.config/Thunar" \
  "$THOME/.config/nvim" \
  "$THOME/.local/bin" \
  "$THOME/.themes/Demo/gtk-3.0"

cp "$SCRIPT" "$TREPO/dotfiles.sh"
cp "$SCRIPT_DIR/.gitignore" "$TREPO/.gitignore"

printf 'export ZSH=test\n' > "$THOME/.zshrc"
printf '# hypr\n' > "$THOME/.config/hypr/hyprland.lua"
printf '{}\n' > "$THOME/.config/waybar/config.jsonc"
printf 'gtk\n' > "$THOME/.config/gtk-3.0/gtk.css"
printf '<actions/>\n' > "$THOME/.config/Thunar/uca.xml"
printf 'accel\n' > "$THOME/.config/Thunar/accels.scm"
printf -- '-- nvim\n' > "$THOME/.config/nvim/init.lua"
printf '#!/bin/sh\n' > "$THOME/.local/bin/network-tray.py"
printf 'theme\n' > "$THOME/.themes/Demo/gtk-3.0/gtk.css"
printf 'old settings\n' > "$THOME/.config/pavucontrol.ini"

git -C "$TREPO" init -q -b main
git init -q --bare -b main "$TBARE"

run import > "$TMP/import-dry.out"
[ -f "$THOME/.zshrc" ] || fail "dry run moved .zshrc"
[ ! -e "$TREPO/zsh/.zshrc" ] || fail "dry run created a repo file"
pass "import dry run changes nothing"

run import --apply > "$TMP/import-apply.out"
[ -L "$THOME/.zshrc" ] || fail ".zshrc is not a symlink"
[ "$(readlink -f "$THOME/.zshrc")" = "$(readlink -f "$TREPO/zsh/.zshrc")" ] || fail ".zshrc points to the wrong path"
[ -L "$THOME/.config/gtk-3.0" ] || fail "gtk-3.0 is not a symlink"
[ -L "$THOME/.config/Thunar/uca.xml" ] || fail "uca.xml is not a symlink"
[ -L "$THOME/.local/bin/network-tray.py" ] || fail "network-tray.py is not a symlink"
[ -f "$THOME/.config/Thunar/accels.scm" ] || fail "accels.scm is missing"
[ ! -L "$THOME/.config/Thunar/accels.scm" ] || fail "accels.scm became a symlink"
[ "$(cat "$THOME/.zshrc")" = "export ZSH=test" ] || fail "content changed after move"
pass "import moved files and created links"

before="$(readlink "$THOME/.zshrc")"
run import --apply > "$TMP/import-second.out"
after="$(readlink "$THOME/.zshrc")"
[ "$before" = "$after" ] || fail "second import changed the link"
pass "second import is a no-op"

run status > "$TMP/status.out"
pass "status reports no WRONG entries"

run unstow zsh > /dev/null
[ ! -L "$THOME/.zshrc" ] && [ ! -e "$THOME/.zshrc" ] || fail "unstow left .zshrc behind"
[ -f "$TREPO/zsh/.zshrc" ] || fail "unstow removed the repo file"
run stow zsh > /dev/null
[ -L "$THOME/.zshrc" ] || fail "stow did not restore .zshrc"
pass "unstow and stow work"

CONFLICT_HOME="$TMP/home-conflict"
mkdir -p "$CONFLICT_HOME"
printf 'real file\n' > "$CONFLICT_HOME/.zshrc"
if HOME="$CONFLICT_HOME" bash "$TREPO/dotfiles.sh" stow zsh > /dev/null 2>&1; then
  fail "stow accepted a real file"
fi
[ -f "$CONFLICT_HOME/.zshrc" ] || fail "conflict test removed the real file"
[ ! -L "$CONFLICT_HOME/.zshrc" ] || fail "conflict test replaced the real file"
pass "stow refuses a real file"

if HOME="$CONFLICT_HOME" bash "$TREPO/dotfiles.sh" import > /dev/null 2>&1; then
  fail "import accepted an existing destination"
fi
pass "import refuses a conflicting destination"

mv "$THOME/.config/pavucontrol.ini" "$TMP/pavucontrol-link.old"
printf 'new settings\n' > "$THOME/.config/pavucontrol.ini"
if run status > "$TMP/status-overwritten.out" 2>&1; then
  fail "status accepted an overwritten symlink"
fi
printf 'n\n' | run repair xdg > "$TMP/repair-cancel.out"
[ ! -L "$THOME/.config/pavucontrol.ini" ] || fail "repair cancel restored the link"
[ "$(cat "$TREPO/xdg/.config/pavucontrol.ini")" = "old settings" ] || fail "repair cancel changed the repo file"
[ "$(cat "$THOME/.config/pavucontrol.ini")" = "new settings" ] || fail "repair cancel changed the current file"
printf 'y\n' | run repair xdg > "$TMP/repair-apply.out"
[ -L "$THOME/.config/pavucontrol.ini" ] || fail "repair did not restore the symlink"
[ "$(readlink -f "$THOME/.config/pavucontrol.ini")" = "$(readlink -f "$TREPO/xdg/.config/pavucontrol.ini")" ] || fail "repair link points to the wrong path"
[ "$(cat "$TREPO/xdg/.config/pavucontrol.ini")" = "new settings" ] || fail "repair did not update the repo file"
[ "$(cat "$THOME/.config/pavucontrol.ini")" = "new settings" ] || fail "repair changed the current content"
run repair xdg > "$TMP/repair-none.out"
run status > "$TMP/status-repaired.out"
pass "repair adopts overwritten files and restows them"

run verify > "$TMP/verify.out"
pass "verify passes"

run push "test import" > "$TMP/push1.out"
[ "$(git --git-dir="$TBARE" rev-list --count main)" = "1" ] || fail "first push did not create one commit"
[ "$(git -C "$TREPO" remote get-url origin)" = "$TBARE" ] || fail "origin was not set"
run push "no changes" > "$TMP/push2.out"
[ "$(git --git-dir="$TBARE" rev-list --count main)" = "1" ] || fail "second push created an empty commit"
pass "push commits once and skips empty commits"

mkdir -p "$TREPO/zsh/.config/zsh"
printf 'api=sk-%s\n' 'test1234567890' > "$TREPO/zsh/.config/zsh/leak.txt"
if run verify > "$TMP/verify-secret.out" 2>&1; then
  fail "verify accepted secret-like content"
fi
before_count="$(git --git-dir="$TBARE" rev-list --count main)"
if run push "secret" > "$TMP/push-secret.out" 2>&1; then
  fail "push accepted secret-like content"
fi
after_count="$(git --git-dir="$TBARE" rev-list --count main)"
[ "$before_count" = "$after_count" ] || fail "push committed secret-like content"
pass "verify and push refuse secret-like content"

printf 'ALL TESTS PASSED. Temp files remain in %s\n' "$TMP"
