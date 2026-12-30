The Debian packages are in the cache directory for the repackage script:

 - /home/mobe/.cache/nordvpn-deb-repack/6.2.1/nordvpn-deb/nordvpn_6.2.1_amd64.deb
 - /home/mobe/.cache/nordvpn-deb-repack/6.2.1/nordvpn-gui-deb/nordvpn-gui_6.2.1_amd64.deb

 Next to each .deb file is the Arch package that makepkg built:

 - nordvpn-deb-6.2.1-1-x86_64.pkg.tar.zst
 - nordvpn-gui-deb-6.2.1-1-x86_64.pkg.tar.zst

 The script is /home/mobe/Projects/empty/install-nordvpn-deb.sh. You ran it with:

 ```bash
   bash /home/mobe/Projects/empty/install-nordvpn-deb.sh
 ```

 The script downloads the .deb files, verifies their SHA-256 hashes, repackages them with
 makepkg, and installs them with pacman -U.

 Bottom line: the .deb files are under ~/.cache/nordvpn-deb-repack/6.2.1/, and the install
 script is ~/Projects/empty/install-nordvpn-deb.sh.
