"""Exercise shell contracts without changing host services."""
import json
import os
from pathlib import Path
import secrets
import subprocess
import unittest

ROOT = Path(__file__).resolve().parents[1]
SHELL = os.environ.get("TEST_SHELL", "sh")


def run_shell(code, *args):
    env = dict(os.environ, SOCKS5_SOURCE_ONLY="1", MSYS_NO_PATHCONV="1")
    # Environment transfer avoids Windows command-line quoting of arguments.
    for i, value in enumerate(args):
        env[f"INPUT_{i}"] = value
    setup = 'set -- ' + ' '.join(f'"$INPUT_{i}"' for i in range(len(args))) + '; '
    return subprocess.run(
        [SHELL, "-c", '. ./install.sh; ' + setup + code],
        cwd=ROOT, env=env, capture_output=True, text=True, encoding="utf-8",
    )


class InstallerTests(unittest.TestCase):
    def run_package_manager(self, manager, body):
        stub_dir = ROOT / ".test-artifacts" / secrets.token_hex(8)
        stub_dir.mkdir(parents=True)
        executable = stub_dir / ("apt-get" if manager == "systemd" else "apk")
        executable.write_text("#!/bin/sh\n" + body + "\n", encoding="utf-8")
        executable.chmod(0o755)
        return run_shell(
            'MANAGER=$2; bin_path=$(cd "$1" && pwd); PATH="$bin_path:$PATH"; '
            'export PATH; install_dependencies', stub_dir.as_posix(), manager,
        )

    def check(self, function, value, valid):
        result = run_shell(f'{function} "$1"', value)
        self.assertEqual(result.returncode == 0, valid, result.stderr)

    def test_port_range_for_unprivileged_service(self):
        for value in ("1024", "1080", "65535"):
            with self.subTest(value=value):
                self.check("validate_port", value, True)
        for value in ("", "0", "22", "65536", "01080", "1e4", "1;id", "9" * 30):
            with self.subTest(value=value):
                self.check("validate_port", value, False)

    def test_username_cannot_inject_config(self):
        self.check("validate_user", "proxy-user_1", True)
        for value in ("", "a b", 'a"b', "a\tb", "a" * 33):
            with self.subTest(value=value):
                self.check("validate_user", value, False)

    def test_username_rejects_embedded_newline(self):
        result = run_shell("value=$(printf 'a\\nb'); validate_user \"$value\"")
        self.assertNotEqual(result.returncode, 0)

    def test_password_validation(self):
        self.check("validate_password", "example!Long-Pass@2026", True)
        for value in ("", "short", 'long-password"bad', "long-password\\bad", "long pass word", "x" * 129):
            with self.subTest(value=value):
                self.check("validate_password", value, False)

    def test_generated_password_is_valid_and_changes_between_calls(self):
        result = run_shell('generate_password; generate_password')
        self.assertEqual(result.returncode, 0, result.stderr)
        passwords = result.stdout.splitlines()
        self.assertEqual(len(passwords), 2)
        for password in passwords:
            self.assertRegex(password, r"^[0-9a-f]{32}$")
            self.check("validate_password", password, True)
        self.assertNotEqual(passwords[0], passwords[1])

    def test_random_source_failure_does_not_generate_password(self):
        result = run_shell('od() { return 1; }; generate_password')
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(result.stdout, "")

    def test_empty_password_file_is_not_replaced_with_random_password(self):
        parent = ROOT / ".test-artifacts" / secrets.token_hex(8)
        parent.mkdir(parents=True)
        password_file = parent / "empty-password"
        password_file.write_text("")
        result = run_shell(
            'require_platform() { echo MUTATED; exit 90; }; '
            'install_proxy --password-file "$1"', password_file.as_posix(),
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("密码需", result.stderr)
        self.assertNotIn("MUTATED", result.stdout)

    def test_bind_requires_numeric_ip(self):
        for value in ("0.0.0.0", "127.0.0.1", "::", "::1", "2001:db8::1"):
            with self.subTest(value=value):
                self.check("validate_bind", value, True)
        for value in ("", "example.com", "127.0.0.999", "0.0.0.0;id", ":::1", "[::]", "ab:cd", "01.2.3.4"):
            with self.subTest(value=value):
                self.check("validate_bind", value, False)

    def test_bind_rejects_multiline_input(self):
        result = run_shell("value=$(printf '127.0.0.1\\nextra'); validate_bind \"$value\"")
        self.assertNotEqual(result.returncode, 0)
        result = run_shell("value=$(printf '127.0.0.1\\nextra'); render_config \"$value\" 1080 proxy 'long-valid-pass'")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(result.stdout, "")

    def test_architecture_has_verified_asset(self):
        for value, expected in (("x86_64", "amd64"), ("aarch64", "arm64"), ("armv7l", "armv7"), ("i686", "386")):
            with self.subTest(value=value):
                result = run_shell('map_arch "$1"', value)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(result.stdout.strip(), expected)
        self.check("map_arch", "unknown", False)

    def test_json_credentials_and_ipv6_address(self):
        result = run_shell('render_config "::1" 1080 proxy "example!Long-Pass@2026"')
        self.assertEqual(result.returncode, 0, result.stderr)
        config = json.loads(result.stdout)
        service = config["services"][0]
        self.assertEqual(service["addr"], "[::1]:1080")
        self.assertEqual(service["handler"]["type"], "socks5")
        self.assertEqual(service["handler"]["auth"], {"username": "proxy", "password": "example!Long-Pass@2026"})
        self.assertEqual(service["listener"]["type"], "tcp")

    def test_render_rejects_invalid_credentials(self):
        result = run_shell('render_config 0.0.0.0 1080 proxy short')
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(result.stdout, "")

    def test_bad_install_arguments_fail_before_host_mutation(self):
        for args in ("--port 0", "--port", "--unknown", "--password unsafe"):
            with self.subTest(args=args):
                result = run_shell(
                    'require_platform() { echo MUTATED; exit 90; }; '
                    'install_proxy ' + args
                )
                self.assertNotEqual(result.returncode, 0)
                self.assertNotIn("MUTATED", result.stdout)

    def test_dependency_progress_is_visible_before_package_manager_runs(self):
        for manager in ("systemd", "openrc"):
            with self.subTest(manager=manager):
                result = self.run_package_manager(manager, 'echo PACKAGE_PROGRESS; exit 23')
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("正在检查并安装依赖", result.stdout)
                self.assertIn("PACKAGE_PROGRESS", result.stdout)
                self.assertLess(result.stdout.index("正在检查并安装依赖"),
                                result.stdout.index("PACKAGE_PROGRESS"))
                self.assertIn("失败", result.stderr)

    def test_package_index_failure_stops_before_package_install(self):
        result = self.run_package_manager("systemd", '''
case "$*" in
    *update*) echo INDEX_FAILED; exit 23 ;;
    *install*) echo INSTALL_MUST_NOT_RUN ;;
esac
''')
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("INDEX_FAILED", result.stdout)
        self.assertNotIn("INSTALL_MUST_NOT_RUN", result.stdout)

    def test_password_submission_is_acknowledged_before_platform_check(self):
        result = run_shell('''
read_password() { PASSWORD=long-valid-pass; }
require_platform() { echo PLATFORM_CHECK; exit 23; }
install_proxy --user admin
''')
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("账号设置已确认", result.stdout)
        self.assertLess(result.stdout.index("账号设置已确认"), result.stdout.index("PLATFORM_CHECK"))

    def test_hash_verification_rejects_wrong_digest(self):
        result = run_shell('verify_archive ./README.md ' + '0' * 64)
        self.assertNotEqual(result.returncode, 0)

    def test_hash_verification_accepts_matching_file(self):
        import hashlib
        digest = hashlib.sha256((ROOT / "README.md").read_bytes()).hexdigest()
        result = run_shell('verify_archive ./README.md "$1"', digest)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_backup_parent_created_on_minimal_system(self):
        parent = ROOT / ".test-artifacts" / secrets.token_hex(8)
        parent.mkdir(parents=True)
        backup_parent = parent / "backups"
        result = run_shell('ensure_backup_parent "$1"', backup_parent.as_posix())
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue(backup_parent.is_dir())

    @unittest.skipIf(os.name == "nt", "requires POSIX directory permissions; exercised in Linux CI")
    def test_partial_install_has_recovery_record_before_binary_publish(self):
        parent = ROOT / ".test-artifacts" / secrets.token_hex(8)
        parent.mkdir(parents=True)
        result = run_shell('''
CONFIG_DIR="$1/config"; CONFIG="$CONFIG_DIR/config.json"; STATE="$CONFIG_DIR/install.meta"
BIN="$1/binary"; WORK_DIR="$1/download"; SERVICE=test
MANAGER=systemd; BIND=127.0.0.1; PORT=1080; USERNAME=test; PASSWORD=long-valid-pass
mkdir "$WORK_DIR"; printf binary > "$WORK_DIR/gost"
chown() { :; }
install() { return 73; }
publish_install
''', parent.as_posix())
        self.assertNotEqual(result.returncode, 0)
        self.assertTrue((parent / "config/install.meta").is_file(), result.stderr)
        self.assertIn("format=1", (parent / "config/install.meta").read_text())
        self.assertFalse((parent / "binary").exists())

    def test_config_failure_does_not_reserve_install_paths(self):
        parent = ROOT / ".test-artifacts" / secrets.token_hex(8)
        parent.mkdir(parents=True)
        result = run_shell('''
CONFIG_DIR="$1/config"; CONFIG="$CONFIG_DIR/config.json"; STATE="$CONFIG_DIR/install.meta"
BIN="$1/binary"; WORK_DIR="$1/download"; SERVICE=test
MANAGER=systemd; BIND=127.0.0.1; PORT=1080; USERNAME=test; PASSWORD=long-valid-pass
render_config() { return 73; }
mkdir "$WORK_DIR"
publish_install
''', parent.as_posix())
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse((parent / "config").exists())
        self.assertFalse((parent / "binary").exists())


if __name__ == "__main__":
    unittest.main()
