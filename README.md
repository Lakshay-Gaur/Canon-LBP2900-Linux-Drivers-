# Canon LBP2900 / LBP3000 CAPT driver (no ccpd)

Self-contained CUPS driver package for Canon LBP2900/LBP3000 USB laser printers on modern Ubuntu (24.04 / 26.04+), **without** Canon's legacy 32-bit `ccpd` daemon.

This package vendors the open-source `rastertocapt` CAPT filter (agalakhov/captdriver lineage, with LBP2900 fixes) and ships a ready-to-use PPD plus install/packaging scripts.

## What this is

- **Filter:** `rastertocapt` (C, CUPS raster filter) — converts CUPS raster to Canon CAPT protocol and talks to the printer over the CUPS USB backend side-channel.
- **PPD:** `ppd/Canon-LBP2900.ppd` — tuned for Canon LBP2900 (600 DPI, A4/Letter default set, USB).
- **No daemon:** does not install or require `ccpd`, `captstatusui`, or Canon's 32-bit libs.
- **USB only:** CAPT is a host-based USB protocol.

## Supported models

- Canon LBP2900 (primary target, `WORKS`)
- Canon LBP3000 (same code path, experimental per upstream)

The source also contains ops for LBP3010/6000 families, but this package/PPD is scoped to LBP2900.

## Build dependencies (Ubuntu 24.04/26.04)

```sh
sudo apt-get update
sudo apt-get install -y build-essential libcups2-dev libcupsimage2-dev cups cups-client
```

## Build

```sh
make
```

This produces `./rastertocapt`. The Makefile uses `cups-config` (from `libcups2-dev`) for CUPS flags/libs and compiles with:

- `-std=c99 -Wall -Wextra -pedantic` (no deprecation warnings expected against modern libcups2)

To clean:

```sh
make clean
```

## Install (recommended)

```sh
sudo ./install.sh
```

What `install.sh` does:

1. Builds `rastertocapt` (unless `--skip-build`).
2. Installs the filter to `/usr/lib/cups/filter/rastertocapt`.
3. Installs the PPD to `/usr/share/ppd/canon/Canon-LBP2900.ppd`.
4. Installs a udev rule granting the `lp` group access to Canon LBP2900/3000 USB IDs (`04a9:2676`, `04a9:2659`, `04a9:262a`).
5. Blacklists the `usblp` kernel module (`/etc/modprobe.d/blacklist-canon-capt-usblp.conf`) to prevent it from claiming the USB interface away from CUPS' libusb backend, then unloads `usblp` if it is currently loaded.
6. Restarts/enables CUPS.
7. Auto-detects the printer USB URI via `lpinfo -v` and registers/updates a CUPS queue with `lpadmin`.

Useful options:

```sh
sudo ./install.sh --name Canon-LBP2900              # custom queue name
sudo ./install.sh --uri 'usb://Canon/LBP2900?serial=XXXX'  # explicit URI
sudo ./install.sh --skip-build                       # install prebuilt filter
sudo ./install.sh --no-register                      # install files only
```
## The Command for Noobs to install(tested on Kbuntu)
  1.Download it from release and extract it.
 
  2.Copy the command below but change the file destination to the folder you extracted just like i did.
 
  3.Plug in the turned on printer.
 
  4.cd "/home/lakshay/Documents/Default Project/canon-lbp2900-capt".
   sudo apt-get update
   sudo apt-get install -y build-essential libcups2-dev libcupsimage2-dev cups cups-client
   sudo ./install.sh

  5.What that will do on your laptop:.

   compile rastertocapt against system CUPS libs
   install filter to /usr/lib/cups/filter/rastertocapt
   install PPD to /usr/share/ppd/canon/Canon-LBP2900.ppd
   blacklist/unload usblp (to avoid USB claim conflicts) and install a udev rule
   auto-detect the connected Canon LBP2900 USB URI (lpinfo -v) and register/enable the CUPS queue

  6.It works but it make have some delay as there is not windows like printer window.

## Build a .deb package

```sh
./build-deb.sh
# output: ./build/canon-lbp2900-capt_<version>_<arch>.deb
```

The package:

- Depends on `cups`, `libcups2`, `libcupsimage2`.
- Installs filter, PPD, udev rule, and usblp blacklist.
- On install (`postinst`): reloads udev, restarts CUPS, unloads `usblp` if loaded, and auto-registers a `Canon-LBP2900` queue when a matching USB device is detected.
- On removal (`prerm`): removes the `Canon-LBP2900` queue.

Install the deb:

```sh
sudo apt install ./build/canon-lbp2900-capt_*_amd64.deb
```

## Manual registration (if auto-detect fails)

Find the URI:

```sh
lpinfo -v | grep -i canon
```

Register:

```sh
sudo lpadmin -p Canon-LBP2900 -E \
  -v "usb://Canon/LBP2900?serial=XXXX" \
  -P /usr/share/ppd/canon/Canon-LBP2900.ppd
sudo cupsenable Canon-LBP2900
sudo cupsaccept Canon-LBP2900
```

## Test

```sh
lp -d Canon-LBP2900 /usr/share/cups/data/testprint
```

Check logs:

```sh
journalctl -u cups -f
# or
tail -f /var/log/cups/error_log
```

## usblp conflict (important)

The CAPT filter communicates with the printer through the CUPS USB backend (libusb user-space). The kernel `usblp` module can claim the same interface and prevent this. The installer/package blacklists `usblp` and unloads it. If you need `usblp` for another printer, remove `/etc/modprobe.d/blacklist-canon-capt-usblp.conf` and reboot (then use a different strategy for the LBP2900).

## Notes / troubleshooting

- If the printer is not detected, replug it after installation (udev rule + usblp blacklist).
- Make sure the printer is powered on before printing; CAPT requires bidirectional status.
- The filter logs with the `DEBUG: CAPT:` / `ERROR: CAPT:` prefix in the CUPS error log.
- This is a host-based protocol driver: it only works over USB.
- Paper sizes supported by the bundled PPD: A4, Letter, Legal, A5, B5, Executive, Env #10/DL/C5/Monarch. The filter also understands the common CAPT media codes.

## Source / license

- Filter code: based on `agalakhov/captdriver` (GNU GPL v3). See `COPYING` and `AUTHORS`.
- Packaging/PPD/scripts in this bundle: GPL v3 (same terms as the filter).
