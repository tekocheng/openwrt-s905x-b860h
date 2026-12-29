# openwrt-s905x-b860h

Builds official OpenWrt for the Amlogic S905X B860H (`s905x-b860h`) and packages it with `ophub/amlogic-s9xxx-openwrt@main` and `ophub/kernel` (`stable`). Both workflows use the built-in `GITHUB_TOKEN` with no fork syncing. Optional Telegram alerts dispatch to `tekocheng/telegram-artifact`.

## Workflows

- `build-openwrt-system-image.yml` compiles `openwrt/openwrt` (`main`, `openwrt-25.12`, or `openwrt-24.10`) using `config/seed.config`, `config/ubuntu2404-depends.txt`, and `config/diy-part2.sh`, with `ccache` enabled by default.
- `build-openwrt-using-imagebuilder.yml` uses the official `armsr/armv8` ImageBuilder (`25.12.7`, `24.10.8`, or `snapshot`) through `config/imagebuilder.sh` with minimal packaging dependencies.
- `validate.yml` runs on push and pull requests to check bash syntax, `shellcheck`, `actionlint`, and `tests/test_repo.py`.

Both workflows default to dual kernel `6.12.y_6.18.y` (`auto_kernel: true`), LAN IP `192.168.1.1`, partition size `384/1536` MiB, builder signature `cloudpeople` (options: `cloudpeople`, `nazz`, `ophub`), and `include_tailscale: true`. Both validate `openwrt_ip` and `openwrt_size` up front with `config/validate-inputs.sh`, package and upload releases via `.github/actions/package-and-upload`, and ship the same user-facing package set: `luci-app-amlogic`, `ppp-mod-pppoe`, `sqm-scripts` with `luci-app-sqm`, `zram-swap` with `kmod-zram`, `irqbalance` with `luci-app-irqbalance`, `ttyd` with `luci-app-ttyd`, `luci-app-upnp`, and `openssh-sftp-server`. They omit `zh-cn`, `ddns`, `frpc`, `frps`, `samba4`, `qosify`, `docker`, `dnsmasq-full`, and `luci-app-attendedsysupgrade` (stock `dnsmasq` stays default).

## Run a build

Trigger either workflow from GitHub Actions (`Run workflow`) or with `gh`:

```bash
gh workflow run build-openwrt-system-image.yml -R tekocheng/openwrt-s905x-b860h

gh workflow run build-openwrt-using-imagebuilder.yml -R tekocheng/openwrt-s905x-b860h \
  -f releases_branch=openwrt:25.12.7 \
  -f openwrt_kernel=6.12.y_6.18.y \
  -f include_tailscale=true
```

## Telegram notifications

After each build finishes (`success`, `failure`, or `cancelled`), `config/dispatch-telegram.sh` dispatches `notify-openwrt.yml` in `tekocheng/telegram-artifact` (override with optional repository variables `TELEGRAM_REPO` and `TELEGRAM_REF`). That workflow reuses the Telegram secrets stored in `tekocheng/telegram-artifact` and sends the status message to `TELEGRAM_ADMIN_CHAT_ID`.

Create a fine-grained PAT with `Actions: Read and write` access to `tekocheng/telegram-artifact`, then save it as `TELEGRAM_DISPATCH_TOKEN` in this repository's secrets. When the secret is unset or still uses a `REPLACE_WITH_` placeholder, the step logs a notice and skips dispatching. Dispatch errors log a warning with `continue-on-error: true`, so they do not fail the build.

## Defaults and notes

Both Source Build and ImageBuilder leave `root` without a password until first login. To install to eMMC, open LuCI and go to `System -> Amlogic Service -> Install OpenWrt`.

OpenWrt `24.10` does not ship `luci-app-tailscale-community` in its official feed, so both scripts install only the `tailscale` CLI when `24.10` is selected.

When OpenWrt publishes a newer point release, update the `releases_branch` list in `.github/workflows/build-openwrt-using-imagebuilder.yml`. External actions, `ophub/luci-app-amlogic`, and `config/ubuntu2404-depends.txt` are pinned to commit SHAs; update those pins deliberately when upgrading.
