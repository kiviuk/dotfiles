There is no passwordless rule for that command.

 I changed /srv/piagent/dotfiles/zsh/.zalias to use a narrower command:

 ```zsh
   piagent() {
     local dir="$PWD"
     [[ "$dir" == /home/mobe* ]] && dir="/home/piagent"
     sudo -u piagent -H -D "$dir" /opt/pi-bolt/pi "$@"
   }
 ```

 This avoids starting bash as piagent and keeps the working directory. Zsh syntax check
 passed.

 To remove the password prompt, add this rule as root:

 ```bash
   sudo visudo -f /etc/sudoers.d/mobe-piagent
 ```

 Use this content:

 ```text
   mobe ALL=(piagent) NOPASSWD: /opt/pi-bolt/pi
 ```

 Then test:

 ```bash
   sudo visudo -c
   sudo -n -u piagent -H -D /home/piagent /opt/pi-bolt/pi --version
 ```

 The rule lets mobe run only the Pi binary as piagent without a password. It does not grant a
 general shell.
