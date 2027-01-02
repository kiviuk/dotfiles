#!/usr/bin/env bash
set -euo pipefail

if [[ $# -eq 1 && ( "$1" == "-h" || "$1" == "--help" ) ]]; then
    printf 'usage: %s <patch-file>\n' "$0"
    printf 'Open the patch in the interactive DiffBandit TUI from the current Git repository.\n'
    exit 0
fi

if [[ $# -ne 1 ]]; then
    printf 'usage: %s <patch-file>\n' "$0" >&2
    exit 2
fi

if [[ ! -f "$1" ]]; then
    printf 'patch file not found: %s\n' "$1" >&2
    exit 1
fi

patch_path=$(realpath -- "$1")

if ! command -v diffbandit >/dev/null 2>&1; then
    printf 'diffbandit is not installed\n' >&2
    exit 1
fi

if ! repo=$(git rev-parse --show-toplevel 2>/dev/null); then
    if [[ -n "${HOME:-}" ]] && git -C "$HOME/dotfiles" rev-parse --show-toplevel >/dev/null 2>&1; then
        repo=$(git -C "$HOME/dotfiles" rev-parse --show-toplevel)
    else
        printf 'not inside a Git repository: %s\n' "$PWD" >&2
        exit 1
    fi
fi

preview_index="${XDG_RUNTIME_DIR:-/tmp}/diffbandit-preview.index"

if git -C "$repo" rev-parse --verify --quiet HEAD >/dev/null 2>&1; then
    GIT_INDEX_FILE="$preview_index" git -C "$repo" read-tree HEAD
else
    GIT_INDEX_FILE="$preview_index" git -C "$repo" read-tree --empty
fi

if ! GIT_INDEX_FILE="$preview_index" git -C "$repo" apply --cached --check "$patch_path"; then
    printf 'patch does not apply to HEAD: %s\n' "$patch_path" >&2
    exit 1
fi

GIT_INDEX_FILE="$preview_index" git -C "$repo" apply --cached "$patch_path"

cd "$repo"
GIT_INDEX_FILE="$preview_index" diffbandit --staged
