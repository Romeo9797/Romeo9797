#!/bin/bash
# Removes the udev rule and script installed by install.sh.
# Existing logs under /var/log/usb-monitor/ are left in place -
# delete that directory yourself if you don't want to keep them.
set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then
  echo "Run this with sudo: sudo ./uninstall.sh" >&2
  exit 1
fi

rm -f /etc/udev/rules.d/99-usb-monitor.rules
rm -f /usr/local/bin/usb-monitor.sh
rm -f /etc/logrotate.d/usb-monitor

udevadm control --reload-rules

echo "Uninstalled. Logs (if any) are still at /var/log/usb-monitor/"
