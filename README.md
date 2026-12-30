# dotfiles

Git repository for GNU Stow packages for `/home/mobe`.

Each top-level directory is a Stow package. The package tree mirrors `$HOME`.
Example: `hypr/.config/hypr/hyprland.conf` becomes `~/.config/hypr` via a symlink.

## Use

Use the helper script. The target is `$HOME`.

```sh
bash ~/dotfiles/dotfiles.sh stow zsh tmux hypr waybar
bash ~/dotfiles/dotfiles.sh restow hypr
bash ~/dotfiles/dotfiles.sh unstow tmux
bash ~/dotfiles/dotfiles.sh status
```

## Add a new package

```sh
mkdir -p ~/dotfiles/appname/.config
mv ~/.config/appname ~/dotfiles/appname/.config/
cd ~/dotfiles
git add appname
stow appname
```

## Excluded

These stay out of git: browser profiles (`net.imput.helium`, `helium-automation`,
`mozilla`, `chromium`, `Ladybird`), `dconf`, GTK generated files, `keepassxc`,
`github-copilot`, `rclone` (contains credentials), `wayvnc` (contains password),
`~/.ssh`, `~/.gnupg`, `Tokens`, `Private`.

`~/.config/nvim` is its own git repo with remote `kiviuk/nvim.new`. Keep it
separate, or convert it later.
