HOME="/home/mobe"
HOME_PIAGENT="/home/piagent"

pi-bind $HOME/.local .local
pi-bind $HOME/documents/Documents Documents
pi-bind $HOME/dotfiles dotfiles
pi-bind $HOME/Projects/helium-extensions Projects/helium-extensions

# Mount the piagent config directory to the shared piagent home directory.
sudo env USER=mobe $HOME/bin/pi-bind $HOME_PIAGENT/.pi/agent piagent-config

# Run hardening after all bind mounts are active.
# /home/piagent/.pi gets the immutable flag. piagent owns this directory with mode 755,
# but the flag blocks new entries, removal, and rename operations.
sudo bash /home/mobe/bin/piagent-hardening.sh

ls -al /srv/piagent
