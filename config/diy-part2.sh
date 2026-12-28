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

# Override default LAN IP when a valid non-default IPv4 address is passed
default_ip="192.168.1.1"
ip_regex="^((25[0-5]|2[0-4][0-9]|[01]?[0-9][0-9]?)\.){3}(25[0-5]|2[0-4][0-9]|[01]?[0-9][0-9]?)$"
if [[ -n "${openwrt_ip}" && "${openwrt_ip}" != "${default_ip}" ]]; then
    if [[ "${openwrt_ip}" =~ ${ip_regex} ]]; then
        echo "Modify default IP address to: ${openwrt_ip}"
        sed -i "/lan) ipad=\${ipaddr:-/s/\${ipaddr:-\"[^\"]*\"}/\${ipaddr:-\"${openwrt_ip}\"}/" package/base-files/*/bin/config_generate
    else
        echo "Invalid IPv4 address: ${openwrt_ip}" >&2
        exit 2
    fi
fi

# Set default root password to 'password'
sed -i 's/root:::0:99999:7:::/root:$1$V4UetPzk$CYXluq4wUazHjmCDBCqXF.::0:99999:7:::/g' package/base-files/files/etc/shadow

# Append OpenWrt source metadata to /etc/openwrt_release
release_file="package/base-files/files/etc/openwrt_release"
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

# Add ophub/luci-app-amlogic (JavaScript version)
rm -rf package/luci-app-amlogic
git clone --depth=1 -b main https://github.com/ophub/luci-app-amlogic.git package/luci-app-amlogic
