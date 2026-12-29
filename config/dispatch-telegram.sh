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

dispatch_token="$(trim_ws "${TELEGRAM_DISPATCH_TOKEN:-}")"
if [[ -z "${dispatch_token}" || "${dispatch_token}" == REPLACE_WITH_* ]]; then
    echo "::notice::Telegram alert dispatch skipped (TELEGRAM_DISPATCH_TOKEN not configured)."
    exit 0
fi

# Prevent trimmed token values from appearing in runner logs.
echo "::add-mask::${dispatch_token}"

tg_repo="$(trim_ws "${TELEGRAM_REPO:-tekocheng/telegram-artifact}")"
tg_ref="$(trim_ws "${TELEGRAM_REF:-main}")"
tg_workflow="$(trim_ws "${TELEGRAM_WORKFLOW:-notify-openwrt.yml}")"
api_url="$(trim_ws "${GITHUB_API_URL:-https://api.github.com}")"
api_url="${api_url%/}"

if [[ ! "${tg_repo}" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]]; then
    echo "::warning::Invalid TELEGRAM_REPO: ${tg_repo}"
    exit 1
fi

build_status="${BUILD_STATUS:-unknown}"
packaged_status="${PACKAGED_STATUS:-}"
upload_outcome="${UPLOAD_OUTCOME:-}"
release_tag="${RELEASE_TAG:-}"

dispatch_status="${build_status}"
dispatch_tag=""
if [[ "${build_status}" == "success" ]]; then
    if [[ "${upload_outcome}" == "success" && -n "${release_tag}" ]]; then
        dispatch_status="success"
        dispatch_tag="${release_tag}"
    else
        dispatch_status="success (upload ${upload_outcome:-skipped}"
        if [[ -n "${packaged_status}" && "${packaged_status}" != "success" ]]; then
            dispatch_status+=", package ${packaged_status}"
        fi
        dispatch_status+=")"
    fi
fi

payload="$(
    jq -n \
        --arg ref "${tg_ref}" \
        --arg build_type "${BUILD_TYPE:-Source Build}" \
        --arg board "${OPENWRT_BOARD:-s905x-b860h}" \
        --arg target "${BUILD_TARGET:-unknown}" \
        --arg kernel "${OPENWRT_KERNEL:-unknown}" \
        --arg include_tailscale "${INCLUDE_TAILSCALE:-unknown}" \
        --arg status "${dispatch_status}" \
        --arg release_tag "${dispatch_tag}" \
        --arg repo "${GITHUB_REPOSITORY:-}" \
        --arg run_id "${GITHUB_RUN_ID:-}" \
        '{
            ref: $ref,
            inputs: {
                build_type: $build_type,
                board: $board,
                target: $target,
                kernel: $kernel,
                include_tailscale: $include_tailscale,
                status: $status,
                release_tag: $release_tag,
                repo: $repo,
                run_id: $run_id
            }
        }'
)"

resp_file="$(mktemp "${TMPDIR:-/tmp}/tg-dispatch-resp.XXXXXX")"
err_file="$(mktemp "${TMPDIR:-/tmp}/tg-dispatch-err.XXXXXX")"
trap 'rm -f "${resp_file}" "${err_file}"' EXIT

http_code="$(
    curl -sS --connect-timeout 10 --max-time 20 \
        -X POST \
        -o "${resp_file}" \
        -w '%{http_code}' \
        -H "Accept: application/vnd.github+json" \
        -H "Authorization: Bearer ${dispatch_token}" \
        -H "X-GitHub-Api-Version: 2022-11-28" \
        -H "Content-Type: application/json" \
        --data-binary "${payload}" \
        "${api_url}/repos/${tg_repo}/actions/workflows/${tg_workflow}/dispatches" \
        2>"${err_file}" || true
)"
[[ -z "${http_code}" ]] && http_code="000"

if [[ "${http_code}" == "204" ]]; then
    echo "Dispatched ${tg_workflow} on ${tg_repo}@${tg_ref} (${dispatch_status})."
    exit 0
fi

err_detail=""
if [[ -s "${resp_file}" ]]; then
    err_detail="$(head -c 240 "${resp_file}" | tr -d '\r\n')"
elif [[ -s "${err_file}" ]]; then
    err_detail="$(head -c 240 "${err_file}" | tr -d '\r\n')"
fi
err_detail="${err_detail//"${dispatch_token}"/***}"

echo "::warning::Telegram alert dispatch failed (HTTP ${http_code})${err_detail:+: ${err_detail}}"
exit 1
