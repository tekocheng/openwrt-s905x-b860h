# OpenWrt for Amlogic S905X B860H

Minimal build repository targeting a single device (`s905x-b860h`) using **official OpenWrt** (`openwrt/openwrt` / official `armsr/armv8` ImageBuilder) and packaged with **`ophub/amlogic-s9xxx-openwrt@main`** + **`ophub/kernel` (`stable`)**.

No upstream fork syncing or merge conflicts required.

---

## English

### Architecture

- `.github/workflows/build-openwrt-system-image.yml` (primary): compiles official `openwrt/openwrt` from source (`main`, `openwrt-25.12`, or `openwrt-24.10`) using `config/seed.config` and `config/diy-part2.sh`, caches builds with `ccache`, then packages `s905x-b860h` with `ophub/amlogic-s9xxx-openwrt@main`.
- `.github/workflows/build-openwrt-using-imagebuilder.yml` (secondary): downloads the official OpenWrt `armsr/armv8` ImageBuilder (`25.12.7`, `24.10.8`, or `snapshot`), installs the lean package list plus `ophub/luci-app-amlogic` via `config/imagebuilder.sh`, then packages `s905x-b860h` with `ophub/amlogic-s9xxx-openwrt@main`.
- Default kernel: dual **`6.12.y_6.18.y`** (`ophub/kernel`, `stable`, `auto_kernel: true`).
- Included extras: `sqm-scripts` + `luci-app-sqm`, `zram-swap` + `kmod-zram`, `irqbalance` + `luci-app-irqbalance`, `openssh-sftp-server`, `luci-app-amlogic`, and optional `tailscale` (+ `luci-app-tailscale-community` on `main`, `25.12`, and `snapshot`).
- Excluded bloat: `zh-cn` translations, `ddns`, `frpc`/`frps`, `samba4`, `qosify`, `docker`.

### Configuration Schema (Workflow Inputs)

| Input | Default | Description |
| :--- | :--- | :--- |
| `openwrt_branch` / `releases_branch` | `main` / `openwrt:25.12.7` | Official OpenWrt branch or ImageBuilder release (`25.12.7`, `24.10.8`, `snapshot`). |
| `openwrt_kernel` | `6.12.y_6.18.y` | Kernel version(s) from `ophub/kernel` (`stable`). |
| `auto_kernel` | `true` | Auto-select the latest patch version for each kernel line. |
| `include_tailscale` | `true` | Install `tailscale` (plus `luci-app-tailscale-community` on `main` / `25.12` / `snapshot`). |
| `openwrt_ip` | `192.168.1.1` | Default LAN IP address. |
| `openwrt_size` | `384/1536` | Boot/rootfs partition size in MiB. |
| `use_ccache` | `true` | Source build only: cache compiler outputs. |
| `builder_name` | `cloudpeople` | Builder signature (`cloudpeople`, `nazz`, `ophub`). |

### Secrets & Variables

No custom secrets or variables are required. Both workflows use the built-in `GITHUB_TOKEN` with `permissions: contents: write`.

### Usage

Trigger from **Actions -> Build OpenWrt system image** (or **Build OpenWrt using ImageBuilder**) -> **Run workflow**, or via `gh`:

```bash
# Source build (default dual kernel 6.12.y_6.18.y + Tailscale)
gh workflow run build-openwrt-system-image.yml -R tekocheng/openwrt-s905x-b860h

# Fast ImageBuilder build
gh workflow run build-openwrt-using-imagebuilder.yml -R tekocheng/openwrt-s905x-b860h \
  -f releases_branch=openwrt:25.12.7 \
  -f openwrt_kernel=6.12.y_6.18.y \
  -f include_tailscale=true
```

Default login:
- **Source build**: `root` / `password`
- **ImageBuilder**: `root` / empty password (set on first login)
- **Install to eMMC**: LuCI -> `System` -> `Amlogic Service` -> `Install OpenWrt`

### Troubleshooting

- **Missing `luci-app-tailscale-community` on `24.10`**: OpenWrt `24.10` does not ship `luci-app-tailscale-community` in its official feed; both scripts fall back to installing the `tailscale` CLI package only.
- **ImageBuilder fails after upstream release bump**: update the `releases_branch` options in `.github/workflows/build-openwrt-using-imagebuilder.yml` to the latest `25.12.x` / `24.10.x` version.
- **Upstream `ophub/amlogic-s9xxx-openwrt@main` breaking change**: pin the `uses:` reference in both workflows to a known working commit SHA.

---

## Bahasa Indonesia

### Arsitektur

- `.github/workflows/build-openwrt-system-image.yml` (**utama**): compile `openwrt/openwrt` resmi dari source (`main`, `openwrt-25.12`, atau `openwrt-24.10`) memakai `config/seed.config` + `config/diy-part2.sh` dengan `ccache`, lalu packaging khusus `s905x-b860h` lewat `ophub/amlogic-s9xxx-openwrt@main`.
- `.github/workflows/build-openwrt-using-imagebuilder.yml` (**kedua**): download OpenWrt ImageBuilder resmi `armsr/armv8` (`25.12.7`, `24.10.8`, atau `snapshot`), pasang daftar paket ramping + `ophub/luci-app-amlogic` lewat `config/imagebuilder.sh`, lalu packaging `s905x-b860h` lewat `ophub/amlogic-s9xxx-openwrt@main`.
- Kernel default: dual **`6.12.y_6.18.y`** (`ophub/kernel`, `stable`, `auto_kernel: true`).
- Paket tambahan: `sqm-scripts` + `luci-app-sqm`, `zram-swap` + `kmod-zram`, `irqbalance` + `luci-app-irqbalance`, `openssh-sftp-server`, `luci-app-amlogic`, dan opsi `tailscale` (+ `luci-app-tailscale-community` pada `main`, `25.12`, `snapshot`).
- Tanpa bloat: tidak memasang `zh-cn`, `ddns`, `frpc`/`frps`, `samba4`, `qosify`, atau `docker`.

### Secrets & Variables

Tidak perlu secret atau variable tambahan. Kedua workflow hanya memakai `GITHUB_TOKEN` bawaan (`contents: write`).

### Cara Pakai

Jalankan dari **Actions -> Build OpenWrt system image** (atau **Build OpenWrt using ImageBuilder**) -> **Run workflow**, atau lewat `gh`:

```bash
# Build dari source (default dual kernel 6.12.y_6.18.y + Tailscale)
gh workflow run build-openwrt-system-image.yml -R tekocheng/openwrt-s905x-b860h

# Build cepat via ImageBuilder
gh workflow run build-openwrt-using-imagebuilder.yml -R tekocheng/openwrt-s905x-b860h \
  -f releases_branch=openwrt:25.12.7 \
  -f openwrt_kernel=6.12.y_6.18.y \
  -f include_tailscale=true
```

Login default:
- **Source build**: `root` / `password`
- **ImageBuilder**: `root` / tanpa password (atur saat login pertama)
- **Install ke eMMC**: LuCI -> `System` -> `Amlogic Service` -> `Install OpenWrt`

### Troubleshooting

- **`luci-app-tailscale-community` tidak ada di `24.10`**: feed resmi OpenWrt `24.10` belum menyediakan paket tersebut; kedua script otomatis memasang CLI `tailscale` saja.
- **ImageBuilder gagal saat rilis OpenWrt naik versi**: perbarui daftar `releases_branch` di `.github/workflows/build-openwrt-using-imagebuilder.yml`.
- **Perubahan breaking di `ophub/amlogic-s9xxx-openwrt@main`**: pin baris `uses:` pada kedua workflow ke commit SHA yang sudah terbukti jalan.
