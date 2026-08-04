#!/bin/bash
# Installs the USB insertion/removal logger onto this Raspberry Pi:
# copies the script and udev rule into place, sets up log rotation,
# and reloads udev so it starts working immediately - no reboot needed.
set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then
  echo "Run this with sudo: sudo ./install.sh" >&2
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

install -m 755 -o root -g root "$SCRIPT_DIR/usb-monitor.sh" /usr/local/bin/usb-monitor.sh
install -m 644 -o root -g root "$SCRIPT_DIR/99-usb-monitor.rules" /etc/udev/rules.d/99-usb-monitor.rules
install -m 644 -o root -g root "$SCRIPT_DIR/usb-monitor.logrotate" /etc/logrotate.d/usb-monitor

mkdir -p /var/log/usb-monitor/events
chmod 700 /var/log/usb-monitor /var/log/usb-monitor/events

udevadm control --reload-rules
udevadm trigger

echo "Installed."
echo ""
echo "Logs live under /var/log/usb-monitor/ (root-only, they contain"
echo "network/process snapshots)."
echo ""
echo "Test it: unplug/replug any USB device, then run:"
echo "  sudo tail -f /var/log/usb-monitor/usb-monitor.log"
