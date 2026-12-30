#!/usr/bin/env bash
#
# Repackage the official NordVPN Debian packages as local Arch packages and
# install them with pacman. This script does not use the AUR.
#
# The version and SHA-256 checksums are pinned below. Update all three values
# when NordVPN publishes a new version.
#
set -euo pipefail

VERSION="6.2.1"
CLI_SHA256="9d9068f3c83d839597b724b6b93359f0ae06e75df600f1cd601c2fe028cb173e"
GUI_SHA256="c8d650614f7e2813ec08f15e1c8f241094f9e38b19e1fb3e488a61a56beac7c6"
PKGREL="1"
DEB_ARCH="amd64"
ARCH="x86_64"

CLI_URL="https://repo.nordvpn.com/deb/nordvpn/debian/pool/main/n/nordvpn/nordvpn_${VERSION}_${DEB_ARCH}.deb"
GUI_URL="https://repo.nordvpn.com/deb/nordvpn/debian/pool/main/n/nordvpn-gui/nordvpn-gui_${VERSION}_${DEB_ARCH}.deb"

WORKDIR="${XDG_CACHE_HOME:-$HOME/.cache}/nordvpn-deb-repack"

BUILD_ONLY=false
WITH_GUI=true

usage() {
    cat <<'EOF'
Usage: bash install-nordvpn-deb.sh [options]

Repackage the official NordVPN Debian packages as local Arch packages and
install them with pacman. The script does not use the AUR.

Options:
  --build-only   Build the Arch packages but do not install anything.
  --no-gui       Build and install the CLI package only.
  -h, --help     Show this help text.

The version and SHA-256 checksums are pinned at the top of this script.
EOF
}

while (($# > 0)); do
    case "$1" in
        --build-only)
            BUILD_ONLY=true
            ;;
        --no-gui)
            WITH_GUI=false
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Error: Unknown option: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
    shift
done

fail() {
    echo "Error: $*" >&2
    exit 1
}

if [[ ${EUID} -eq 0 ]]; then
    fail "Do not run this script as root. Run it as your normal user."
fi

if [[ $(uname -m) != "$ARCH" ]]; then
    fail "This script supports ${ARCH} only. The official Debian packages use ${DEB_ARCH}."
fi

if ! command -v pacman >/dev/null 2>&1 || ! command -v makepkg >/dev/null 2>&1; then
    fail "This script requires Arch Linux with pacman and makepkg."
fi

for tool in curl bsdtar sha256sum fakeroot; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "Error: Missing tool: $tool" >&2
        echo "Install the official build tools first:" >&2
        echo "  sudo pacman -S --needed base-devel curl libarchive" >&2
        exit 1
    fi
done

SUDO_READY=""
need_sudo() {
    if [[ -z "$SUDO_READY" ]]; then
        command -v sudo >/dev/null 2>&1 || fail "sudo is required for installation."
        sudo -v
        SUDO_READY=1
    fi
}

download_and_verify() {
    local url="$1"
    local file="$2"
    local expected="$3"
    local actual

    if [[ -f "$file" ]]; then
        actual=$(sha256sum "$file" | awk '{print $1}')
        if [[ "$actual" == "$expected" ]]; then
            echo "Using cached file: $file"
            return 0
        fi
        echo "Cached file has a different checksum. Downloading again."
    fi

    echo "Downloading: $url"
    if ! curl -fL --retry 3 --connect-timeout 20 -o "$file" "$url"; then
        fail "Download failed: $url"
    fi

    actual=$(sha256sum "$file" | awk '{print $1}')
    if [[ "$actual" != "$expected" ]]; then
        echo "Error: SHA-256 mismatch for $file" >&2
        echo "Expected: $expected" >&2
        echo "Actual:   $actual" >&2
        exit 1
    fi
    echo "Verified SHA-256: $file"
}

required_packages=(
    base-devel
    curl
    libarchive
    shadow
    systemd
    desktop-file-utils
    glibc
    zlib
    libidn2
    libnl
    sqlite
    libxslt
    iproute2
    procps-ng
    ca-certificates-utils
)
if $WITH_GUI; then
    required_packages+=(gtk3 hicolor-icon-theme)
fi

missing_packages=()
for pkg in "${required_packages[@]}"; do
    if ! pacman -Q "$pkg" >/dev/null 2>&1; then
        missing_packages+=("$pkg")
    fi
done

if ((${#missing_packages[@]} > 0)); then
    if $BUILD_ONLY; then
        echo "Warning: missing packages (not installed in --build-only mode): ${missing_packages[*]}" >&2
    else
        echo "Installing missing official packages: ${missing_packages[*]}"
        need_sudo
        sudo pacman -S --needed "${missing_packages[@]}"
    fi
fi

if ! $BUILD_ONLY; then
    conflicts=(nordvpn nordvpn-bin nordvpn-git nordvpn-live-bin openvpn-nordvpn nordvpn-gui nordvpn-gui-bin)
    installed_conflicts=()
    for pkg in "${conflicts[@]}"; do
        if pacman -Q "$pkg" >/dev/null 2>&1; then
            installed_conflicts+=("$pkg")
        fi
    done
    if ((${#installed_conflicts[@]} > 0)); then
        echo "Error: Conflicting packages are installed: ${installed_conflicts[*]}" >&2
        echo "Remove them first, then run this script again." >&2
        exit 1
    fi
fi

BASE_DIR="$WORKDIR/$VERSION"
CLI_DIR="$BASE_DIR/nordvpn-deb"
GUI_DIR="$BASE_DIR/nordvpn-gui-deb"
mkdir -p "$CLI_DIR" "$GUI_DIR"

download_and_verify "$CLI_URL" "$CLI_DIR/nordvpn_${VERSION}_${DEB_ARCH}.deb" "$CLI_SHA256"
if $WITH_GUI; then
    download_and_verify "$GUI_URL" "$GUI_DIR/nordvpn-gui_${VERSION}_${DEB_ARCH}.deb" "$GUI_SHA256"
fi

sed \
    -e "s/@PKGVER@/${VERSION}/g" \
    -e "s/@PKGREL@/${PKGREL}/g" \
    -e "s/@SHA256@/${CLI_SHA256}/g" \
    > "$CLI_DIR/PKGBUILD" <<'EOF'
pkgname=nordvpn-deb
pkgver=@PKGVER@
pkgrel=@PKGREL@
pkgdesc="NordVPN Linux client repackaged from the official Debian package"
arch=('x86_64')
url="https://nordvpn.com/download/linux/"
license=('custom:proprietary')
depends=(
    'glibc'
    'zlib'
    'libidn2'
    'libnl'
    'sqlite'
    'libxslt'
    'iproute2'
    'procps-ng'
    'ca-certificates-utils'
    'desktop-file-utils'
    'shadow'
    'systemd'
)
optdepends=('iptables-nft: kill switch and firewall support')
provides=('nordvpn')
conflicts=('nordvpn' 'nordvpn-bin' 'nordvpn-git' 'nordvpn-live-bin' 'openvpn-nordvpn')
options=('!strip' '!debug' '!lto')
install=nordvpn-deb.install
source=("nordvpn_${pkgver}_amd64.deb")
sha256sums=('@SHA256@')

package() {
    bsdtar -xf "$srcdir/nordvpn_${pkgver}_amd64.deb" -C "$srcdir" data.tar.gz
    bsdtar -xf "$srcdir/data.tar.gz" -C "$pkgdir" --exclude './etc/init.d*' --exclude './usr/sbin'
    bsdtar -xf "$srcdir/data.tar.gz" -C "$srcdir" ./usr/sbin/nordvpnd
    install -Dm755 "$srcdir/usr/sbin/nordvpnd" "$pkgdir/usr/bin/nordvpnd"
    install -d "$pkgdir/etc/ld.so.conf.d"
    printf '%s\n' '/usr/lib/nordvpn' > "$pkgdir/etc/ld.so.conf.d/nordvpn.conf"
    ln -s /usr/lib/libsqlite3.so.0 "$pkgdir/usr/lib/nordvpn/libsqlite3.so"
}
EOF

cat > "$CLI_DIR/nordvpn-deb.install" <<'EOF'
pre_install() {
    if ! getent group nordvpn >/dev/null 2>&1; then
        groupadd --system nordvpn
    fi
}

pre_upgrade() {
    pre_install
}

post_install() {
    ldconfig
    systemd-tmpfiles --create /usr/lib/tmpfiles.d/nordvpn.conf
    if command -v update-desktop-database >/dev/null 2>&1; then
        update-desktop-database -q /usr/share/applications || true
    fi
}

post_upgrade() {
    post_install
}

post_remove() {
    ldconfig
}
EOF

build_cli_package() {
    local args=(-f --nosign)
    if $BUILD_ONLY; then
        args+=(-d)
    fi
    echo "Building nordvpn-deb..."
    (cd "$CLI_DIR" && makepkg "${args[@]}")
}

find_package() {
    local dir="$1"
    local pkgname="$2"
    local files=()
    shopt -s nullglob
    files=("$dir/${pkgname}-${VERSION}-${PKGREL}-"*.pkg.tar.*)
    shopt -u nullglob

    local file
    for file in "${files[@]}"; do
        if [[ "$file" != *.sig ]]; then
            printf '%s\n' "$file"
            return 0
        fi
    done

    echo "Error: Package file not found in $dir" >&2
    exit 1
}

build_cli_package
CLI_PKG=$(find_package "$CLI_DIR" nordvpn-deb)

GUI_PKG=""
if $WITH_GUI; then
    sed \
        -e "s/@PKGVER@/${VERSION}/g" \
        -e "s/@PKGREL@/${PKGREL}/g" \
        -e "s/@SHA256@/${GUI_SHA256}/g" \
        > "$GUI_DIR/PKGBUILD" <<'EOF'
pkgname=nordvpn-gui-deb
pkgver=@PKGVER@
pkgrel=@PKGREL@
pkgdesc="NordVPN GUI repackaged from the official Debian package"
arch=('x86_64')
url="https://nordvpn.com/download/linux/"
license=('custom:proprietary')
depends=('nordvpn-deb' 'gtk3' 'hicolor-icon-theme')
provides=('nordvpn-gui')
conflicts=('nordvpn-gui' 'nordvpn-gui-bin')
options=('!strip' '!debug' '!lto')
install=nordvpn-gui-deb.install
source=("nordvpn-gui_${pkgver}_amd64.deb")
sha256sums=('@SHA256@')

package() {
    bsdtar -xf "$srcdir/nordvpn-gui_${pkgver}_amd64.deb" -C "$srcdir" data.tar.gz
    bsdtar -xf "$srcdir/data.tar.gz" -C "$pkgdir"
    install -d "$pkgdir/usr/bin"
    ln -s /opt/nordvpn-gui/nordvpn-gui "$pkgdir/usr/bin/nordvpn-gui"
}
EOF

    cat > "$GUI_DIR/nordvpn-gui-deb.install" <<'EOF'
post_install() {
    if command -v update-desktop-database >/dev/null 2>&1; then
        update-desktop-database -q /usr/share/applications || true
    fi
}

post_upgrade() {
    post_install
}

post_remove() {
    post_install
}
EOF

    echo "Building nordvpn-gui-deb..."
    # The GUI package depends on nordvpn-deb, which is installed after both
    # packages are built. Skip the build-time dependency check here. Pacman
    # still enforces the dependency during installation.
    (cd "$GUI_DIR" && makepkg -f --nosign -d)
    GUI_PKG=$(find_package "$GUI_DIR" nordvpn-gui-deb)
fi

if $BUILD_ONLY; then
    echo
    echo "Build complete."
    echo "CLI package: $CLI_PKG"
    if $WITH_GUI; then
        echo "GUI package: $GUI_PKG"
    fi
    echo "Run this script without --build-only to install these packages."
    exit 0
fi

need_sudo

echo "Installing nordvpn-deb..."
sudo pacman -U --noconfirm --needed "$CLI_PKG"

if $WITH_GUI; then
    echo "Installing nordvpn-gui-deb..."
    sudo pacman -U --noconfirm --needed "$GUI_PKG"
fi

sudo systemctl daemon-reload
sudo systemctl enable --now nordvpnd.socket nordvpnd.service

if ! sudo systemctl is-active --quiet nordvpnd.service; then
    echo "Error: nordvpnd.service did not start." >&2
    sudo systemctl status nordvpnd.service --no-pager || true
    exit 1
fi

TARGET_USER=$(id -un)
group_members=$(getent group nordvpn | cut -d: -f4 || true)
if ! printf '%s\n' "$group_members" | tr ',' '\n' | grep -qx "$TARGET_USER"; then
    sudo gpasswd -a "$TARGET_USER" nordvpn
fi

echo
echo "NordVPN ${VERSION} installed from the official Debian packages."
if ! id -nG "$TARGET_USER" | tr ' ' '\n' | grep -qx nordvpn; then
    echo "Log out and log in again, or reboot, so that the nordvpn group applies."
fi
if $WITH_GUI; then
    echo "Start the GUI from the application menu or run: nordvpn-gui"
fi
echo "CLI login: nordvpn login"
