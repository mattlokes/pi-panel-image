#!/bin/sh
# Offline test of layer/pi-panel.d/.../usb-bootdev against a fake device tree
# and sysfs. Runs under sh, and under busybox sh too if it is installed.
#
#   scripts/test-usb-bootdev.sh
set -eu

REPO=$(cd "$(dirname "$0")/.." && pwd)
HELPER=$REPO/layer/pi-panel.d/customize.overlay/usr/libexec/pi-panel/usb-bootdev
T=$(mktemp -d)
trap 'rm -rf -- "$T"' EXIT
fails=0

u32() {   # big-endian u32, as in the device tree
    printf "$(printf '\\%03o\\%03o\\%03o\\%03o' $(($1>>24&255)) $(($1>>16&255)) $(($1>>8&255)) $(($1&255)))"
}

dt() {    # dt <boot-mode> <partition>
    mkdir -p "$T/proc/device-tree/chosen/bootloader"
    u32 "$1" > "$T/proc/device-tree/chosen/bootloader/boot-mode"
    u32 "$2" > "$T/proc/device-tree/chosen/bootloader/partition"
}

disk() {  # disk <name> <partname>... : partitions numbered from 1
    d=$1; shift; n=1
    mkdir -p "$T/sys/class/block/$d"
    for p in "$@"; do
        mkdir -p "$T/sys/class/block/$d/$d$n"
        printf 'MAJOR=8\nMINOR=%s\nDEVNAME=%s\nDEVTYPE=partition\nPARTN=%s\nPARTNAME=%s\n' \
            "$n" "$d$n" "$n" "$p" > "$T/sys/class/block/$d/$d$n/uevent"
        ln -sfn "$d/$d$n" "$T/sys/class/block/$d$n"
        n=$((n+1))
    done
}

LAYOUT="bootconfig boot_a boot_b system_a system_b persistent"

check() { # check <shell> <dev> <expected output, lines joined by ;>
    out=$(PIPANEL_USBBOOT_ROOT=$T $1 "$HELPER" "$2" 2>/dev/null | paste -sd';' -) || true
    if [ "$out" = "$3" ]; then
        echo "ok   $1 $2: ${3:-(nothing)}"
    else
        echo "FAIL $1 $2: got '${out}', want '$3'"
        fails=$((fails+1))
    fi
}

run() {
    sh=$1
    rm -rf -- "${T:?}"/proc "${T:?}"/sys
    # sda: the booted stick; sdb: another USB disk (e.g. JetKVM media)
    disk sda $LAYOUT
    disk sdb EFI data

    echo "-- $sh: USB boot, slot A"
    dt 4 2
    check "$sh" /dev/sda1 "RPI_ONBOOTDEV=1"
    check "$sh" /dev/sda2 "RPI_ONBOOTDEV=1;PIPANEL_SLOT=disk/by-slot/active/boot"
    check "$sh" /dev/sda3 "RPI_ONBOOTDEV=1;PIPANEL_SLOT=disk/by-slot/other/boot"
    check "$sh" /dev/sda4 "RPI_ONBOOTDEV=1;PIPANEL_SLOT=disk/by-slot/active/system"
    check "$sh" /dev/sda5 "RPI_ONBOOTDEV=1;PIPANEL_SLOT=disk/by-slot/other/system"
    check "$sh" /dev/sda6 "RPI_ONBOOTDEV=1"
    check "$sh" /dev/sdb1 ""
    check "$sh" /dev/sdb2 ""

    echo "-- $sh: USB boot, slot B (tryboot)"
    dt 4 3
    check "$sh" /dev/sda3 "RPI_ONBOOTDEV=1;PIPANEL_SLOT=disk/by-slot/active/boot"
    check "$sh" /dev/sda4 "RPI_ONBOOTDEV=1;PIPANEL_SLOT=disk/by-slot/other/system"
    check "$sh" /dev/sda5 "RPI_ONBOOTDEV=1;PIPANEL_SLOT=disk/by-slot/active/system"

    echo "-- $sh: BCM-USB-MSD (mode 5)"
    dt 5 2
    check "$sh" /dev/sda4 "RPI_ONBOOTDEV=1;PIPANEL_SLOT=disk/by-slot/active/system"

    echo "-- $sh: SD and NVMe boots leave USB disks alone"
    dt 1 2
    check "$sh" /dev/sda4 ""
    check "$sh" /dev/sda6 ""
    dt 6 2
    check "$sh" /dev/sda2 ""

    echo "-- $sh: USB boot, partition number that isn't a boot slot"
    dt 4 6
    check "$sh" /dev/sda6 ""

    echo "-- $sh: not sd*, missing partition"
    dt 4 2
    check "$sh" /dev/nvme0n1p2 ""
    check "$sh" /dev/sda9 ""

    echo "-- $sh: a disk without bootconfig isn't the boot disk"
    rm -rf -- "${T:?}"/sys
    disk sda boot_a boot_b system_a system_b
    check "$sh" /dev/sda1 ""
}

run sh
if command -v bash >/dev/null 2>&1; then
    run bash
fi
if command -v busybox >/dev/null 2>&1; then
    run "busybox sh"
fi

if [ "$fails" -ne 0 ]; then
    echo "$fails failed"
    exit 1
fi
echo "all passed"
