"""Persistent command and compatible per-port instance selection."""
import os
import secrets
import unittest

from test_installer import ROOT, SHELL, run_shell


class ManagerTests(unittest.TestCase):
    def fixture(self):
        root = ROOT / ".test-artifacts" / secrets.token_hex(8)
        root.mkdir(parents=True)
        return root

    def record(self, directory, port):
        directory.mkdir()
        (directory / "install.meta").write_text(
            f"format=1\nmanager=systemd\nbind=127.0.0.1\nport={port}\nuser=admin\nversion=3.3.3\n"
        )

    def test_legacy_and_additional_instances_resolve_by_port(self):
        root = self.fixture()
        self.record(root / "proxy", 21080)
        self.record(root / "proxy-21081", 21081)
        for port, service, directory in (("21080", "socks5-gost", "proxy"),
                                         ("21081", "socks5-gost-21081", "proxy-21081")):
            with self.subTest(port=port):
                result = run_shell('''
CONFIG_BASE="$1/proxy"
require_platform() { MANAGER=systemd; }
select_existing_instance "$2"
printf '%s\n%s\n' "$SERVICE" "${CONFIG_DIR##*/}"
''', root.as_posix(), port)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(result.stdout.splitlines(), [service, directory])

    def test_multiple_instances_require_a_target_without_a_terminal(self):
        root = self.fixture()
        self.record(root / "proxy", 21080)
        self.record(root / "proxy-21081", 21081)
        result = run_shell('''
CONFIG_BASE="$1/proxy"
require_platform() { MANAGER=systemd; }
select_existing_instance ''
''', root.as_posix())
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("--port", result.stderr)

    def test_invalid_instance_suffix_cannot_escape_owned_paths(self):
        for suffix in ("../other", "0", "01080", "65536", "abc"):
            result = run_shell('set_instance "$1"', suffix)
            self.assertNotEqual(result.returncode, 0)

    def test_add_rejects_an_existing_legacy_port_before_changes(self):
        root = self.fixture()
        self.record(root / "proxy", 21080)
        result = run_shell('''
CONFIG_BASE="$1/proxy"
assert_unused_port 21080
echo MUST_NOT_REACH
''', root.as_posix())
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn("MUST_NOT_REACH", result.stdout)
        self.assertIn("21080", result.stderr)

    def test_setup_refuses_an_unrelated_socks5_command(self):
        root = self.fixture()
        existing = root / "socks5"
        existing.write_text("#!/bin/sh\necho another-tool\n")
        result = run_shell('''
COMMAND_PATH="$1/socks5"; BACKUP_ROOT="$1/backups"
require_root() { :; }
install_manager ./install.sh
''', root.as_posix())
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("another-tool", existing.read_text())
        self.assertIn("同名", result.stderr)

    def test_setup_accepts_a_script_filename_relative_to_current_directory(self):
        root = self.fixture()
        result = run_shell('''
COMMAND_PATH="$1/socks5"; BACKUP_ROOT="$1/backups"
require_root() { :; }
chown() { :; }
install_manager install.sh
''', root.as_posix())
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue((root / "socks5").read_bytes() == (ROOT / "install.sh").read_bytes())

    def test_openrc_enablement_requires_an_exact_service_name(self):
        root = self.fixture()
        executable = root / "rc-update"
        executable.write_text("#!/bin/sh\nprintf ' socks5-gost-21081 | default\\n'\n")
        executable.chmod(0o755)
        for service, enabled in (("socks5-gost", False), ("socks5-gost-2108", False),
                                 ("socks5-gost-21081", True)):
            result = run_shell('''
bin_path=$(cd "$1" && pwd); PATH="$bin_path:$PATH"; export PATH
SERVICE=$2
openrc_service_enabled
''', root.as_posix(), service)
            self.assertEqual(result.returncode == 0, enabled, result.stderr)

    def test_registered_command_is_independent_of_source_and_updates_with_backup(self):
        root = self.fixture()
        source = root / "download.sh"
        source.write_bytes((ROOT / "install.sh").read_bytes())
        result = run_shell('''
COMMAND_PATH="$1/socks5"; BACKUP_ROOT="$1/backups"
require_root() { :; }
chown() { :; }
install_manager "$1/download.sh"
''', root.as_posix())
        self.assertEqual(result.returncode, 0, result.stderr)
        saved_source = root / "saved-download.sh"
        source.rename(saved_source)
        import subprocess
        env = dict(os.environ, SOCKS5_SOURCE_ONLY="0")
        command = subprocess.run([SHELL, str(root / "socks5"), "help"],
                                 env=env, capture_output=True, text=True, encoding="utf-8")
        self.assertEqual(command.returncode, 0, command.stderr)
        self.assertIn("SOCKS5", command.stdout)
        original = (root / "socks5").read_bytes()
        source.write_bytes(saved_source.read_bytes() + b"\n# updated test copy\n")
        result = run_shell('''
COMMAND_PATH="$1/socks5"; BACKUP_ROOT="$1/backups"
require_root() { :; }
chown() { :; }
install_manager "$1/download.sh"
''', root.as_posix())
        self.assertEqual(result.returncode, 0, result.stderr)
        backups = list((root / "backups").glob("socks5-command.*/manager.sh"))
        self.assertEqual(len(backups), 1)
        self.assertTrue(backups[0].read_bytes() == original, "old command must be recoverable")
        self.assertTrue((root / "socks5").read_bytes() == source.read_bytes())


if __name__ == "__main__":
    unittest.main()
