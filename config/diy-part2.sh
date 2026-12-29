#!/usr/bin/env bash
set -euo pipefail

openwrt_ip="${1:-192.168.1.1}"
use_ccache="${2:-true}"
include_tailscale="${3:-true}"
openwrt_branch="${4:-main}"

for bool_arg in "${use_ccache}" "${include_tailscale}"; do
    if [[ "${bool_arg}" != "true" && "${bool_arg}" != "false" ]]; then
        echo "Invalid boolean argument: ${bool_arg} (expected true or false)" >&2
        exit 2
    fi
done

[[ -f .config ]] || {
    echo "Missing .config in ${PWD}" >&2
    exit 1
}

set_config() {
    local sym="$1"
    local line="$2"
    local sym_re="${sym//./\\.}"
    sed -i "/^${sym_re}=/d;/^# ${sym_re} is not set$/d" .config
    printf '%s\n' "${line}" >>.config
}

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
amlogic_ref="${AMLOGIC_REF:-27eb5fe501e1607b7725aa6ffe38fb9597a92b1f}"

# Override default LAN IP when a valid non-default IPv4 address is passed
default_ip="192.168.1.1"
"${script_dir}/validate-inputs.sh" "${openwrt_ip}"
if [[ "${openwrt_ip}" != "${default_ip}" ]]; then
    echo "Modify default IP address to: ${openwrt_ip}"
    for cfg_gen in package/base-files/*/bin/config_generate; do
        [[ -f "${cfg_gen}" ]] || continue
        sed -i "/lan) ipad=\${ipaddr:-/s/\${ipaddr:-\"[^\"]*\"}/\${ipaddr:-\"${openwrt_ip}\"}/" "${cfg_gen}"
    done
    grep -rqF "ipaddr:-\"${openwrt_ip}\"" package/base-files/*/bin/config_generate || {
        echo "Failed to update default LAN IP in config_generate (upstream format changed)." >&2
        exit 1
    }
fi

# Append OpenWrt source metadata to /etc/openwrt_release (leave root password empty until first login)
release_file="package/base-files/files/etc/openwrt_release"
[[ -f "${release_file}" ]] || {
    echo "Missing ${release_file}" >&2
    exit 1
}
grep -q "^DISTRIB_REVISION='" "${release_file}" || {
    echo "Missing DISTRIB_REVISION entry in ${release_file} (upstream format changed)." >&2
    exit 1
}
sed -i "s|DISTRIB_REVISION='.*'|DISTRIB_REVISION='R$(date +%Y.%m.%d)'|g" "${release_file}"
{
    echo "DISTRIB_SOURCEREPO='github.com/openwrt/openwrt'"
    echo "DISTRIB_SOURCECODE='openwrt'"
    echo "DISTRIB_SOURCEBRANCH='${openwrt_branch}'"
} >>"${release_file}"

# Toggle ccache
if [[ "${use_ccache}" == "true" ]]; then
    set_config "CONFIG_DEVEL" "CONFIG_DEVEL=y"
    set_config "CONFIG_CCACHE" "CONFIG_CCACHE=y"
    # Literal Make variable $(TOPDIR) must not expand in bash.
    # shellcheck disable=SC2016
    set_config "CONFIG_CCACHE_DIR" 'CONFIG_CCACHE_DIR="$(TOPDIR)/.ccache"'
else
    set_config "CONFIG_DEVEL" "# CONFIG_DEVEL is not set"
    set_config "CONFIG_CCACHE" "# CONFIG_CCACHE is not set"
    set_config "CONFIG_CCACHE_DIR" 'CONFIG_CCACHE_DIR=""'
fi

# Toggle Tailscale (LuCI app is available on main and openwrt-25.12, not 24.10)
if [[ "${include_tailscale}" == "true" ]]; then
    set_config "CONFIG_PACKAGE_tailscale" "CONFIG_PACKAGE_tailscale=y"
    if [[ -d feeds/luci/applications/luci-app-tailscale-community ]]; then
        set_config "CONFIG_PACKAGE_luci-app-tailscale-community" "CONFIG_PACKAGE_luci-app-tailscale-community=y"
    else
        echo "WARNING: luci-app-tailscale-community not found in feeds/luci; enabling tailscale CLI only." >&2
        set_config "CONFIG_PACKAGE_luci-app-tailscale-community" "# CONFIG_PACKAGE_luci-app-tailscale-community is not set"
    fi
else
    set_config "CONFIG_PACKAGE_tailscale" "# CONFIG_PACKAGE_tailscale is not set"
    set_config "CONFIG_PACKAGE_luci-app-tailscale-community" "# CONFIG_PACKAGE_luci-app-tailscale-community is not set"
fi

# Add ophub/luci-app-amlogic (JavaScript version, pinned commit SHA)
rm -rf package/luci-app-amlogic
mkdir -p package/luci-app-amlogic
git -C package/luci-app-amlogic init -q
git -C package/luci-app-amlogic remote add origin https://github.com/ophub/luci-app-amlogic.git
git -C package/luci-app-amlogic fetch -q --depth=1 origin "${amlogic_ref}"
git -C package/luci-app-amlogic checkout -q --detach FETCH_HEAD
