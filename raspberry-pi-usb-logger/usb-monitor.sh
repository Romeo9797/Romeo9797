#!/bin/bash
#
# usb-monitor.sh
#
# Triggered by udev (see 99-usb-monitor.rules) whenever a USB device is
# plugged in or removed. It does NOT block or mount anything - it only
# writes down what it can see at that moment, so you have a record to
# look back at if something seems off later.
#
# For each event it saves:
#   - the device's identity (vendor/model/serial/USB class info)
#   - the full USB descriptor dump (lsusb -v)
#   - the last lines of the kernel log
#   - a snapshot of network connections and running processes at that
#     exact second (so an insertion that lines up with a new outbound
#     connection or a new process stands out)
#
# It also flags a few "unlikely but worth knowing about" patterns:
#   - a device that presents itself as BOTH a keyboard/mouse (HID) and
#     storage at once - the classic BadUSB / "Rubber Ducky" signature
#   - any USB device claiming to be a network adapter (a common trick
#     for USB-based MITM/exfil boxes disguised as Ethernet dongles)
#   - any HID (keyboard/mouse) device showing up at all, in case you
#     did not just plug in a keyboard or mouse yourself

set -u

EVENT="${1:-unknown}"      # add | remove
DEVCLASS="${2:-unknown}"   # usb_device | block_partition | block_disk
DEVPATH="${3:-}"           # sysfs path passed in by udev as %p

LOG_DIR="/var/log/usb-monitor"
EVENTS_DIR="$LOG_DIR/events"
MASTER_LOG="$LOG_DIR/usb-monitor.log"

mkdir -p "$EVENTS_DIR"
chmod 700 "$LOG_DIR" "$EVENTS_DIR" 2>/dev/null || true

have() { command -v "$1" >/dev/null 2>&1; }

TS_UTC="$(date -u +%Y%m%dT%H%M%SZ)"
TS_HUMAN="$(date -u '+%Y-%m-%d %H:%M:%S UTC')"
EVENT_ID="${TS_UTC}_${EVENT}_$$"
EVENT_FILE="$EVENTS_DIR/${EVENT_ID}.log"

# Create the file with tight permissions before anything is written to
# it - the contents (network connections, process list) are sensitive.
: > "$EVENT_FILE"
chmod 600 "$EVENT_FILE"

{
  echo "==================================================================="
  echo "USB MONITOR EVENT"
  echo "Time (UTC) : $TS_HUMAN"
  echo "Event      : $EVENT"
  echo "Class      : $DEVCLASS"
  echo "Devpath    : $DEVPATH"
  echo "==================================================================="
} >> "$EVENT_FILE"

# ---- udev / sysfs properties --------------------------------------------
PROPS=""
if [ -n "$DEVPATH" ] && have udevadm; then
  PROPS="$(udevadm info --query=property --path="$DEVPATH" 2>/dev/null || true)"
fi

{
  echo ""
  echo "--- udevadm properties ---"
  if [ -n "$PROPS" ]; then
    echo "$PROPS"
  else
    echo "(unavailable - normal on 'remove' events, the device is already gone)"
  fi
} >> "$EVENT_FILE"

get_prop() {
  printf '%s\n' "$PROPS" | sed -n "s/^$1=//p" | head -n1
}

VENDOR_ID="$(get_prop ID_VENDOR_ID)"
MODEL_ID="$(get_prop ID_MODEL_ID)"
VENDOR_STR="$(get_prop ID_VENDOR_FROM_DATABASE)"
[ -z "$VENDOR_STR" ] && VENDOR_STR="$(get_prop ID_VENDOR)"
MODEL_STR="$(get_prop ID_MODEL_FROM_DATABASE)"
[ -z "$MODEL_STR" ] && MODEL_STR="$(get_prop ID_MODEL)"
SERIAL="$(get_prop ID_SERIAL_SHORT)"
[ -z "$SERIAL" ] && SERIAL="$(get_prop ID_SERIAL)"
INTERFACES="$(get_prop ID_USB_INTERFACES)"
DEVNAME="$(get_prop DEVNAME)"
FS_LABEL="$(get_prop ID_FS_LABEL)"
FS_TYPE="$(get_prop ID_FS_TYPE)"

# ---- classify interfaces -------------------------------------------------
# ID_USB_INTERFACES looks like ":080650:080650:" - colon-delimited
# 6-hex-digit groups of class+subclass+protocol. The class byte is the
# first two hex characters. 03 = HID, 08 = mass storage, 02/0a = CDC
# (network/modem).
HAS_HID=0
HAS_STORAGE=0
HAS_NET=0
if [ -n "$INTERFACES" ]; then
  OLD_IFS="$IFS"
  IFS=':'
  for triplet in $INTERFACES; do
    [ -z "$triplet" ] && continue
    class="${triplet:0:2}"
    case "$class" in
      03) HAS_HID=1 ;;
      08) HAS_STORAGE=1 ;;
      02|0a) HAS_NET=1 ;;
    esac
  done
  IFS="$OLD_IFS"
fi

FLAGS=""
if [ "$HAS_HID" = "1" ] && [ "$HAS_STORAGE" = "1" ]; then
  FLAGS="$FLAGS BADUSB_SUSPECT(hid+storage-composite)"
fi
if [ "$HAS_NET" = "1" ]; then
  FLAGS="$FLAGS UNEXPECTED_NET_INTERFACE(usb-ethernet-or-modem)"
fi
if [ "$HAS_HID" = "1" ] && [ "$DEVCLASS" = "usb_device" ]; then
  FLAGS="$FLAGS HID_DEVICE(confirm-you-plugged-in-a-keyboard-or-mouse)"
fi

{
  echo ""
  echo "--- summary ---"
  echo "Vendor ID   : ${VENDOR_ID:-?}"
  echo "Product ID  : ${MODEL_ID:-?}"
  echo "Vendor      : ${VENDOR_STR:-?}"
  echo "Model       : ${MODEL_STR:-?}"
  echo "Serial      : ${SERIAL:-?}"
  echo "Dev node    : ${DEVNAME:-?}"
  echo "FS type     : ${FS_TYPE:-?}"
  echo "FS label    : ${FS_LABEL:-?}"
  echo "Interfaces  : ${INTERFACES:-?}"
  echo "Flags       : ${FLAGS:-none}"
} >> "$EVENT_FILE"

# ---- full USB descriptor dump (forensic detail) -------------------------
if [ "$EVENT" = "add" ] && [ -n "$VENDOR_ID" ] && [ -n "$MODEL_ID" ] && have lsusb; then
  {
    echo ""
    echo "--- lsusb -v -d ${VENDOR_ID}:${MODEL_ID} ---"
    lsusb -v -d "${VENDOR_ID}:${MODEL_ID}" 2>&1
  } >> "$EVENT_FILE"
fi

# ---- recent kernel messages ----------------------------------------------
{
  echo ""
  echo "--- recent kernel log ---"
  if have journalctl; then
    journalctl -k -n 80 --no-pager 2>&1
  elif have dmesg; then
    dmesg -T 2>/dev/null | tail -n 80
  else
    echo "(no journalctl or dmesg available)"
  fi
} >> "$EVENT_FILE"

# ---- what else was happening on the box right now ------------------------
{
  echo ""
  echo "--- network connections at time of event (ss -tunap) ---"
  if have ss; then
    ss -tunap 2>&1
  else
    echo "(ss not available)"
  fi

  echo ""
  echo "--- running processes at time of event ---"
  if have ps; then
    ps -eo pid,ppid,user,stat,etimes,cmd --sort=-etimes 2>&1 | head -n 60
  else
    echo "(ps not available)"
  fi
} >> "$EVENT_FILE"

# ---- one-line summary in the master log -----------------------------------
touch "$MASTER_LOG" 2>/dev/null || true
chmod 600 "$MASTER_LOG" 2>/dev/null || true

SUMMARY="$TS_HUMAN | $EVENT | $DEVCLASS | vid=${VENDOR_ID:-?} pid=${MODEL_ID:-?} vendor=${VENDOR_STR:-?} model=${MODEL_STR:-?} serial=${SERIAL:-?} fs=${FS_TYPE:-?}${FLAGS:+ | FLAGS:$FLAGS} | detail=$EVENT_FILE"
echo "$SUMMARY" >> "$MASTER_LOG"

if have logger; then
  if [ -n "$FLAGS" ]; then
    logger -p auth.warning -t usb-monitor "SUSPICIOUS $SUMMARY"
  else
    logger -p auth.info -t usb-monitor "$SUMMARY"
  fi
fi

exit 0
