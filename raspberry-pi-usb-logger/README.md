# Raspberry Pi USB Insertion Logger

Watches every USB port on the Pi and writes a log entry the moment
anything is plugged in or unplugged - so if you ever wonder "did
something happen while I wasn't looking," there's a record to check.

## Why this exists

Most "USB security" advice stops at mass-storage devices. That misses
the more interesting cases:

- **BadUSB / "Rubber Ducky" style attacks** - a stick that enumerates
  as a keyboard and types commands the instant it's plugged in. It
  never shows up as storage at all.
- **Rogue network adapters** - a USB dongle that presents itself as an
  Ethernet or modem interface, used for traffic interception or
  exfiltration.
- **Anything else unexpected** - a keyboard/mouse appearing when you
  didn't plug one in, a device with a vendor/serial you don't
  recognize, etc.

So this watches **every USB device event**, not just storage, and
flags the unlikely-but-not-impossible patterns above instead of
ignoring them.

## What it logs, per event

- Device identity: vendor ID, product ID, vendor/model strings, serial
  number, USB interface classes
- Full USB descriptor dump (`lsusb -v`) for forensic detail
- The last ~80 lines of the kernel log at that moment
- A snapshot of active network connections (`ss -tunap`) and running
  processes, so an insertion that coincides with a new connection or a
  new process stands out later
- A one-line summary appended to a master log, plus a full per-event
  detail file

Suspicious combinations (see below) are also sent to syslog with a
`warning` priority tag `usb-monitor`, so they show up alongside your
other system logs and can be picked up by anything already watching
syslog.

## What it flags

| Flag | Meaning |
|---|---|
| `BADUSB_SUSPECT` | Device claims to be a keyboard/mouse (HID) *and* storage at once - the classic BadUSB signature |
| `UNEXPECTED_NET_INTERFACE` | Device claims to be a USB network/modem adapter |
| `HID_DEVICE` | Any keyboard/mouse-class device appeared - worth a glance if you didn't plug one in |

A flag means "look at this," not "this is definitely malicious" - some
legitimate devices (e.g. certain security keys, all-in-one card
readers) are composite too. The point is to make the unlikely case
visible instead of silently ignored.

## What it deliberately does NOT do

- **It does not auto-mount or read the contents of a storage device.**
  Some attacks trigger on file access alone (thumbnailing, autorun,
  crafted filesystem metadata), so this tool only looks at what the
  *device itself* announces, never its file contents. If you want to
  inspect files from a stick you don't trust, do that on a separate,
  disposable/offline machine - not the Pi that's supposed to be
  watching for trouble.
- **It does not block anything.** This is a logger, not a firewall.
  If you also want to actively block unauthorized devices, look at
  [USBGuard](https://usbguard.github.io/) - it pairs well with this
  script (USBGuard blocks, this logs the full picture around the
  event).

## Install

```bash
cd raspberry-pi-usb-logger
sudo ./install.sh
```

This copies `usb-monitor.sh` to `/usr/local/bin/`, the udev rule to
`/etc/udev/rules.d/`, sets up log rotation, and reloads udev. No
reboot required.

## Test it

Plug in (or unplug) any USB device, then:

```bash
sudo tail -f /var/log/usb-monitor/usb-monitor.log
```

You should see a summary line appear within a second or two. The full
detail file it points to is under `/var/log/usb-monitor/events/`.

## Reading the logs

- `/var/log/usb-monitor/usb-monitor.log` - one line per event, good
  for a quick scan or `grep`
- `/var/log/usb-monitor/events/*.log` - full detail per event
  (descriptors, kernel log, network/process snapshot)

Both are root-only (`chmod 600`/`700`) since the snapshots include
network connection and process details. Use `sudo` to read them.

## Uninstall

```bash
sudo ./uninstall.sh
```

Existing logs are left in place; delete `/var/log/usb-monitor/`
yourself if you don't want to keep them.

## Hardening ideas, if you want to go further

- **Ship logs off the Pi.** If the Pi itself were ever compromised,
  local logs could be altered or deleted. Point rsyslog at a remote
  log server (the script already tags entries via `logger -t
  usb-monitor`, so forwarding is a one-line rsyslog config change) so
  the evidence lives somewhere an attacker on the Pi can't touch.
- **Add USBGuard** if you want devices you haven't approved to be
  blocked outright, not just logged.
- **Alerting.** The syslog `warning` priority on flagged events is
  ready to hook into anything you already use for alerts (email,
  ntfy.sh, a webhook via a small rsyslog action, etc.).

## A note on scope

Only run this on hardware you own or are explicitly authorized to
monitor.
