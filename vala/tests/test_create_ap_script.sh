#!/usr/bin/env bash

set -eu

script=$1

bash -n "$script"
help_output=$(bash "$script" --help)
option_parse_output=$(
    bash "$script" \
        --ready-file /tmp/hynm-test.ready \
        --passphrase-file /tmp/hynm-test.passphrase \
        --pidfile-fd 3 \
        --logfile-fd 4 \
        --ready-fd 5 \
        --help
)

grep -q -- '--passphrase-file <file>' <<<"$help_output"
grep -q -- '--ready-file <file>' <<<"$help_output"
grep -q -- '--passphrase-file <file>' <<<"$option_parse_output"
grep -q 'DNSMASQ_READY' "$script"
grep -q "grep -q 'type AP'" "$script"
grep -q "printf 'ready" "$script"

# create_ap must surface critical failures: pipefail plus `|| die` on system-mutating commands.
grep -q 'set -o pipefail' "$script"
# shellcheck disable=SC2016
grep -q '"$COMMON_CONFDIR" || die' "$script"
grep -q 'bridge-nf-call-iptables || die' "$script"
grep -q 'forward_delay || die' "$script"

# Root runtime/lock paths must live in root-owned /run/hypr-create-ap, never /tmp.
grep -q '^RUN_DIR="/run/hypr-create-ap"$' "$script"
if grep -q '/tmp/hypr-create-ap' "$script"; then
    echo "FAIL: hypr-create-ap still uses predictable /tmp/hypr-create-ap paths" >&2
    exit 1
fi

# has_running_instance must unlock its mutex on the not-found exit path.
has_running_body=$(sed -n '/^has_running_instance() {/,/^}/p' "$script")
if [[ $(grep -c 'mutex_lock' <<<"$has_running_body") -ne 1 ]] \
    || [[ $(grep -c 'mutex_unlock' <<<"$has_running_body") -ne 2 ]]; then
    echo "FAIL: has_running_instance has imbalanced mutex_lock/mutex_unlock" >&2
    exit 1
fi

# hostapd config-injection guards (C2): the SSID must be written hex-encoded
# via ssid2= (so a newline/control char can never break out of the value) and
# the raw, injectable `ssid=${SSID}` line must be gone; the passphrase must be
# validated to printable ASCII before it is written as wpa_passphrase=.
# shellcheck disable=SC2016
grep -q '^ssid2=${SSID_HEX}$' "$script"
# shellcheck disable=SC2016
if grep -q '^ssid=${SSID}$' "$script"; then
    echo "FAIL: hostapd.conf still writes raw ssid=\${SSID} (injection)" >&2
    exit 1
fi
# shellcheck disable=SC2016
grep -q 'SSID_HEX=$(ssid_to_hex' "$script"
# shellcheck disable=SC2016
grep -q 'is_printable_ascii "\$PASSPHRASE"' "$script"
grep -q 'non-printable or control characters' "$script"

# Behavioural checks: ssid_to_hex is byte-accurate and never emits a newline,
# and is_printable_ascii rejects control chars but accepts normal input.
tmpf=$(mktemp)
trap 'rm -f "$tmpf"' EXIT
sed -n '/^ssid_to_hex() {/,/^}/p; /^is_printable_ascii() {/,/^}/p; /^reject_control_chars() {/,/^}/p; /^is_valid_upstream_dns_ip() {/,/^}/p; /^resolve_upstream_dns_servers() {/,/^}/p' "$script" > "$tmpf"
LC_ALL=C bash -c '
    source "$1"
    [ "$(ssid_to_hex Test)" = 54657374 ] || { echo "FAIL ssid_to_hex" >&2; exit 1; }
    hex=$(ssid_to_hex "a
b"); [ "$hex" = 610a62 ] || { echo "FAIL ssid_to_hex newline -> [$hex]" >&2; exit 1; }
    is_printable_ascii "Hello 123!" || { echo "FAIL printable accept" >&2; exit 1; }
    if is_printable_ascii "a
b"; then echo "FAIL newline accept" >&2; exit 1; fi
    reject_control_chars "/var/log/dnsmasq.log" "DNS logfile"
    if (reject_control_chars $'\''/dev/null\ndhcp-script=/tmp/pwn.sh'\'' "DNS logfile" 2>/dev/null); then
        echo "FAIL reject_control_chars accepted newline injection" >&2
        exit 1
    fi

    # Upstream DNS validation and uplink resolution tests
    is_valid_upstream_dns_ip "192.168.1.1" || { echo "FAIL valid IPv4" >&2; exit 1; }
    is_valid_upstream_dns_ip "2001:4860:4860::8888" || { echo "FAIL valid IPv6" >&2; exit 1; }
    ! is_valid_upstream_dns_ip "127.0.0.53" || { echo "FAIL reject loopback IPv4" >&2; exit 1; }
    ! is_valid_upstream_dns_ip "::1" || { echo "FAIL reject loopback IPv6" >&2; exit 1; }
    ! is_valid_upstream_dns_ip "fe80::1" || { echo "FAIL reject link-local IPv6" >&2; exit 1; }
    ! is_valid_upstream_dns_ip "999.1.1.1" || { echo "FAIL reject invalid octet" >&2; exit 1; }
    ! is_valid_upstream_dns_ip $'\''1.1.1.1\ndhcp-script=/tmp/x'\'' || { echo "FAIL reject newline" >&2; exit 1; }

    # Mock resolvectl with DoT suffix, duplicates, and loopback filtering
    resolvectl() {
        if [[ "$1" == "dns" && "$2" == "wlo1" ]]; then
            echo "Link 3 (wlo1): 127.0.0.53 192.168.1.1 8.8.8.8#dns.google 192.168.1.1 fe80::1%wlo1 2001:4860:4860::8888"
        fi
    }
    out=$(resolve_upstream_dns_servers "wlo1")
    expected=$(printf "192.168.1.1\n8.8.8.8\n2001:4860:4860::8888")
    [ "$out" = "$expected" ] || { echo "FAIL resolve_upstream_dns_servers resolvectl: [$out]" >&2; exit 1; }

    # Mock nmcli fallback when resolvectl returns no per-link DNS
    resolvectl() {
        if [[ "$1" == "dns" ]]; then
            echo "Link 3 (wlo1):"
        fi
    }
    nmcli() {
        printf "IP4.DNS[1]:192.168.1.1\nIP4.DNS[2]:1.1.1.1\nIP6.DNS[1]:2606:4700:4700::1111\n"
    }
    out=$(resolve_upstream_dns_servers "wlo1")
    expected=$(printf "192.168.1.1\n1.1.1.1\n2606:4700:4700::1111")
    [ "$out" = "$expected" ] || { echo "FAIL resolve_upstream_dns_servers nmcli: [$out]" >&2; exit 1; }
' _ "$tmpf"
