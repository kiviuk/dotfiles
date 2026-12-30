if [[ -n "$GHOSTTY_QUICK_TERMINAL" ]]; then
  unset GHOSTTY_QUICK_TERMINAL TMUX TMUX_PANE
  exec tmux new-session -A -s quick-terminal
fi

# Native Zsh completion system, including WD and Homebrew completions.
fpath=("$HOME/.config/zsh/wd" /usr/share/zsh/site-functions $fpath)
autoload -Uz compinit
compinit -C

# Restore the old Tab-driven completion menu behavior.
zmodload -i zsh/complist
unsetopt menu_complete
setopt auto_menu complete_in_word always_to_end
zstyle ':completion:*:*:*:*:*' menu select
# Match completion text without regard to letter case.
zstyle ':completion:*' matcher-list 'm:{a-zA-Z}={A-Za-z}'
bindkey -M menuselect '^o' accept-and-infer-next-history

# Keep hyphenated names as one Zsh word; slash separates path components.
WORDCHARS='*?_-.[]~=&;!#$%^(){}<>'

# Preserve the existing shared Zsh history.
HISTFILE="$HOME/.zhistory"
SAVEHIST=999999
HISTSIZE=999999
setopt APPEND_HISTORY SHARE_HISTORY HIST_IGNORE_DUPS HIST_IGNORE_SPACE
setopt HIST_EXPIRE_DUPS_FIRST HIST_FIND_NO_DUPS HIST_VERIFY
setopt AUTO_CD
setopt AUTO_PUSHD PUSHD_IGNORE_DUPS PUSHD_MINUS
setopt NUMERIC_GLOB_SORT
unsetopt nomatch

# Load existing aliases, then eza listing aliases so its `l` alias takes precedence.
[[ -r "$HOME/.zalias" ]] && source "$HOME/.zalias"
[[ -r "$HOME/.eza" ]] && source "$HOME/.eza"

# Load WD directory bookmarks and use the config stored beside the plugin.
export WD_CONFIG="$HOME/.config/zsh/wd/.warprc"
[[ -r "$HOME/.config/zsh/wd/wd.plugin.zsh" ]] && source "$HOME/.config/zsh/wd/wd.plugin.zsh"

# Initialize SDKMAN on first use of java, sbt, scala, or sdk.
export SDKMAN_DIR="$HOME/.sdkman"
if [[ -r "$SDKMAN_DIR/bin/sdkman-init.sh" ]]; then
  __sdkman_lazy_init() {
    unset -f java sbt scala sdk
    source "$HOME/.sdkman/bin/sdkman-init.sh"
  }
  for _sdk_cmd in java sbt scala sdk; do
    eval "$_sdk_cmd() { __sdkman_lazy_init; $_sdk_cmd \"\$@\"; }"
  done
  unset _sdk_cmd
fi

# Mise activation is disabled temporarily; re-enable when desired.
command -v mise >/dev/null 2>&1 && eval "$(mise activate zsh)"

# Add the custom Go binary directory to PATH.
export PATH="$HOME/.local/bin:$PATH"

# Add all subfolders of ~/bin to PATH.
path=($HOME/bin/**/*(N/) $path)

# Load the standalone native-Zsh prompt.
[[ -r "$HOME/.config/zsh/prompt.zsh" ]] && source "$HOME/.config/zsh/prompt.zsh"

# Enable vi-style command-line editing before loading key integrations.
bindkey -v
# Treat Esc as its own key instead of merging it with the next key as Meta.
KEYTIMEOUT=1

# Load the fzf shell integration.
command -v fzf >/dev/null 2>&1 && source <(fzf --zsh)
command -v zoxide >/dev/null 2>&1 && eval "$(zoxide init zsh)"

# Make arrow keys move through history the same way as j and k in vi mode.
zmodload -i zsh/terminfo
for _keymap in viins vicmd; do
  bindkey -M "$_keymap" "$terminfo[kcuu1]" up-line-or-history
  bindkey -M "$_keymap" "$terminfo[kcud1]" down-line-or-history
  bindkey -M "$_keymap" $'\e[A' up-line-or-history
  bindkey -M "$_keymap" $'\e[B' down-line-or-history
  # Bind Home, End, PageUp, and PageDown for the RT80 right column.
  bindkey -M "$_keymap" "$terminfo[khome]" beginning-of-line
  bindkey -M "$_keymap" "$terminfo[kend]" end-of-line
  bindkey -M "$_keymap" "$terminfo[kpp]" up-line-or-history
  bindkey -M "$_keymap" "$terminfo[knp]" down-line-or-history
  bindkey -M "$_keymap" $'\e[1~' beginning-of-line
  bindkey -M "$_keymap" $'\e[4~' end-of-line
  bindkey -M "$_keymap" $'\e[5~' up-line-or-history
  bindkey -M "$_keymap" $'\e[6~' down-line-or-history
  # Bind Ctrl and Win modified left/right arrows to word movement.
  bindkey -M "$_keymap" $'\e[1;5D' backward-word
  bindkey -M "$_keymap" $'\e[1;5C' forward-word
  bindkey -M "$_keymap" $'\e[1;3D' backward-word
  bindkey -M "$_keymap" $'\e[1;3C' forward-word
done
unset _keymap

# Bind Delete explicitly so it does not fall through as ESC in vi command mode.
bindkey -M viins "$terminfo[kdch1]" delete-char
bindkey -M viins $'\e[3~' delete-char
bindkey -M vicmd "$terminfo[kdch1]" vi-delete-char
bindkey -M vicmd $'\e[3~' vi-delete-char

# Bind Ctrl-A and Ctrl-E to line start and end in vi insert and command modes.
bindkey -M viins '^A' beginning-of-line
bindkey -M viins '^E' end-of-line
bindkey -M vicmd '^A' beginning-of-line
bindkey -M vicmd '^E' end-of-line

# Edit the current command line in nvim inside a tmux popup.
_mobe_edit_command_line_popup() {
  local edit_file
  edit_file=$(mktemp "${TMPDIR:-/tmp}/zsh-command.XXXXXX") || return 1
  print -rn -- "$BUFFER" >| "$edit_file"

  if [[ -n "$TMUX" ]]; then
    zle -I
    tmux display-popup -E -B -w 75% -h 50% -t "$TMUX_PANE" -d "$PWD" \
      "nvim ${(q)edit_file}"
  else
    nvim "$edit_file"
  fi

  BUFFER=$(<"$edit_file")
  CURSOR=$#BUFFER
  command rm -f -- "$edit_file"
  zle reset-prompt
}
zle -N _mobe_edit_command_line_popup
bindkey -M viins '\C-x\C-e' _mobe_edit_command_line_popup
bindkey -M vicmd '\C-x\C-e' _mobe_edit_command_line_popup

# Let Backspace join lines in multiline command buffers in vi insert mode.
bindkey -M viins "$terminfo[kbs]" backward-delete-char
bindkey -M viins $'\x7f' backward-delete-char
bindkey -M viins $'\x08' backward-delete-char

# Make Option+Backspace delete the previous word in vi insert and command modes.
bindkey -M viins $'\e\x7f' vi-backward-kill-word
bindkey -M vicmd $'\e\x7f' vi-backward-kill-word

# Use a bar cursor in vi insert mode and a block cursor in vi command mode.
_mobe_vi_cursor_shape() {
  case $KEYMAP in
    vicmd) print -rn -- $'\e[2 q' ;;
    *)     print -rn -- $'\e[6 q' ;;
  esac
}

_mobe_vi_cursor_reset() {
  print -rn -- $'\e[0 q'
}

autoload -Uz add-zle-hook-widget
add-zle-hook-widget zle-line-init _mobe_vi_cursor_shape
add-zle-hook-widget zle-keymap-select _mobe_vi_cursor_shape
add-zle-hook-widget zle-line-finish _mobe_vi_cursor_reset

