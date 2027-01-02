HOME="/home/mobe"
HOME_PIAGENT="/home/piagent"
GROUP="pi"

# Folders that stay writable for piagent after hardening.
# Add absolute paths for folders or subfolders.
WRITABLE_DIRS=(
  $HOME/Projects/circumflex
  $HOME/Projects/circumflex-tv
  $HOME/Projects/circumflex-podcasts
)

pi-bind $HOME/.local .local
pi-bind $HOME/documents/Documents Documents
pi-bind $HOME/dotfiles dotfiles
pi-bind $HOME/Projects/pi Projects/pi
pi-bind $HOME/Projects/neovim Projects/neovim    
pi-bind $HOME/Projects/circumflex Projects/circumflex  
pi-bind $HOME/Projects/circumflex-podcasts Projects/circumflex-podcasts  
pi-bind $HOME/Projects/circumflex-tv Projects/circumflex-tv
pi-bind $HOME/Projects/lazygit Projects/lazygit
pi-bind $HOME/Projects/helium-extensions Projects/helium-extensions

# Mount the piagent config directory to the shared piagent home directory.
sudo env USER=mobe $HOME/bin/pi-bind $HOME_PIAGENT/.pi/agent piagent-config

# Run hardening after all bind mounts are active.
# /home/piagent/.pi gets the immutable flag. piagent owns this directory with mode 755,
# but the flag blocks new entries, removal, and rename operations.
sudo bash /home/mobe/bin/piagent-hardening.sh

# Restore write access for allowlisted folders after hardening.
for dir in "${WRITABLE_DIRS[@]}"; do
  [[ "$dir" == /* ]] || {
    echo "Error: not an absolute path: $dir" >&2
    exit 1
  }
  [[ -d "$dir" ]] || {
    echo "Error: missing directory: $dir" >&2
    exit 1
  }
  resolved_dir="$(realpath -e -- "$dir")"
  sudo setfacl -R -m "g:${GROUP}:rwX" -- "$resolved_dir"
  sudo find "$resolved_dir" -type d \
    -exec setfacl -m "d:g:${GROUP}:rwX" {} +
  echo "Writable for ${GROUP}: $resolved_dir"
done

ls -al /srv/piagent
