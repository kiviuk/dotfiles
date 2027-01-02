#!/usr/bin/env bash
# Manage this dotfiles repo with GNU Stow.
# Usage: bash ~/dotfiles/dotfiles.sh <command> [args]

set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REMOTE_NAME="origin"
REMOTE_URL="${DOTFILES_REMOTE:-git@github.com:kiviuk/dotfiles.git}"
BRANCH="main"
MAX_FILE_BYTES=$((5 * 1024 * 1024))

# Each entry is "<path under $HOME>|<path under repo>".
# The package name is the first path segment on the repo side.
#
# Example:
#
#  Given:
#
#   ~/a/b/x.xonf
#   ~/.q/w/x.conf
#
#  You want
#
#  1) ~/a to be a symlink to the repo,
#  2) ~/.q/w/x.conf to be a symlink while .q and .q/w stay real folders.
#
# Add these two lines to MOVES in dotfiles.sh:
# ```sh
#     "a|a/a"
#     ".q/w/x.conf|q/.q/w/x.conf"
# ```
# Then run:
# 1. bash ./dotfiles.sh import to check that both lines show move with no CONFLICT.
# 2. bash ./dotfiles.sh import --apply to move both paths into the repo and stow all packages, including the new a and q.
# 3. bash ./dotfiles.sh status to check that both paths show OK.
MOVES=(
  "bin|bin/bin"
  "Documents|public/documents/Documents"
  ".local/bin/install-logitech-receiver-reset|local-bin/.local/bin/install-logitech-receiver-reset"
  ".local/bin/logitech-receiver-reset|local-bin/.local/bin/logitech-receiver-reset"
  ".local/bin/piagent|local-bin/.local/bin/piagent"
  ".local/bin/rekindle|local-bin/.local/bin/rekindle"
  ".local/bin/tmux-attach|local-bin/.local/bin/tmux-attach"
  ".config/workmux|workmux/.config/workmux"
  ".zshrc|zsh/.zshrc"
  ".zshenv|zsh/.zshenv"
  ".zprofile|zsh/.zprofile"
  ".eza|zsh/.eza"
  ".zalias|zsh/.zalias"
  ".config/zsh|zsh/.config/zsh"
  ".bashrc|bash/.bashrc"
  ".bash_profile|bash/.bash_profile"
  ".gitconfig|git/.gitconfig"
  ".tmux.conf|tmux/.tmux.conf"
  ".config/tmux|tmux/.config/tmux"
  ".config/hypr|hypr/.config/hypr"
  ".config/waybar|waybar/.config/waybar"
  ".config/btop|btop/.config/btop"
  ".config/ghostty|ghostty/.config/ghostty"
  ".config/wofi|wofi/.config/wofi"
  ".config/mako|mako/.config/mako"
  ".config/yazi|yazi/.config/yazi"
  ".config/lazygit|lazygit/.config/lazygit"
  ".config/htop|htop/.config/htop"
  ".config/satty|satty/.config/satty"
  ".config/xkb|xkb/.config/xkb"
  ".config/systemd|systemd/.config/systemd"
  ".config/autostart|autostart/.config/autostart"
  ".config/picker|picker/.config/picker"
  ".config/rekindle|rekindle/.config/rekindle"
  ".config/circumflex-tv|circumflex-tv/.config/circumflex-tv"
  ".config/xremap|xremap/.config/xremap"
  ".config/QtProject.conf|xdg/.config/QtProject.conf"
  ".config/mimeapps.list|xdg/.config/mimeapps.list"
  ".config/pavucontrol.ini|xdg/.config/pavucontrol.ini"
  ".config/helium-browser-flags.conf|xdg/.config/helium-browser-flags.conf"
  ".local/share/applications|applications/.local/share/applications"
  ".local/bin/network-tray.py|local-bin/.local/bin/network-tray.py"
  ".local/bin/hypr-clipboard-picker.py|local-bin/.local/bin/hypr-clipboard-picker.py"
  ".local/bin/hypr-clipboard-history|local-bin/.local/bin/hypr-clipboard-history"
  ".local/bin/hypr-double-tap.py|local-bin/.local/bin/hypr-double-tap.py"
  ".local/bin/hypr-lid-workspace|local-bin/.local/bin/hypr-lid-workspace"
  ".local/bin/hypr-resume|local-bin/.local/bin/hypr-resume"
  ".local/bin/hypr-screenshot-preserve|local-bin/.local/bin/hypr-screenshot-preserve"
  ".local/bin/hypr-bluetooth|local-bin/.local/bin/hypr-bluetooth"
  ".local/bin/nm-connection-editor|local-bin/.local/bin/nm-connection-editor"
  ".config/blueman-patch|blueman-patch/.config/blueman-patch"
  ".config/gtk-3.0|gtk/.config/gtk-3.0"
  ".config/gtk-4.0/gtk.css|gtk/.config/gtk-4.0/gtk.css"
  ".config/gtk-4.0/settings.ini|gtk/.config/gtk-4.0/settings.ini"
  ".themes|themes/.themes"
  ".config/wireplumber|wireplumber/.config/wireplumber"
  ".config/xfce4|xfce4/.config/xfce4"
  ".config/Thunar/uca.xml|thunar/.config/Thunar/uca.xml"
  ".config/nvim|nvim/.config/nvim"
)

SECRET_PATTERNS=(
  'sk-[A-Za-z0-9]{12,}'
  'gh[pousr]_[A-Za-z0-9]{20,}'
  'github_pat_[A-Za-z0-9_]{20,}'
  'glpat-[A-Za-z0-9_-]{20,}'
  'AKIA[0-9A-Z]{16}'
  'xox[bp]-[A-Za-z0-9-]{10,}'
  'BEGIN [A-Z ]*PRIVATE KEY'
  'Authorization:[[:space:]]*Bearer[[:space:]]+[A-Za-z0-9._-]{10,}'
  '://[^/[:space:]]+:[^@[:space:]]+@'
)

PACKAGES=()
declare -A _seen_pkg=()
for _entry in "${MOVES[@]}"; do
  _repo_rel="${_entry#*|}"
  _pkg="${_repo_rel%%/*}"
  if [ -z "${_seen_pkg[$_pkg]+x}" ]; then
    PACKAGES+=("$_pkg")
    _seen_pkg[$_pkg]=1
  fi
done
unset _seen_pkg _entry _repo_rel _pkg

SELECTED=()

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

usage() {
  cat <<'EOF'
Usage: bash dotfiles.sh <command> [args]

Commands:
  import                show planned moves, change nothing
  import --apply        move files into the dotfiles Git repo, then put links in ~ that point to the repo files (which is what GNU Stow does)
  stow [pkg...]         run GNU Stow on the named packages, or all packages: put links in ~ that point to the repo files
  unstow [pkg...]       run GNU Stow -D on the named packages, or all packages: remove the links from ~
  restow [pkg...]       run GNU Stow -R on the named packages, or all packages: remove the links from ~ and put them back
  repair [pkg...]       find overwritten stowed files in ~, list them, ask for confirmation,
                        then move the current files into the repo and recreate their symlinks
  status                show the Stow state of each path in MOVES (path printed relative to ~):
                        OK       ~ path is a symlink that resolves to the dotfiles Git repo path
                        MISSING  not stowed: absent in both places, absent in ~ but present in the dotfiles
                                 Git repo, or a real path in ~ with no path in the dotfiles Git repo
                        WRONG    the ~ symlink points to another path, or a real path exists in ~
                                 and in the dotfiles Git repo
  verify                check the dotfiles Git repo, stow state, and secret exclusions
  reload                reload running apps after a stow change
  push [message]        verify, commit dotfiles Git repo changes, push to origin main
  push --dry-run        show pending changes, change nothing
  remote [--set]        show or set the origin remote of the dotfiles Git repo
  help                  show this text
EOF
}

is_selected() {
  local p
  for p in "${SELECTED[@]}"; do
    if [ "$p" = "$1" ]; then
      return 0
    fi
  done
  return 1
}

resolve_packages() {
  local requested=("$@")
  local p q found
  SELECTED=()
  if [ "${#requested[@]}" -eq 0 ]; then
    for p in "${PACKAGES[@]}"; do
      if [ -d "$REPO/$p" ]; then
        SELECTED+=("$p")
      fi
    done
    if [ "${#SELECTED[@]}" -eq 0 ]; then
      die "no package directories found in $REPO"
    fi
    return 0
  fi
  for p in "${requested[@]}"; do
    found=0
    for q in "${PACKAGES[@]}"; do
      if [ "$p" = "$q" ]; then
        found=1
      fi
    done
    if [ "$found" -ne 1 ]; then
      die "unknown package: $p"
    fi
    if [ ! -d "$REPO/$p" ]; then
      die "package directory not found: $REPO/$p"
    fi
    SELECTED+=("$p")
  done
}

cmd_import() {
  local arg apply=0 saw_apply=0 saw_dry=0 conflict=0 planned=0
  local entry home_rel repo_rel src dst

  for arg in "$@"; do
    case "$arg" in
      --apply) saw_apply=1 ;;
      --dry-run) saw_dry=1 ;;
      *) die "unknown option for import: $arg" ;;
    esac
  done
  if [ "$saw_apply" -eq 1 ] && [ "$saw_dry" -eq 1 ]; then
    die "use either --apply or --dry-run, not both"
  fi
  if [ "$saw_apply" -eq 1 ]; then
    apply=1
  fi

  for entry in "${MOVES[@]}"; do
    home_rel="${entry%%|*}"
    repo_rel="${entry#*|}"
    src="$HOME/$home_rel"
    dst="$REPO/$repo_rel"
    if [ -L "$src" ]; then
      if [ -e "$dst" ] && [ "$(readlink -f -- "$src")" = "$(readlink -f -- "$dst")" ]; then
        printf 'stowed   %s\n' "$home_rel"
      else
        printf 'CONFLICT %s is a symlink to %s\n' "$home_rel" "$(readlink -- "$src")"
        conflict=1
      fi
    elif [ -e "$src" ]; then
      if [ -e "$dst" ]; then
        printf 'CONFLICT both paths exist: %s and %s\n' "$src" "$dst"
        conflict=1
      else
        printf 'move     %s -> %s\n' "$home_rel" "$repo_rel"
        planned=$((planned + 1))
      fi
    elif [ -e "$dst" ]; then
      printf 'in repo  %s (not stowed)\n' "$repo_rel"
    else
      printf 'missing  %s (skip)\n' "$home_rel"
    fi
  done

  if [ "$conflict" -ne 0 ]; then
    die "import stopped: conflicts above. Nothing moved."
  fi

  if [ "$apply" -eq 0 ]; then
    printf 'dry run: %s moves planned. Run with --apply to move files.\n' "$planned"
    return 0
  fi

  for entry in "${MOVES[@]}"; do
    home_rel="${entry%%|*}"
    repo_rel="${entry#*|}"
    src="$HOME/$home_rel"
    dst="$REPO/$repo_rel"
    if [ ! -L "$src" ] && [ -e "$src" ] && [ ! -e "$dst" ]; then
      mkdir -p -- "$(dirname -- "$dst")"
      mv -- "$src" "$dst"
      printf 'moved    %s -> %s\n' "$home_rel" "$repo_rel"
    fi
  done

  printf 'import complete. Stowing packages.\n'
  cmd_stow
}

cmd_stow() {
  local entry home_rel repo_rel pkg src dst conflict=0

  command -v stow >/dev/null 2>&1 || die "stow is not installed"
  resolve_packages "$@"

  for entry in "${MOVES[@]}"; do
    home_rel="${entry%%|*}"
    repo_rel="${entry#*|}"
    pkg="${repo_rel%%/*}"
    if ! is_selected "$pkg"; then
      continue
    fi
    src="$HOME/$home_rel"
    dst="$REPO/$repo_rel"
    if [ -L "$src" ]; then
      if [ ! -e "$dst" ] || [ "$(readlink -f -- "$src")" != "$(readlink -f -- "$dst")" ]; then
        printf 'CONFLICT %s is a symlink that does not point to %s\n' "$src" "$dst"
        conflict=1
      fi
    elif [ -e "$src" ]; then
      printf 'CONFLICT %s exists and is not a symlink\n' "$src"
      conflict=1
    fi
  done

  if [ "$conflict" -ne 0 ]; then
    die "stow stopped: move the conflicts above into the repo first. Nothing stowed."
  fi

  stow -d "$REPO" -t "$HOME" "${SELECTED[@]}"
  printf 'stowed packages: %s\n' "${SELECTED[*]}"
}

cmd_unstow() {
  command -v stow >/dev/null 2>&1 || die "stow is not installed"
  resolve_packages "$@"
  stow -D -d "$REPO" -t "$HOME" "${SELECTED[@]}"
  printf 'unstowed packages: %s\n' "${SELECTED[*]}"
}

cmd_restow() {
  command -v stow >/dev/null 2>&1 || die "stow is not installed"
  resolve_packages "$@"
  stow -R -d "$REPO" -t "$HOME" "${SELECTED[@]}"
  printf 'restowed packages: %s\n' "${SELECTED[*]}"
}

cmd_repair() {
  local entry home_rel repo_rel pkg src dst answer i link_dir rel
  local -a cand_home=() cand_repo=()

  resolve_packages "$@"

  for entry in "${MOVES[@]}"; do
    home_rel="${entry%%|*}"
    repo_rel="${entry#*|}"
    pkg="${repo_rel%%/*}"
    if ! is_selected "$pkg"; then
      continue
    fi

    src="$HOME/$home_rel"
    dst="$REPO/$repo_rel"
    if [ ! -L "$src" ] && [ -f "$src" ] && [ ! -L "$dst" ] && [ -f "$dst" ]; then
      cand_home+=("$home_rel")
      cand_repo+=("$repo_rel")
    fi
  done

  if [ "${#cand_home[@]}" -eq 0 ]; then
    printf 'repair: no overwritten stowed files found\n'
    return 0
  fi

  printf 'Overwritten stowed files:\n'
  for i in "${!cand_home[@]}"; do
    printf '  %s\n' "${cand_home[$i]}"
  done
  printf 'Replace repo copies with the current files and restow them? [y/N] '
  if ! IFS= read -r answer; then
    answer=""
  fi

  case "$answer" in
    y|Y|yes|YES|Yes) ;;
    *)
      printf 'repair cancelled: nothing changed\n'
      return 0
      ;;
  esac

  for i in "${!cand_home[@]}"; do
    home_rel="${cand_home[$i]}"
    repo_rel="${cand_repo[$i]}"
    src="$HOME/$home_rel"
    dst="$REPO/$repo_rel"

    mv -f -- "$src" "$dst"
    link_dir="$(dirname -- "$src")"
    rel="$(realpath --relative-to="$link_dir" -- "$dst")"
    ln -s -- "$rel" "$src"
    printf 'repaired %s\n' "$home_rel"
  done
}

cmd_status() {
  local entry home_rel repo_rel src dst state ok=0 missing=0 wrong=0
  for entry in "${MOVES[@]}"; do
    home_rel="${entry%%|*}"
    repo_rel="${entry#*|}"
    src="$HOME/$home_rel"
    dst="$REPO/$repo_rel"
    if [ -L "$src" ] && [ -e "$dst" ] && [ "$(readlink -f -- "$src")" = "$(readlink -f -- "$dst")" ]; then
      state="OK"
      ok=$((ok + 1))
    elif [ -L "$src" ]; then
      state="WRONG"
      wrong=$((wrong + 1))
    elif [ -e "$src" ] && [ -e "$dst" ]; then
      state="WRONG"
      wrong=$((wrong + 1))
    else
      state="MISSING"
      missing=$((missing + 1))
    fi
    printf '%-8s %s\n' "$state" "$home_rel"
  done
  printf 'status: %s OK, %s MISSING, %s WRONG\n' "$ok" "$missing" "$wrong"
  if [ "$wrong" -ne 0 ]; then
    return 1
  fi
}

cmd_verify() {
  local problems=0 scanned=0 entry home_rel repo_rel src dst f path size
  local grep_args=()
  local p

  command -v stow >/dev/null 2>&1 || die "stow is not installed"
  git -C "$REPO" rev-parse --is-inside-work-tree >/dev/null 2>&1 || die "$REPO is not a git repo"

  for entry in "${MOVES[@]}"; do
    home_rel="${entry%%|*}"
    repo_rel="${entry#*|}"
    src="$HOME/$home_rel"
    dst="$REPO/$repo_rel"
    if [ -L "$src" ]; then
      if [ ! -e "$dst" ] || [ "$(readlink -f -- "$src")" != "$(readlink -f -- "$dst")" ]; then
        printf 'WRONG LINK: %s does not point to %s\n' "$src" "$dst"
        problems=$((problems + 1))
      fi
    elif [ -e "$src" ] && [ -e "$dst" ]; then
      printf 'CONFLICT: both %s and %s exist\n' "$src" "$dst"
      problems=$((problems + 1))
    fi
  done

  for p in "${SECRET_PATTERNS[@]}"; do
    grep_args+=(-e "$p")
  done

  while IFS= read -r -d '' f; do
    path="$REPO/$f"
    if [ -L "$path" ] || [ ! -f "$path" ]; then
      continue
    fi
    scanned=$((scanned + 1))

    case "$f" in
      rclone.conf|*/rclone.conf|keepassxc.ini|*/keepassxc.ini|auth.json|*/auth.json|auth.db|*/auth.db|cookie|*/cookie|wayvnc/*|*/wayvnc/*|rustdesk/*|*/rustdesk/*|.devvit/*|*/.devvit/*|.subversion/*|*/.subversion/*|github-copilot/*|*/github-copilot/*)
        printf 'SECRET PATH: %s\n' "$f"
        problems=$((problems + 1))
        continue
        ;;
    esac

    size="$(stat -c%s -- "$path")"
    if [ "$size" -gt "$MAX_FILE_BYTES" ]; then
      printf 'LARGE FILE: %s (%s bytes)\n' "$f" "$size"
      problems=$((problems + 1))
    fi

    if grep -I -q -E "${grep_args[@]}" -- "$path"; then
      printf 'SECRET-LIKE CONTENT: %s\n' "$f"
      problems=$((problems + 1))
    fi
  done < <(git -C "$REPO" ls-files -z --cached --others --exclude-standard)

  if [ "$problems" -ne 0 ]; then
    printf 'verify: FAILED (%s problems, %s files scanned)\n' "$problems" "$scanned"
    return 1
  fi
  printf 'verify: OK (%s files scanned)\n' "$scanned"
}

cmd_reload() {
  if command -v systemctl >/dev/null 2>&1; then
    if systemctl --user daemon-reload; then
      printf 'reloaded systemd user units\n'
    else
      printf 'skipped systemd reload\n'
    fi
  fi

  if command -v hyprctl >/dev/null 2>&1 && [ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]; then
    if hyprctl reload >/dev/null; then
      printf 'reloaded Hyprland\n'
    else
      printf 'skipped Hyprland reload\n'
    fi
  fi

  if command -v pgrep >/dev/null 2>&1 && pgrep -x waybar >/dev/null 2>&1; then
    if pkill -SIGUSR2 -x waybar; then
      printf 'reloaded Waybar\n'
    else
      printf 'skipped Waybar reload\n'
    fi
  fi

  if command -v tmux >/dev/null 2>&1 && tmux list-sessions >/dev/null 2>&1; then
    if tmux source-file "$HOME/.tmux.conf"; then
      printf 'reloaded tmux config\n'
    else
      printf 'skipped tmux reload\n'
    fi
  fi
}

cmd_push() {
  local arg dry=0 allow_public=0 message="" current_url branch vis slug

  while [ "$#" -gt 0 ]; do
    arg="$1"
    shift
    case "$arg" in
      --dry-run) dry=1 ;;
      --allow-public) allow_public=1 ;;
      -*) die "unknown option for push: $arg" ;;
      *)
        if [ -n "$message" ]; then
          die "only one commit message is allowed"
        fi
        message="$arg"
        ;;
    esac
  done

  cmd_verify || die "push stopped: verify failed"

  current_url="$(git -C "$REPO" remote get-url "$REMOTE_NAME" 2>/dev/null || true)"
  if [ -n "$current_url" ] && [ "$current_url" != "$REMOTE_URL" ]; then
    die "remote $REMOTE_NAME is $current_url, expected $REMOTE_URL. Run: bash dotfiles.sh remote --set"
  fi

  slug=""
  case "$REMOTE_URL" in
    https://github.com/*)
      slug="${REMOTE_URL#https://github.com/}"
      slug="${slug%.git}"
      ;;
    git@github.com:*)
      slug="${REMOTE_URL#git@github.com:}"
      slug="${slug%.git}"
      ;;
  esac
  if [ -n "$slug" ] && [ "$allow_public" -eq 0 ] && command -v gh >/dev/null 2>&1; then
    vis="$(gh repo view "$slug" --json visibility -q .visibility 2>/dev/null || true)"
    if [ "$vis" = "PUBLIC" ]; then
      die "remote $slug is public. Re-run with --allow-public to publish."
    fi
  fi

  branch="$(git -C "$REPO" symbolic-ref --short HEAD 2>/dev/null || true)"
  if [ "$branch" != "$BRANCH" ]; then
    die "current branch is '$branch', expected '$BRANCH'"
  fi

  if [ "$dry" -eq 1 ]; then
    printf 'dry run: pending repo changes:\n'
    git -C "$REPO" status --short
    printf 'dry run: would add, commit with message "%s", add remote if missing, and push to %s\n' "${message:-Update dotfiles <date>}" "$REMOTE_URL"
    return 0
  fi

  if [ -z "$current_url" ]; then
    git -C "$REPO" remote add "$REMOTE_NAME" "$REMOTE_URL"
    printf 'added remote %s %s\n' "$REMOTE_NAME" "$REMOTE_URL"
  fi

  git -C "$REPO" add -A
  if git -C "$REPO" diff --cached --quiet; then
    printf 'no file changes to commit\n'
  else
    if [ -z "$message" ]; then
      message="Update dotfiles $(date '+%Y-%m-%d %H:%M')"
    fi
    git -C "$REPO" commit -m "$message"
  fi

  printf 'pushing %s to %s\n' "$BRANCH" "$REMOTE_URL"
  git -C "$REPO" push -u "$REMOTE_NAME" "$BRANCH"
}

cmd_remote() {
  local arg="${1:-}"
  if [ "$#" -gt 1 ]; then
    die "usage: dotfiles.sh remote [--set]"
  fi
  case "$arg" in
    "")
      git -C "$REPO" remote -v
      printf 'configured URL: %s\n' "$REMOTE_URL"
      ;;
    --set)
      if git -C "$REPO" remote get-url "$REMOTE_NAME" >/dev/null 2>&1; then
        git -C "$REPO" remote set-url "$REMOTE_NAME" "$REMOTE_URL"
      else
        git -C "$REPO" remote add "$REMOTE_NAME" "$REMOTE_URL"
      fi
      printf 'remote %s set to %s\n' "$REMOTE_NAME" "$REMOTE_URL"
      ;;
    *)
      die "usage: dotfiles.sh remote [--set]"
      ;;
  esac
}

case "${1:-help}" in
  import) shift; cmd_import "$@" ;;
  stow) shift; cmd_stow "$@" ;;
  unstow) shift; cmd_unstow "$@" ;;
  restow) shift; cmd_restow "$@" ;;
  repair) shift; cmd_repair "$@" ;;
  status) shift; cmd_status "$@" ;;
  verify) shift; cmd_verify "$@" ;;
  reload) shift; cmd_reload "$@" ;;
  push) shift; cmd_push "$@" ;;
  remote) shift; cmd_remote "$@" ;;
  help|-h|--help) usage ;;
  *) die "unknown command: $1. Run: bash dotfiles.sh help" ;;
esac
