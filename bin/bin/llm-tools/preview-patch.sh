#!/usr/bin/env bash
set -euo pipefail

usage() {
    printf 'usage: %s [--apply] <patch-file>\n' "$0"
    printf 'Open the patch in the interactive DiffBandit TUI from the current Git repository.\n'
    printf 'Use --apply to apply the patch to the working tree instead.\n'
}

do_apply=0
patch_arg=""
for arg in "$@"; do
    case "$arg" in
        --apply)
            do_apply=1
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        --*)
            printf 'unknown option: %s\n' "$arg" >&2
            usage >&2
            exit 2
            ;;
        *)
            if [[ -n "$patch_arg" ]]; then
                printf 'only one patch file is allowed\n' >&2
                usage >&2
                exit 2
            fi
            patch_arg=$arg
            ;;
    esac
done

if [[ -z "$patch_arg" ]]; then
    usage >&2
    exit 2
fi

if [[ ! -f "$patch_arg" ]]; then
    printf 'patch file not found: %s\n' "$patch_arg" >&2
    exit 1
fi

patch_path=$(realpath -- "$patch_arg")

if ! repo=$(git rev-parse --show-toplevel 2>/dev/null); then
    if [[ -n "${HOME:-}" ]] && git -C "$HOME/dotfiles" rev-parse --show-toplevel >/dev/null 2>&1; then
        repo=$(git -C "$HOME/dotfiles" rev-parse --show-toplevel)
    else
        printf 'not inside a Git repository: %s\n' "$PWD" >&2
        exit 1
    fi
fi

if (( do_apply )); then
    if ! git -C "$repo" apply --check "$patch_path"; then
        printf 'patch does not apply to working tree: %s\n' "$patch_path" >&2
        exit 1
    fi
    git -C "$repo" apply "$patch_path"
    printf 'Applied patch: %s\n' "$patch_path"
    exit 0
fi

if ! command -v diffbandit >/dev/null 2>&1; then
    printf 'diffbandit is not installed\n' >&2
    exit 1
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
