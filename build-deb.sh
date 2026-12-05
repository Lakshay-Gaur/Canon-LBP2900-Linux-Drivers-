#!/usr/bin/env bash
set -euo pipefail

# Build a .deb package for the Canon LBP2900 CAPT driver.
# Run on a Debian/Ubuntu system (or any system with dpkg-deb).

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG_NAME="canon-lbp2900-capt"
VERSION="0.1.4.1"
ARCH="$(dpkg --print-architecture 2>/dev/null || echo amd64)"
MAINTAINER="Local Build <root@localhost>"
DESCRIPTION="Canon LBP2900/LBP3000 CAPT printer driver (rastertocapt, no ccpd)"

BUILD_ROOT="$SCRIPT_DIR/build/deb-root"
PKG_DIR="$SCRIPT_DIR/build"
STAGE="$BUILD_ROOT/${PKG_NAME}_${VERSION}_${ARCH}"

usage() {
  cat <<EOF
Usage: ./build-deb.sh [--version X.Y.Z] [--arch ARCH] [--skip-build]

Builds ${PKG_NAME}_<version>_<arch>.deb in ./build/

Options:
  --version VER   Package version (default: ${VERSION})
  --arch ARCH     Target architecture (default: host dpkg arch or amd64)
  --skip-build    Do not compile; use existing ./rastertocapt
  -h, --help      Show help
EOF
}

SKIP_BUILD=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --version) VERSION="$2"; shift 2 ;;
    --arch) ARCH="$2"; shift 2 ;;
    --skip-build) SKIP_BUILD=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown arg: $1" >&2; usage; exit 2 ;;
  esac
done

log() { printf '\n==> %s\n' "$*"; }

command -v dpkg-deb >/dev/null 2>&1 || { echo "dpkg-deb is required" >&2; exit 1; }

if [[ $SKIP_BUILD -eq 0 ]]; then
  log "Building rastertocapt"
  make -C "$SCRIPT_DIR" clean
  make -C "$SCRIPT_DIR" -j"$(nproc)"
fi

[[ -x "$SCRIPT_DIR/rastertocapt" ]] || { echo "Missing ./rastertocapt; build first." >&2; exit 1; }
[[ -f "$SCRIPT_DIR/ppd/Canon-LBP2900.ppd" ]] || { echo "Missing PPD." >&2; exit 1; }

log "Staging package"
rm -rf "$STAGE"
mkdir -p "$STAGE/DEBIAN"
mkdir -p "$STAGE/usr/lib/cups/filter"
mkdir -p "$STAGE/usr/share/ppd/canon"
mkdir -p "$STAGE/usr/share/doc/$PKG_NAME"
mkdir -p "$STAGE/usr/share/$PKG_NAME"
mkdir -p "$STAGE/etc/udev/rules.d"
mkdir -p "$STAGE/etc/modprobe.d"

install -m 0755 "$SCRIPT_DIR/rastertocapt" "$STAGE/usr/lib/cups/filter/rastertocapt"
install -m 0644 "$SCRIPT_DIR/ppd/Canon-LBP2900.ppd" "$STAGE/usr/share/ppd/canon/Canon-LBP2900.ppd"
install -m 0755 "$SCRIPT_DIR/install.sh" "$STAGE/usr/share/$PKG_NAME/install.sh"
install -m 0644 "$SCRIPT_DIR/README.md" "$STAGE/usr/share/doc/$PKG_NAME/README.md" 2>/dev/null || true
install -m 0644 "$SCRIPT_DIR/COPYING" "$STAGE/usr/share/doc/$PKG_NAME/COPYING" 2>/dev/null || true
install -m 0644 "$SCRIPT_DIR/AUTHORS" "$STAGE/usr/share/doc/$PKG_NAME/AUTHORS" 2>/dev/null || true

cat > "$STAGE/etc/udev/rules.d/99-canon-lbp2900-capt.rules" <<'RULE'
# Canon LBP2900/LBP3000 (CAPT) - ensure USB device is accessible to CUPS (lp group)
ACTION=="add|change", SUBSYSTEM=="usb", ATTR{idVendor}=="04a9", ATTR{idProduct}=="2676", MODE="0664", GROUP="lp", ENV{libsane_matched}="yes"
ACTION=="add|change", SUBSYSTEM=="usb", ATTR{idVendor}=="04a9", ATTR{idProduct}=="2659", MODE="0664", GROUP="lp", ENV{libsane_matched}="yes"
ACTION=="add|change", SUBSYSTEM=="usb", ATTR{idVendor}=="04a9", ATTR{idProduct}=="262a", MODE="0664", GROUP="lp", ENV{libsane_matched}="yes"
RULE

cat > "$STAGE/etc/modprobe.d/blacklist-canon-capt-usblp.conf" <<'CONF'
# Canon CAPT USB printers (LBP2900/3000) are driven via the CUPS USB backend
# (libusb). The usblp kernel module conflicts with this by claiming the interface.
blacklist usblp
CONF

# Compute installed size (KB)
INSTALLED_SIZE=$(du -sk "$STAGE" | awk '{print $1}')

cat > "$STAGE/DEBIAN/control" <<CTRL
Package: ${PKG_NAME}
Version: ${VERSION}
Section: print
Priority: optional
Architecture: ${ARCH}
Maintainer: ${MAINTAINER}
Depends: cups, libcups2t64 | libcups2, libcupsimage2t64 | libcupsimage2
Recommends: cups-bsd
Installed-Size: ${INSTALLED_SIZE}
Description: ${DESCRIPTION}
 Canon CAPT driver for LBP2900/LBP3000 using the open-source rastertocapt
 filter (agalakhov/captdriver lineage). This package installs the filter and
 PPD only; it does NOT use Canon's legacy 32-bit ccpd daemon.
 .
 After installation, register the printer with:
   sudo /usr/share/${PKG_NAME}/install.sh --skip-build
 or let the postinst auto-detect and register it.
CTRL

cat > "$STAGE/DEBIAN/postinst" <<'POSTINST'
#!/usr/bin/env bash
set -e

log() { printf 'canon-lbp2900-capt: %s\n' "$*"; }

case "${1:-configure}" in
  configure)
    # Reload udev rules for the USB permissions rule
    if command -v udevadm >/dev/null 2>&1; then
      udevadm control --reload-rules || true
      udevadm trigger --subsystem-match=usb || true
    fi

    # Ensure filter is executable
    if [ -f /usr/lib/cups/filter/rastertocapt ]; then
      chmod 0755 /usr/lib/cups/filter/rastertocapt
    fi

    # Restart CUPS to pick up the new filter/PPD
    if command -v systemctl >/dev/null 2>&1; then
      systemctl restart cups 2>/dev/null || systemctl restart cups.service 2>/dev/null || true
    fi

    # Attempt to unload usblp (blacklist takes effect on next boot/replug)
    if lsmod | grep -q '^usblp'; then
      if rmmod usblp 2>/dev/null; then
        log "Unloaded usblp kernel module."
      else
        log "WARN: Could not unload usblp. Reboot or replug the printer may be required."
      fi
    fi

    # Auto-register if a Canon LBP2900/3000 is connected and no queue exists
    if command -v lpinfo >/dev/null 2>&1 && command -v lpadmin >/dev/null 2>&1; then
      URI=$(lpinfo -v 2>/dev/null | awk '/usb:.*Canon.*LBP2900/{print $2; exit} /usb:.*Canon.*LBP3000/{print $2; exit} /usb:.*04A9.*2676/{print $2; exit}')
      if [ -n "$URI" ]; then
        if ! lpstat -p Canon-LBP2900 >/dev/null 2>&1; then
          log "Detected printer at $URI - registering queue 'Canon-LBP2900'"
          lpadmin -p Canon-LBP2900 -E -v "$URI" -P /usr/share/ppd/canon/Canon-LBP2900.ppd -o printer-is-shared=false || \
            log "WARN: Auto-registration failed. Run: sudo /usr/share/canon-lbp2900-capt/install.sh --skip-build"
          cupsenable Canon-LBP2900 2>/dev/null || true
          cupsaccept Canon-LBP2900 2>/dev/null || true
        else
          log "Queue 'Canon-LBP2900' already exists; leaving it unchanged."
        fi
      else
        log "No Canon LBP2900/3000 detected on USB. Connect the printer then run:"
        log "  sudo /usr/share/canon-lbp2900-capt/install.sh --skip-build"
      fi
    fi
    ;;
esac

exit 0
POSTINST

cat > "$STAGE/DEBIAN/prerm" <<'PRERM'
#!/usr/bin/env bash
set -e
case "${1:-remove}" in
  remove|upgrade|deconfigure)
    if command -v lpadmin >/dev/null 2>&1; then
      if lpstat -p Canon-LBP2900 >/dev/null 2>&1; then
        echo "canon-lbp2900-capt: removing CUPS queue 'Canon-LBP2900'"
        lpadmin -x Canon-LBP2900 || true
      fi
    fi
    ;;
esac
exit 0
PRERM

cat > "$STAGE/DEBIAN/postrm" <<'POSTRM'
#!/usr/bin/env bash
set -e
case "${1:-remove}" in
  purge|remove)
    if command -v udevadm >/dev/null 2>&1; then
      udevadm control --reload-rules || true
    fi
    if command -v systemctl >/dev/null 2>&1; then
      systemctl restart cups 2>/dev/null || true
    fi
    echo "canon-lbp2900-capt: removed. Note: usblp blacklist was removed; reboot to reload usblp if needed."
    ;;
esac
exit 0
POSTRM

chmod 0755 "$STAGE/DEBIAN/postinst" "$STAGE/DEBIAN/prerm" "$STAGE/DEBIAN/postrm"

log "Building .deb"
mkdir -p "$PKG_DIR"
OUT="$PKG_DIR/${PKG_NAME}_${VERSION}_${ARCH}.deb"
# fakeroot not strictly needed when building as root; use it if available for correct ownership
if command -v fakeroot >/dev/null 2>&1; then
  fakeroot dpkg-deb --build "$STAGE" "$OUT"
else
  dpkg-deb --build "$STAGE" "$OUT"
fi

log "Done"
echo "Package: $OUT"
dpkg-deb --info "$OUT" || true
