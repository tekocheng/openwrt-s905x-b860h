#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 1 || $# -gt 2 ]]; then
    echo "Usage: $0 <openwrt_ip> [boot_mib/rootfs_mib]" >&2
    exit 2
fi

openwrt_ip="$1"
openwrt_size="${2:-}"

octet='(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])'
ip_regex="^${octet}\.${octet}\.${octet}\.${octet}$"
if [[ ! "${openwrt_ip}" =~ ${ip_regex} || "${openwrt_ip}" == "0.0.0.0" || "${openwrt_ip}" == "255.255.255.255" ]]; then
    echo "Invalid IPv4 address: ${openwrt_ip}" >&2
    exit 2
fi

if [[ -n "${openwrt_size}" ]]; then
    if [[ ! "${openwrt_size}" =~ ^([1-9][0-9]*)/([1-9][0-9]*)$ ]]; then
        echo "Invalid openwrt_size: ${openwrt_size} (expected boot/rootfs MiB without leading zeros, e.g. 384/1536)" >&2
        exit 2
    fi
    boot_mib="${BASH_REMATCH[1]}"
    rootfs_mib="${BASH_REMATCH[2]}"
    if (( 10#${boot_mib} < 64 || 10#${rootfs_mib} < 256 )); then
        echo "Invalid openwrt_size: ${openwrt_size} (minimum 64/256 MiB)" >&2
        exit 2
    fi
fi
