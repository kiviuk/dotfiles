# dotfiles

GNU Stow repo for `/home/mobe`.

Each top-level directory is a stow package. The package tree mirrors `$HOME`.
Example: `hypr/.config/hypr/hyprland.conf` becomes `~/.config/hypr` via a symlink.

## Use

Run from this directory. The target is `$HOME`.

```sh
cd ~/dotfiles
stow zsh tmux hypr waybar   # link packages
stow -R hypr                # relink after adding or removing files
stow -D tmux                # remove links for one package
stow -n -v .                # dry run, show planned links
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
