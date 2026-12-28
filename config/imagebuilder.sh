#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 1 ]]; then
    echo "Usage: $0 <openwrt:version|openwrt:snapshot> [include_tailscale:true|false]" >&2
    exit 2
fi

target_spec="$1"
include_tailscale="${2:-true}"

if [[ ! "${target_spec}" =~ ^openwrt:(snapshot|[0-9]+\.[0-9]+\.[0-9]+)$ ]]; then
    echo "Invalid target spec: ${target_spec} (expected openwrt:25.12.7, openwrt:24.10.8, or openwrt:snapshot)" >&2
    exit 2
fi
if [[ "${include_tailscale}" != "true" && "${include_tailscale}" != "false" ]]; then
    echo "Invalid include_tailscale value: ${include_tailscale} (expected true or false)" >&2
    exit 2
fi

op_source="${target_spec%:*}"
op_branch="${target_spec#*:}"

make_path="${PWD}"
imagebuilder_path="${make_path}/imagebuilder"
output_path="${make_path}/output"
tmp_path="${imagebuilder_path}/tmp"
unpack_path="${tmp_path}/unpacked_rootfs"

if [[ "${op_branch}" == "snapshot" ]]; then
    download_file="https://downloads.openwrt.org/snapshots/targets/armsr/armv8/openwrt-imagebuilder-armsr-armv8.Linux-x86_64.tar.zst"
else
    download_file="https://downloads.openwrt.org/releases/${op_branch}/targets/armsr/armv8/openwrt-imagebuilder-${op_branch}-armsr-armv8.Linux-x86_64.tar.zst"
fi

echo "Downloading OpenWrt ImageBuilder: ${download_file}"
rm -rf "${imagebuilder_path}" "${output_path}"
curl -fsSL -o imagebuilder.tar.zst "${download_file}"
tar -I zstd -xf imagebuilder.tar.zst -C .
rm -f imagebuilder.tar.zst
mv -f ./*-imagebuilder-* "${imagebuilder_path}"

cd "${imagebuilder_path}"
[[ -s .config ]] || {
    echo "Missing .config inside ImageBuilder archive" >&2
    exit 1
}

# Build only rootfs.tar.gz for packaging by ophub/amlogic-s9xxx-openwrt
sed -i \
    -e "s|CONFIG_TARGET_ROOTFS_CPIOGZ=.*|# CONFIG_TARGET_ROOTFS_CPIOGZ is not set|g" \
    -e "s|CONFIG_TARGET_ROOTFS_EXT4FS=.*|# CONFIG_TARGET_ROOTFS_EXT4FS is not set|g" \
    -e "s|CONFIG_TARGET_ROOTFS_SQUASHFS=.*|# CONFIG_TARGET_ROOTFS_SQUASHFS is not set|g" \
    -e "s|CONFIG_TARGET_IMAGES_GZIP=.*|# CONFIG_TARGET_IMAGES_GZIP is not set|g" \
    .config

# Download latest ophub/luci-app-amlogic JS release matching APK or OPKG
mkdir -p packages
pkg_ext="ipk"
is_apk=false
if grep -q "^CONFIG_USE_APK=y$" .config; then
    pkg_ext="apk"
    is_apk=true
fi

curl_args=(-fsSL -H "Accept: application/vnd.github+json")
[[ -n "${GITHUB_TOKEN:-}" ]] && curl_args+=(-H "Authorization: Bearer ${GITHUB_TOKEN}")

amlogic_url="$(
    curl "${curl_args[@]}" "https://api.github.com/repos/ophub/luci-app-amlogic/releases" |
        jq -r --arg ext ".${pkg_ext}" '
            [.[] | select(.tag_name | endswith("-js"))][0].assets[]?.browser_download_url
            | select(test("/luci-app-amlogic[^/]*\\" + $ext + "$"))
        ' | head -n 1
)"
[[ -n "${amlogic_url}" ]] || {
    echo "Failed to locate luci-app-amlogic (*${pkg_ext}) in ophub/luci-app-amlogic -js releases." >&2
    exit 1
}

echo "Downloading ${amlogic_url}"
(
    cd packages
    curl -fsSOJL "${amlogic_url}"
    if [[ "${is_apk}" == "true" ]]; then
        shopt -s nullglob
        # OpenWrt APK ImageBuilder requires '~' before a 7-char commit hash instead of '.'
        for file in *.apk; do
            new_file="$(printf '%s\n' "${file}" | sed -E 's/\.([a-f0-9]{7}\.apk)/~\1/')"
            if [[ "${file}" != "${new_file}" ]]; then
                mv -f "${file}" "${new_file}"
            fi
        done
    fi
)

# Lean B860H package set (English only; no docker/ddns/frp/samba4/qosify)
packages=(
    acpid attr base-files bash bc blkid block-mount blockd bsdtar btrfs-progs busybox bzip2
    cgi-io chattr comgt comgt-ncm coremark coreutils coreutils-base64 coreutils-nohup
    coreutils-truncate curl dosfstools dumpe2fs e2freefrag e2fsprogs ethtool exfat-mkfs
    f2fs-tools f2fsck fdisk gawk getopt gzip hostapd-common iconv irqbalance iw iwinfo jq
    jshn kmod-brcmfmac kmod-brcmutil kmod-cfg80211 kmod-mac80211 kmod-zram libjson-script
    liblucihttp liblucihttp-lua losetup lsattr lsblk lscpu mkf2fs mount-utils
    openssh-sftp-server openssl-util parted perl-http-date perlbase-file perlbase-getopt
    perlbase-time perlbase-utf8 pigz ppp ppp-mod-pppoe pv rename resize2fs sqm-scripts tar
    ttyd tune2fs uclient-fetch uhttpd uhttpd-mod-ubus unzip uqmi usb-modeswitch uuidgen
    wget-ssl whereis which wpad-mesh-openssl wwan xfs-fsck xfs-mkfs xz xz-utils ziptool
    zoneinfo-asia zoneinfo-core zram-swap zstd
    luci luci-base luci-compat luci-lib-base luci-lib-ip luci-lib-ipkg luci-lib-jsonc
    luci-lib-nixio luci-mod-admin-full luci-mod-network luci-mod-status luci-mod-system
    luci-proto-3g luci-proto-ipip luci-proto-ipv6 luci-proto-ncm luci-proto-openconnect
    luci-proto-ppp luci-proto-qmi luci-proto-relay
    luci-app-amlogic luci-app-irqbalance luci-app-sqm
)

if [[ "${is_apk}" == "false" ]]; then
    packages+=(perlbase-unicode)
fi

if [[ "${include_tailscale}" == "true" ]]; then
    packages+=(tailscale)
    if [[ "${op_branch}" == 24.10.* ]]; then
        echo "WARNING: luci-app-tailscale-community is not in OpenWrt 24.10 official feeds; installing tailscale CLI only." >&2
    else
        packages+=(luci-app-tailscale-community)
    fi
fi

make image PROFILE="" PACKAGES="${packages[*]}"

original_archive="$(find bin/targets -maxdepth 3 -name '*rootfs.tar.gz' | head -n 1)"
[[ -f "${original_archive}" ]] || {
    echo "No *rootfs.tar.gz archive produced by ImageBuilder." >&2
    exit 1
}

original_filename="$(basename "${original_archive}")"
mkdir -p "${unpack_path}" "${output_path}"
tar -xzpf "${original_archive}" -C "${unpack_path}"

release_file="${unpack_path}/etc/openwrt_release"
[[ -f "${release_file}" ]] || {
    echo "Missing ${release_file}" >&2
    exit 1
}
{
    echo "DISTRIB_SOURCEREPO='github.com/${op_source}/${op_source}'"
    echo "DISTRIB_SOURCECODE='${op_source}'"
    echo "DISTRIB_SOURCEBRANCH='${op_branch}'"
} >>"${release_file}"

# Repack with uid/gid 0 so rpcd keeps /etc/init.d scripts visible in LuCI Startup
(cd "${unpack_path}" && tar --numeric-owner --owner=0 --group=0 -czpf "${tmp_path}/${original_filename}" ./)
mv -f "${tmp_path}/${original_filename}" "${output_path}/"
cp -f .config "${output_path}/config" || true

cd "${make_path}"
rm -rf "${imagebuilder_path}"
ls -lh "${output_path}"
