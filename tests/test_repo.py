"""Unit and contract tests for openwrt-s905x-b860h."""

from __future__ import annotations

import http.server
import json
import os
import re
import shutil
import stat
import subprocess
import tempfile
import threading
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CONFIG_DIR = ROOT / "config"
WORKFLOWS_DIR = ROOT / ".github" / "workflows"
ACTIONS_DIR = ROOT / ".github" / "actions"

EXCLUDED_PKGS = {
    "luci-i18n-base-zh-cn",
    "luci-i18n-amlogic-zh-cn",
    "ddns-scripts",
    "luci-app-ddns",
    "frpc",
    "luci-app-frpc",
    "frps",
    "luci-app-frps",
    "samba4-server",
    "luci-app-samba4",
    "qosify",
    "luci-app-qosify",
    "docker",
    "dockerd",
    "docker-compose",
    "dnsmasq-full",
    "luci-app-attendedsysupgrade",
}


class TestValidateInputs(unittest.TestCase):
    def run_validator(self, *args: str) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            ["bash", str(CONFIG_DIR / "validate-inputs.sh"), *args],
            capture_output=True,
            text=True,
            check=False,
        )

    def test_valid_inputs(self) -> None:
        self.assertEqual(self.run_validator("192.168.1.1").returncode, 0)
        self.assertEqual(self.run_validator("192.168.1.1", "").returncode, 0)
        self.assertEqual(self.run_validator("10.0.0.1", "384/1536").returncode, 0)
        self.assertEqual(self.run_validator("192.168.100.254", "64/256").returncode, 0)

    def test_rejects_bad_ip_and_size(self) -> None:
        for ip in ("0.0.0.0", "255.255.255.255", "192.168.01.1", "999.1.1.1", "192.168.1"):
            self.assertNotEqual(self.run_validator(ip).returncode, 0, msg=f"accepted bad IP {ip}")
        for size in ("384", "384/abc", "16/1536", "384/128", "0/0", "0384/1536", "0800/1536", "384/01536", "384/1536/1"):
            self.assertNotEqual(self.run_validator("192.168.1.1", size).returncode, 0, msg=f"accepted bad size {size}")


class TestImageBuilderScript(unittest.TestCase):
    def _run(self, *args: str) -> subprocess.CompletedProcess[str]:
        with tempfile.TemporaryDirectory() as td:
            return subprocess.run(
                ["bash", str(CONFIG_DIR / "imagebuilder.sh"), *args],
                cwd=td,
                capture_output=True,
                text=True,
                timeout=5,
                check=False,
            )

    def test_rejects_missing_or_invalid_args(self) -> None:
        self.assertEqual(self._run().returncode, 2)
        for bad_spec in ("immortalwrt:25.12.7", "openwrt:main", "openwrt:25.12", "25.12.7", "openwrt:25.12.7;id"):
            res = self._run(bad_spec, "true")
            self.assertEqual(res.returncode, 2, msg=f"accepted bad target_spec {bad_spec}")
        for bad_bool in ("yes", "1", "TRUE", ""):
            res = self._run("openwrt:25.12.7", bad_bool)
            self.assertEqual(res.returncode, 2, msg=f"accepted bad include_tailscale {bad_bool!r}")

    def test_apk_hash_rename_regex(self) -> None:
        ib_txt = (CONFIG_DIR / "imagebuilder.sh").read_text(encoding="utf-8")
        m = re.search(r"sed -E '([^']+)'", ib_txt)
        self.assertIsNotNone(m, "APK rename sed expression missing in config/imagebuilder.sh")
        sed_expr = m.group(1)

        def rename(name: str) -> str:
            res = subprocess.run(
                ["sed", "-E", sed_expr],
                input=f"{name}\n",
                capture_output=True,
                text=True,
                check=True,
            )
            return res.stdout.strip()

        self.assertEqual(rename("pkg-26.12.01.a1b2c3d.apk"), "pkg-26.12.01~a1b2c3d.apk")
        self.assertEqual(rename("luci-app-amlogic-26.12.2401-r2.apk"), "luci-app-amlogic-26.12.2401-r2.apk")


class TestDiyPart2(unittest.TestCase):
    def _make_tree(self, base: Path, *, cfg_gen: str, release: str, with_tailscale_luci: bool) -> Path:
        ow = base / "openwrt"
        (ow / "package/base-files/files/bin").mkdir(parents=True)
        (ow / "package/base-files/files/etc").mkdir(parents=True)
        (ow / "package/base-files/files/bin/config_generate").write_text(cfg_gen, encoding="utf-8")
        (ow / "package/base-files/files/etc/openwrt_release").write_text(release, encoding="utf-8")
        (ow / "package/base-files/files/etc/shadow").write_text("root:::0:99999:7:::\n", encoding="utf-8")
        (ow / ".config").write_text("CONFIG_PACKAGE_busybox=y\n", encoding="utf-8")
        if with_tailscale_luci:
            (ow / "feeds/luci/applications/luci-app-tailscale-community").mkdir(parents=True)
        return ow

    def _make_git_shim(self, base: Path) -> tuple[str, Path]:
        bindir = base / "bin"
        bindir.mkdir()
        log_file = base / "git.log"
        shim = bindir / "git"
        shim.write_text(
            f"#!/usr/bin/env bash\nprintf '%s\\n' \"$*\" >> '{log_file}'\nexit 0\n",
            encoding="utf-8",
        )
        shim.chmod(shim.stat().st_mode | stat.S_IEXEC)
        return f"{bindir}:{os.environ['PATH']}", log_file

    def _run(self, ow: Path, args: list[str], path_env: str) -> subprocess.CompletedProcess[str]:
        env = dict(os.environ)
        env["PATH"] = path_env
        return subprocess.run(
            ["bash", str(CONFIG_DIR / "diy-part2.sh"), *args],
            cwd=str(ow),
            env=env,
            capture_output=True,
            text=True,
            check=False,
        )

    def test_happy_path_leaves_root_empty_and_pins_amlogic(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            ow = self._make_tree(
                base,
                cfg_gen='lan) ipad=${ipaddr:-"192.168.1.1"} ;;\n',
                release="DISTRIB_REVISION='SNAPSHOT'\n",
                with_tailscale_luci=True,
            )
            path_env, git_log = self._make_git_shim(base)
            res = self._run(ow, ["10.10.0.1", "true", "true", "openwrt-25.12"], path_env)
            self.assertEqual(res.returncode, 0, msg=res.stderr)
            self.assertIn('ipad=${ipaddr:-"10.10.0.1"}', (ow / "package/base-files/files/bin/config_generate").read_text())
            self.assertEqual((ow / "package/base-files/files/etc/shadow").read_text(), "root:::0:99999:7:::\n")
            rel = (ow / "package/base-files/files/etc/openwrt_release").read_text()
            self.assertIn("DISTRIB_SOURCEBRANCH='openwrt-25.12'", rel)
            cfg = (ow / ".config").read_text()
            self.assertIn("CONFIG_CCACHE=y", cfg)
            self.assertIn("CONFIG_PACKAGE_tailscale=y", cfg)
            self.assertIn("CONFIG_PACKAGE_luci-app-tailscale-community=y", cfg)
            logged = git_log.read_text()
            self.assertIn("27eb5fe501e1607b7725aa6ffe38fb9597a92b1f", logged)

    def test_tailscale_cli_only_and_ccache_off(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            ow = self._make_tree(
                base,
                cfg_gen='lan) ipad=${ipaddr:-"192.168.1.1"} ;;\n',
                release="DISTRIB_REVISION='SNAPSHOT'\n",
                with_tailscale_luci=False,
            )
            path_env, _ = self._make_git_shim(base)
            res = self._run(ow, ["192.168.1.1", "false", "true", "openwrt-24.10"], path_env)
            self.assertEqual(res.returncode, 0, msg=res.stderr)
            cfg = (ow / ".config").read_text()
            self.assertIn("# CONFIG_CCACHE is not set", cfg)
            self.assertIn("CONFIG_PACKAGE_tailscale=y", cfg)
            self.assertIn("# CONFIG_PACKAGE_luci-app-tailscale-community is not set", cfg)

    def test_fails_loudly_when_upstream_format_changes(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            ow = self._make_tree(
                base,
                cfg_gen="different format\n",
                release="DISTRIB_REVISION='SNAPSHOT'\n",
                with_tailscale_luci=True,
            )
            path_env, _ = self._make_git_shim(base)
            res = self._run(ow, ["10.10.0.1", "true", "false", "main"], path_env)
            self.assertNotEqual(res.returncode, 0)
            self.assertIn("config_generate", res.stderr)

        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            ow = self._make_tree(
                base,
                cfg_gen='lan) ipad=${ipaddr:-"192.168.1.1"} ;;\n',
                release="NO_REVISION_KEY='1'\n",
                with_tailscale_luci=True,
            )
            path_env, _ = self._make_git_shim(base)
            res = self._run(ow, ["192.168.1.1", "true", "false", "main"], path_env)
            self.assertNotEqual(res.returncode, 0)
            self.assertIn("DISTRIB_REVISION", res.stderr)


@unittest.skipUnless(shutil.which("jq"), "jq is required for dispatch-telegram.sh tests")
class TestDispatchTelegram(unittest.TestCase):
    def test_dispatch_paths(self) -> None:
        script = str(CONFIG_DIR / "dispatch-telegram.sh")
        records: list[dict] = []
        mode = {"status": 204, "body": ""}

        class Handler(http.server.BaseHTTPRequestHandler):
            def do_POST(self) -> None:
                n = int(self.headers.get("Content-Length", "0"))
                raw = self.rfile.read(n).decode("utf-8")
                records.append(
                    {
                        "path": self.path,
                        "auth": self.headers.get("Authorization", ""),
                        "json": json.loads(raw),
                    }
                )
                self.send_response(mode["status"])
                self.end_headers()
                if mode["body"]:
                    self.wfile.write(mode["body"].encode("utf-8"))

            def log_message(self, *args: object) -> None:
                pass

        srv = http.server.HTTPServer(("127.0.0.1", 0), Handler)
        port = srv.server_address[1]
        threading.Thread(target=srv.serve_forever, daemon=True).start()
        try:
            base_env = {
                "PATH": os.environ["PATH"],
                "TMPDIR": os.environ.get("TMPDIR", tempfile.gettempdir()),
                "GITHUB_API_URL": f"http://127.0.0.1:{port}",
                "TELEGRAM_REPO": "tekocheng/telegram-artifact",
                "TELEGRAM_REF": "main",
                "BUILD_TYPE": "Source Build",
                "OPENWRT_BOARD": "s905x-b860h",
                "BUILD_TARGET": 'main "quoted"',
                "OPENWRT_KERNEL": "6.12.y_6.18.y",
                "INCLUDE_TAILSCALE": "true",
                "GITHUB_REPOSITORY": "tekocheng/openwrt-s905x-b860h",
                "GITHUB_RUN_ID": "777",
            }

            def run_case(extra: dict[str, str]) -> subprocess.CompletedProcess[str]:
                env = dict(base_env)
                env.update(extra)
                return subprocess.run(["bash", script], env=env, capture_output=True, text=True, check=False)

            def non_mask(stdout: str) -> str:
                return "\n".join(l for l in stdout.splitlines() if not l.startswith("::add-mask::"))

            r = run_case({})
            self.assertEqual(r.returncode, 0)
            self.assertIn("::notice::", r.stdout)
            self.assertFalse(records)

            r = run_case({"TELEGRAM_DISPATCH_TOKEN": "REPLACE_WITH_TELEGRAM_DISPATCH_PAT"})
            self.assertEqual(r.returncode, 0)
            self.assertIn("::notice::", r.stdout)
            self.assertFalse(records)

            r = run_case({"TELEGRAM_DISPATCH_TOKEN": "ghp_tok", "TELEGRAM_REPO": "bad repo/x"})
            self.assertEqual(r.returncode, 1)
            self.assertIn("::warning::Invalid TELEGRAM_REPO", non_mask(r.stdout))

            r = run_case(
                {
                    "TELEGRAM_DISPATCH_TOKEN": "  ghp_secret123 \r\n",
                    "BUILD_STATUS": "success",
                    "UPLOAD_OUTCOME": "success",
                    "RELEASE_TAG": "OpenWrt_b860h_main_2026.12",
                }
            )
            self.assertEqual(r.returncode, 0)
            self.assertIn("::add-mask::ghp_secret123", r.stdout)
            self.assertEqual(len(records), 1)
            rec = records[0]
            self.assertEqual(rec["path"], "/repos/tekocheng/telegram-artifact/actions/workflows/notify-openwrt.yml/dispatches")
            self.assertEqual(rec["auth"], "Bearer ghp_secret123")
            inp = rec["json"]["inputs"]
            self.assertEqual(inp["status"], "success")
            self.assertEqual(inp["release_tag"], "OpenWrt_b860h_main_2026.12")
            self.assertEqual(inp["target"], 'main "quoted"')

            records.clear()
            r = run_case(
                {
                    "TELEGRAM_DISPATCH_TOKEN": "ghp_tok",
                    "BUILD_STATUS": "success",
                    "UPLOAD_OUTCOME": "skipped",
                    "PACKAGED_STATUS": "failure",
                    "RELEASE_TAG": "OpenWrt_b860h_main_2026.12",
                }
            )
            self.assertEqual(r.returncode, 0)
            inp = records[0]["json"]["inputs"]
            self.assertEqual(inp["status"], "success (upload skipped, package failure)")
            self.assertEqual(inp["release_tag"], "")

            records.clear()
            r = run_case({"TELEGRAM_DISPATCH_TOKEN": "ghp_tok", "BUILD_STATUS": "failure", "RELEASE_TAG": "ignored"})
            self.assertEqual(r.returncode, 0)
            self.assertEqual(records[0]["json"]["inputs"]["status"], "failure")
            self.assertEqual(records[0]["json"]["inputs"]["release_tag"], "")

            records.clear()
            mode.update({"status": 403, "body": '{"message":"denied ghp_secret123"}'})
            r = run_case({"TELEGRAM_DISPATCH_TOKEN": "ghp_secret123", "BUILD_STATUS": "success"})
            w = non_mask(r.stdout)
            self.assertEqual(r.returncode, 1)
            self.assertIn("(HTTP 403):", w)
            self.assertNotIn("ghp_secret123", w)
            self.assertIn("***", w)
        finally:
            srv.shutdown()
            srv.server_close()

        r = run_case(
            {
                "GITHUB_API_URL": "http://127.0.0.1:1",
                "TELEGRAM_DISPATCH_TOKEN": "ghp_secret123",
                "BUILD_STATUS": "success",
            }
        )
        w = non_mask(r.stdout)
        self.assertEqual(r.returncode, 1)
        self.assertIn("(HTTP 000):", w)
        self.assertNotIn("000\n", w)
        self.assertNotIn("ghp_secret123", w)


class TestConfigAndWorkflowContracts(unittest.TestCase):
    def test_seed_and_imagebuilder_parity(self) -> None:
        seed_txt = (CONFIG_DIR / "seed.config").read_text(encoding="utf-8")
        syms = [
            re.sub(r"^# ([^ ]+) is not set$", r"\1", line).split("=", 1)[0]
            for line in seed_txt.splitlines()
            if line.startswith(("CONFIG_", "# CONFIG_"))
        ]
        self.assertEqual(len(syms), len(set(syms)), "Duplicate symbols in config/seed.config")

        seed_pkgs = set(re.findall(r"^CONFIG_PACKAGE_([A-Za-z0-9_.-]+)=y$", seed_txt, re.M))
        ib_txt = (CONFIG_DIR / "imagebuilder.sh").read_text(encoding="utf-8")
        m = re.search(r"packages=\(\n(.*?)\n\)", ib_txt, re.S)
        self.assertIsNotNone(m)
        ib_list = m.group(1).split()
        self.assertEqual(len(ib_list), len(set(ib_list)), "Duplicate packages in config/imagebuilder.sh")
        ib_pkgs = set(ib_list)

        # Kernel module packages are source-build only (replaced by ophub/kernel during packaging).
        seed_user_pkgs = {p for p in seed_pkgs if not p.startswith("kmod-")}
        missing_in_ib = sorted(seed_user_pkgs - ib_pkgs)
        self.assertEqual(missing_in_ib, [], f"Missing in imagebuilder.sh: {missing_in_ib}")
        self.assertFalse(seed_pkgs & EXCLUDED_PKGS, f"Excluded pkgs in seed.config: {seed_pkgs & EXCLUDED_PKGS}")
        self.assertFalse(ib_pkgs & EXCLUDED_PKGS, f"Excluded pkgs in imagebuilder.sh: {ib_pkgs & EXCLUDED_PKGS}")

    def test_vendored_depends_non_empty(self) -> None:
        deps = [
            l.strip()
            for l in (CONFIG_DIR / "ubuntu2404-depends.txt").read_text(encoding="utf-8").splitlines()
            if l.strip() and not l.strip().startswith("#")
        ]
        self.assertGreaterEqual(len(deps), 50)
        self.assertEqual(len(deps), len(set(deps)), "Duplicate entries in config/ubuntu2404-depends.txt")

    def test_workflows_pinned_and_hardened(self) -> None:
        yaml_files = sorted(WORKFLOWS_DIR.glob("*.yml")) + sorted(ACTIONS_DIR.glob("*/action.yml"))
        sha_uses = re.compile(r"^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+@[0-9a-f]{40}$")
        for yf in yaml_files:
            txt = yf.read_text(encoding="utf-8")
            self.assertNotIn("ophub.org/ubuntu2404-make-openwrt-depends", txt, f"Unpinned apt URL in {yf}")
            self.assertNotIn("TELEGRAM_BOT_TOKEN", txt, f"Direct bot token in {yf}")
            self.assertNotIn("TELEGRAM_CHAT_ID", txt, f"Direct chat id in {yf}")
            for ref in re.findall(r"(?m)^\s*(?:-\s*)?uses:\s*([^\s#]+)", txt):
                if ref.startswith("./"):
                    continue
                self.assertRegex(ref, sha_uses, f"Unpinned action ref '{ref}' in {yf}")

        src_wf = (WORKFLOWS_DIR / "build-openwrt-system-image.yml").read_text(encoding="utf-8")
        self.assertIn("jq -r '.object.sha' || true", src_wf)
        ib_wf = (WORKFLOWS_DIR / "build-openwrt-using-imagebuilder.yml").read_text(encoding="utf-8")
        self.assertNotIn("docker rmi", ib_wf)
        self.assertNotIn("ubuntu2404-depends.txt", ib_wf)
        pkg_action = (ACTIONS_DIR / "package-and-upload" / "action.yml").read_text(encoding="utf-8")
        self.assertRegex(
            pkg_action,
            r"(?ms)^  openwrt_size:\n(?:    [^\n]+\n)*?    required:\s*false\b",
            "openwrt_size in package-and-upload/action.yml must allow empty string",
        )


if __name__ == "__main__":
    unittest.main()
