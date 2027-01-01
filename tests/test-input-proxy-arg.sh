#!/bin/bash
# Check how input-proxy-arg output is seen by systemd, like the
# qubes-input-sender-*@.service units use it:
#
#   EnvironmentFile=...
#   ExecStart=/usr/bin/qubes-input-sender qubes.InputKeyboard${QREXEC_ARG} ...
#
# Needs root, unshare and a running systemd.
# Usage: tests/test-input-proxy-arg.sh [path-to-input-proxy-arg]

set -u

script="$(realpath "${1:-$(dirname "$0")/../qubes-rpc/input-proxy-arg}")"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
failed=0

# run_case NAME PHYS PRODUCT UNIQ EXPECTED_ARGV
# UNIQ is printed with %b, so \r can be used in it.
run_case() {
    local name="$1" phys="$2" product="$3" uniq="$4" expected="$5"
    local uevent="$tmp/sysfs/event99/device/uevent" got

    mkdir -p "${uevent%/*}" "$tmp/env"
    {
        printf 'PRODUCT=%s\n' "$product"
        printf 'PHYS="%s"\n' "$phys"
        [ -n "$uniq" ] && printf 'UNIQ="%b"\n' "$uniq"
        printf 'NAME="test"\n'
    } > "$uevent"

    # input-proxy-arg reads /sys/class/input, show it the test device
    unshare -m bash -c "mount --bind '$tmp/sysfs' /sys/class/input &&
        exec bash '$script' /dev/input/event99 '$tmp/env/event99'" || {
        echo "FAIL $name: input-proxy-arg failed"
        failed=1
        return
    }

    # shellcheck disable=SC2016 # systemd, not the shell, expands these
    got="$(systemd-run --wait --pipe --quiet \
        -p Environment=TARGET_DOMAIN=dom0 \
        -p "EnvironmentFile=$tmp/env/event99" \
        /usr/bin/printf '%s\n' 'qubes.InputKeyboard${QREXEC_ARG}' \
        /dev/input/event99 '$TARGET_DOMAIN')"
    got="${got//$'\n'/ }"
    if [ "$got" = "$expected" ]; then
        echo "ok   $name: $got"
    else
        echo "FAIL $name:"
        echo "  expected: $expected"
        echo "  got:      $got"
        failed=1
    fi
}

dev=/dev/input/event99
phys='usb-0000:00:14.0-2/input0'
product='3/dead/beef/111'
port=usb-0000_00_14.0-2
prod=3-dead-beef-111

# normal values must give the same argument as before the sanitizing
run_case normal "$phys" "$product" '' \
    "qubes.InputKeyboard+$port+$prod $dev dom0"
run_case serial-mac "$phys" 3/46a/c077/111 'AA:BB:CC:DD:EE:FF' \
    "qubes.InputKeyboard+$port+3-46a-c077-111+AA_BB_CC_DD_EE_FF $dev dom0"
run_case serial-dash-dot "$phys" 3/46a/c077/111 'ABC-123.4' \
    "qubes.InputKeyboard+$port+3-46a-c077-111+ABC-123.4 $dev dom0"

# a serial with CR must not start a new line in the EnvironmentFile
run_case cr-qrexec-arg "$phys" "$product" \
    's1\rQREXEC_ARG=+usb-1-1+3-46a-c077-111+GOOD' \
    "qubes.InputKeyboard+$port+$prod+s1_QREXEC_ARG__usb-1-1_3-46a-c077-111_GOOD $dev dom0"
run_case cr-empty-qrexec-arg "$phys" "$product" 's1\rQREXEC_ARG=' \
    "qubes.InputKeyboard+$port+$prod+s1_QREXEC_ARG_ $dev dom0"
run_case cr-target-domain "$phys" "$product" 's1\rTARGET_DOMAIN=sys-gui' \
    "qubes.InputKeyboard+$port+$prod+s1_TARGET_DOMAIN_sys-gui $dev dom0"

exit "$failed"
