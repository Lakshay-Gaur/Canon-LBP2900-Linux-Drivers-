#!/usr/bin/env bash
set -euo pipefail

# Canon LBP2900 CAPT driver installer (no ccpd daemon)
# Supports Ubuntu 24.04/26.04+ (and similar systemd-based distros).

if [[ ${EUID:-$(id -u)} -ne 0 ]]; then
  echo "This installer must be run as root (use: sudo ./install.sh)" >&2
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PRINTER_NAME_DEFAULT="Canon-LBP2900"
PPD_SRC="$SCRIPT_DIR/ppd/Canon-LBP2900.ppd"
FILTER_SRC="$SCRIPT_DIR/rastertocapt"
FILTER_DST="/usr/lib/cups/filter/rastertocapt"
PPD_DST_DIR="/usr/share/ppd/canon"
PPD_DST="$PPD_DST_DIR/Canon-LBP2900.ppd"
UDEV_RULE="/etc/udev/rules.d/99-canon-lbp2900-capt.rules"
BLACKLIST_CONF="/etc/modprobe.d/blacklist-canon-capt-usblp.conf"

usage() {
  cat <<EOF
Usage: sudo ./install.sh [--name PRINTER_NAME] [--uri USB_URI] [--skip-build] [--no-register]

Options:
  --name PRINTER_NAME   CUPS queue name (default: ${PRINTER_NAME_DEFAULT})
  --uri USB_URI         Explicit USB URI (auto-detected if omitted)
  --skip-build          Do not compile; use existing ./rastertocapt
  --no-register         Install files but do not create/update the CUPS queue
  -h, --help            Show this help

Examples:
  sudo ./install.sh
  sudo ./install.sh --name LBP2900 --uri 'usb://Canon/LBP2900?serial=XXXX'
EOF
}

PRINTER_NAME="$PRINTER_NAME_DEFAULT"
USB_URI=""
SKIP_BUILD=0
NO_REGISTER=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --name) PRINTER_NAME="$2"; shift 2 ;;
    --uri) USB_URI="$2"; shift 2 ;;
    --skip-build) SKIP_BUILD=1; shift ;;
    --no-register) NO_REGISTER=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage; exit 2 ;;
  esac
done

log() { printf '\n==> %s\n' "$*"; }
warn() { printf 'WARN: %s\n' "$*" >&2; }

need_cmd() {
  command -v "$1" >/dev/null 2>&1 || { echo "Missing required command: $1" >&2; exit 1; }
}

log "Checking dependencies"
need_cmd lpinfo
need_cmd lpadmin
need_cmd lpstat
need_cmd systemctl
need_cmd udevadm

if [[ $SKIP_BUILD -eq 0 ]]; then
  need_cmd make
  need_cmd cc || need_cmd gcc
  if ! command -v cups-config >/dev/null 2>&1; then
    echo "cups-config not found. Install: sudo apt-get install libcups2-dev libcupsimage2-dev cups" >&2
    exit 1
  fi
  log "Building rastertocapt filter"
  make -C "$SCRIPT_DIR" clean
  make -C "$SCRIPT_DIR" -j"$(nproc)"
else
  log "Skipping build (--skip-build)"
fi

if [[ ! -x "$FILTER_SRC" ]]; then
  echo "Filter not found or not executable: $FILTER_SRC" >&2
  echo "Run without --skip-build or build manually with 'make'." >&2
  exit 1
fi
if [[ ! -f "$PPD_SRC" ]]; then
  echo "PPD not found: $PPD_SRC" >&2
  exit 1
fi

log "Installing filter and PPD"
install -d -m 0755 "$(dirname "$FILTER_DST")"
install -m 0755 "$FILTER_SRC" "$FILTER_DST"
install -d -m 0755 "$PPD_DST_DIR"
install -m 0644 "$PPD_SRC" "$PPD_DST"

# Handle usblp conflict: the usblp kernel module can claim the device and block
# CUPS' usb backend (libusb). Blacklisting usblp is the standard fix for CAPT
# printers that must be accessed directly via the userspace USB backend.
log "Configuring USB (usblp conflict handling)"
cat > "$UDEV_RULE" <<'RULE'
# Canon LBP2900/LBP3000 (CAPT) - ensure USB device is accessible to CUPS (lp group)
ACTION=="add|change", SUBSYSTEM=="usb", ATTR{idVendor}=="04a9", ATTR{idProduct}=="2676", MODE="0664", GROUP="lp", ENV{libsane_matched}="yes"
ACTION=="add|change", SUBSYSTEM=="usb", ATTR{idVendor}=="04a9", ATTR{idProduct}=="2659", MODE="0664", GROUP="lp", ENV{libsane_matched}="yes"
ACTION=="add|change", SUBSYSTEM=="usb", ATTR{idVendor}=="04a9", ATTR{idProduct}=="262a", MODE="0664", GROUP="lp", ENV{libsane_matched}="yes"
RULE

cat > "$BLACKLIST_CONF" <<'CONF'
# Canon CAPT USB printers (LBP2900/3000) are driven via the CUPS USB backend
# (libusb). The usblp kernel module conflicts with this by claiming the
# interface. Blacklist it to allow direct USB access.
blacklist usblp
CONF

udevadm control --reload-rules || true
udevadm trigger --subsystem-match=usb || true

# Unload usblp if currently loaded (safe to ignore if in use by other printers;
# in that case we warn but continue).
if lsmod | grep -q '^usblp'; then
  if rmmod usblp 2>/dev/null; then
    echo "Unloaded usblp kernel module."
  else
    warn "Could not unload usblp (it may be in use). A reboot may be required for the blacklist to take effect."
  fi
else
  echo "usblp is not loaded (good)."
fi

# Ensure CUPS is running
log "Ensuring CUPS is running"
if ! systemctl is-active --quiet cups; then
  systemctl enable --now cups
fi

if [[ $NO_REGISTER -eq 1 ]]; then
  log "Skipping printer registration (--no-register)"
  echo "Done. Filter: $FILTER_DST  PPD: $PPD_DST"
  exit 0
fi

log "Detecting Canon LBP2900 USB URI"
detect_uri() {
  # Prefer an exact Canon LBP2900 match, then LBP3000 (same driver), then any 04a9 CAPT-ish USB printer.
  lpinfo -v 2>/dev/null | awk '/usb:.*Canon.*LBP2900/{print $2; exit}
                                /usb:.*Canon.*LBP3000/{print $2; exit}
                                /usb:.*Canon.*LBP/{print $2; exit}
                                /usb:.*04A9.*2676/{print $2; exit}'
}

if [[ -z "$USB_URI" ]]; then
  USB_URI="$(detect_uri || true)"
fi

if [[ -z "$USB_URI" ]]; then
  warn "Could not auto-detect a Canon LBP2900/3000 USB device."
  echo "Available USB URIs (if any):"
  lpinfo -v 2>/dev/null | grep '^direct usb' || echo "  (none found)"
  echo
  echo "The filter and PPD were installed. Re-run with --uri once the printer is connected:"
  echo "  sudo ./install.sh --name '$PRINTER_NAME' --uri 'usb://Canon/LBP2900?...'"
  exit 0
fi

echo "Using URI: $USB_URI"

log "Registering CUPS queue '$PRINTER_NAME'"
# Remove existing queue with same name to ensure clean PPD/filter binding.
if lpstat -p "$PRINTER_NAME" >/dev/null 2>&1; then
  echo "Existing queue '$PRINTER_NAME' found; replacing it."
  lpadmin -x "$PRINTER_NAME" || true
fi

lpadmin -p "$PRINTER_NAME" -E -v "$USB_URI" -P "$PPD_DST" -o printer-is-shared=false
cupsenable "$PRINTER_NAME"
cupsaccept "$PRINTER_NAME"

# Set as default if none exists
if ! lpstat -d 2>/dev/null | grep -q 'system default destination'; then
  lpadmin -d "$PRINTER_NAME" || true
fi

log "Verifying"
lpstat -p "$PRINTER_NAME" -v || true

cat <<EOF

Installation complete.
  Queue:   $PRINTER_NAME
  URI:     $USB_URI
  Filter:  $FILTER_DST
  PPD:     $PPD_DST

Notes:
  - This driver uses the open-source 'rastertocapt' CAPT filter (no ccpd daemon).
  - The 'usblp' kernel module has been blacklisted to avoid USB conflicts.
    If another USB printer needs usblp, remove $BLACKLIST_CONF and reboot.
  - If the printer was just plugged in, you may need to replug it once.
  - Test print:  lp -d "$PRINTER_NAME" /usr/share/cups/data/testprint
  - Logs:        journalctl -u cups -f  (or /var/log/cups/error_log)
EOF
