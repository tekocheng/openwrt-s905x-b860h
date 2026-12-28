#!/usr/bin/env bash
set -euo pipefail

trim_ws() {
    local s="$1"
    s="${s//$'\r'/}"
    s="${s//$'\n'/}"
    s="${s#"${s%%[![:space:]]*}"}"
    s="${s%"${s##*[![:space:]]}"}"
    printf '%s' "$s"
}

html_escape() {
    printf '%s' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' -e 's/"/\&quot;/g'
}

bot_token="$(trim_ws "${TELEGRAM_BOT_TOKEN:-}")"
chat_id="$(trim_ws "${TELEGRAM_CHAT_ID:-}")"

if [[ -z "${bot_token}" || -z "${chat_id}" || "${bot_token}" == REPLACE_WITH_* || "${chat_id}" == REPLACE_WITH_* ]]; then
    echo "::notice::Telegram notification skipped (TELEGRAM_BOT_TOKEN / TELEGRAM_CHAT_ID not configured)."
    exit 0
fi

# Prevent trimmed token values from appearing in runner logs.
echo "::add-mask::${bot_token}"

build_type="${BUILD_TYPE:-OpenWrt Build}"
build_target="${BUILD_TARGET:-unknown}"
openwrt_board="${OPENWRT_BOARD:-s905x-b860h}"
openwrt_kernel="${OPENWRT_KERNEL:-unknown}"
include_tailscale="${INCLUDE_TAILSCALE:-unknown}"
build_status="${BUILD_STATUS:-unknown}"
packaged_status="${PACKAGED_STATUS:-}"
upload_outcome="${UPLOAD_OUTCOME:-}"
release_tag="${RELEASE_TAG:-}"
repo="${GITHUB_REPOSITORY:-}"
run_id="${GITHUB_RUN_ID:-}"
server_url="${GITHUB_SERVER_URL:-https://github.com}"
server_url="${server_url%/}"
api_base="${TELEGRAM_API_BASE:-https://api.telegram.org}"
api_base="${api_base%/}"

case "${build_status}" in
    success)
        if [[ "${upload_outcome}" == "success" && -n "${release_tag}" && -n "${repo}" ]]; then
            status_label="SUCCESS"
        else
            status_label="SUCCESS (upload ${upload_outcome:-skipped})"
        fi
        ;;
    cancelled)
        status_label="CANCELLED"
        ;;
    failure)
        status_label="FAILED"
        ;;
    *)
        status_label="${build_status^^}"
        ;;
esac

lines=(
    "<b>OpenWrt Build: $(html_escape "${status_label}")</b>"
    "Type: <code>$(html_escape "${build_type}")</code>"
    "Board: <code>$(html_escape "${openwrt_board}")</code>"
    "Target: <code>$(html_escape "${build_target}")</code>"
    "Kernel: <code>$(html_escape "${openwrt_kernel}")</code>"
    "Tailscale: <code>$(html_escape "${include_tailscale}")</code>"
)

if [[ -n "${packaged_status}" && "${packaged_status}" != "success" ]]; then
    lines+=("Package: <code>$(html_escape "${packaged_status}")</code>")
fi

if [[ -n "${repo}" ]]; then
    lines+=("Repo: <code>$(html_escape "${repo}")</code>")
fi

if [[ "${build_status}" == "success" && "${upload_outcome}" == "success" && -n "${release_tag}" && -n "${repo}" ]]; then
    release_url="${server_url}/${repo}/releases/tag/${release_tag}"
    lines+=("Release: <a href=\"$(html_escape "${release_url}")\">$(html_escape "${release_tag}")</a>")
fi

if [[ -n "${repo}" && -n "${run_id}" ]]; then
    run_url="${server_url}/${repo}/actions/runs/${run_id}"
    lines+=("Logs: <a href=\"$(html_escape "${run_url}")\">Run #$(html_escape "${run_id}")</a>")
fi

message="$(printf '%s\n' "${lines[@]}")"
message="${message%$'\n'}"

resp_file="$(mktemp "${TMPDIR:-/tmp}/telegram-resp.XXXXXX")"
err_file="$(mktemp "${TMPDIR:-/tmp}/telegram-err.XXXXXX")"
trap 'rm -f "${resp_file}" "${err_file}"' EXIT

http_code="$(
    curl -sS --connect-timeout 10 --max-time 20 \
        -o "${resp_file}" \
        -w '%{http_code}' \
        --data-urlencode "chat_id=${chat_id}" \
        --data-urlencode "text=${message}" \
        -d "parse_mode=HTML" \
        -d "disable_web_page_preview=true" \
        "${api_base}/bot${bot_token}/sendMessage" 2>"${err_file}" || true
)"
[[ -z "${http_code}" ]] && http_code="000"

ok=false
if [[ "${http_code}" == "200" ]]; then
    if command -v jq >/dev/null 2>&1; then
        if jq -e '.ok == true' "${resp_file}" >/dev/null 2>&1; then
            ok=true
        fi
    elif tr -d '[:space:]' < "${resp_file}" | grep -qE '^\{"ok":true[,}]'; then
        ok=true
    fi
fi

if [[ "${ok}" == "true" ]]; then
    echo "Telegram notification sent (${status_label})."
    exit 0
fi

err_detail=""
if [[ -s "${resp_file}" ]]; then
    if command -v jq >/dev/null 2>&1; then
        err_detail="$(jq -r '.description // empty' "${resp_file}" 2>/dev/null || true)"
    fi
    if [[ -z "${err_detail}" ]]; then
        err_detail="$(head -c 200 "${resp_file}" | tr -d '\r\n')"
    fi
elif [[ -s "${err_file}" ]]; then
    err_detail="$(head -c 200 "${err_file}" | tr -d '\r\n')"
fi

# Strip bot token if curl included the URL in an error message.
err_detail="${err_detail//"${bot_token}"/***}"

echo "::warning::Telegram notification failed (HTTP ${http_code})${err_detail:+: ${err_detail}}"
exit 1
