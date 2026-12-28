# openwrt-s905x-b860h

Builds official OpenWrt for the Amlogic S905X B860H (`s905x-b860h`) and packages it with `ophub/amlogic-s9xxx-openwrt@main` and `ophub/kernel` (`stable`). Both workflows use the built-in `GITHUB_TOKEN` with no fork syncing. Optional Telegram build alerts use two repository secrets.

## Workflows

- `build-openwrt-system-image.yml` compiles `openwrt/openwrt` (`main`, `openwrt-25.12`, or `openwrt-24.10`) using `config/seed.config` and `config/diy-part2.sh`, with `ccache` enabled by default.
- `build-openwrt-using-imagebuilder.yml` uses the official `armsr/armv8` ImageBuilder (`25.12.7`, `24.10.8`, or `snapshot`) through `config/imagebuilder.sh`.

Both workflows default to dual kernel `6.12.y_6.18.y` (`auto_kernel: true`), LAN IP `192.168.1.1`, partition size `384/1536` MiB, builder signature `cloudpeople` (options: `cloudpeople`, `nazz`, `ophub`), and `include_tailscale: true`. Both include `luci-app-amlogic`, `sqm-scripts` with `luci-app-sqm`, `zram-swap` with `kmod-zram`, `irqbalance` with `luci-app-irqbalance`, and `openssh-sftp-server`. They omit `zh-cn`, `ddns`, `frpc`, `frps`, `samba4`, `qosify`, and `docker`.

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

Set `TELEGRAM_BOT_TOKEN` and `TELEGRAM_CHAT_ID` in repository secrets to receive build status messages via `config/notify-telegram.sh` for `success`, `failure`, and `cancelled` runs. Each message includes build type, board, target, kernel, Tailscale setting, run logs link, and the release link after upload succeeds.

When either secret is unset or still uses a `REPLACE_WITH_` placeholder, the step logs a notice and skips sending. If Telegram returns an error, the step logs a warning with `continue-on-error: true`, so a notification error does not fail the build.

## Defaults and notes

Source builds set the `root` password to `password`. ImageBuilder builds leave `root` without a password until first login. To install to eMMC, open LuCI and go to `System -> Amlogic Service -> Install OpenWrt`.

OpenWrt `24.10` does not ship `luci-app-tailscale-community` in its official feed, so both scripts install only the `tailscale` CLI when `24.10` is selected.

When OpenWrt publishes a newer point release, update the `releases_branch` list in `.github/workflows/build-openwrt-using-imagebuilder.yml`. If `ophub/amlogic-s9xxx-openwrt@main` introduces a breaking change, pin the `uses:` line in both workflows to a working commit SHA.
