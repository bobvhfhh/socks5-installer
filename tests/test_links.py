"""Check connection URLs as parsed by clients, including credential escaping."""
import json
import secrets
import unittest
from urllib.parse import unquote, urlsplit

from test_installer import ROOT, run_shell


class ConnectionLinkTests(unittest.TestCase):
    def test_uri_round_trips_all_supported_password_characters(self):
        password = "".join(chr(i) for i in range(33, 127) if chr(i) not in '\\"')
        for host in ("127.0.0.1", "::1", "proxy.example"):
            with self.subTest(host=host):
                result = run_shell('render_link "$1" 1080 admin "$2"', host, password)
                self.assertEqual(result.returncode, 0, result.stderr)
                uri = urlsplit(result.stdout.strip())
                self.assertEqual(uri.scheme, "socks5")
                self.assertEqual(uri.hostname, host)
                self.assertEqual(uri.port, 1080)
                self.assertEqual(uri.username, "admin")
                self.assertTrue(unquote(uri.password) == password, "password must round-trip")
                self.assertEqual((uri.path, uri.query, uri.fragment), ("", "", ""))

    def test_public_endpoint_validation(self):
        for host, port, valid in (
            ("proxy.example", "80", True), ("::1", "65535", True),
            ("proxy.example", "0", False), ("proxy.example", "65536", False),
            ("proxy.example", "080", False), ("proxy.example/path", "1080", False),
            ("a@proxy.example", "1080", False), ("-proxy.example", "1080", False),
            ("999.1.1.1", "1080", False), ("proxy.example\nother", "1080", False),
        ):
            with self.subTest(host=host, port=port):
                result = run_shell('render_link "$1" "$2" admin long-valid-pass', host, port)
                self.assertEqual(result.returncode == 0, valid, result.stderr)
                if not valid:
                    self.assertEqual(result.stdout, "")

    def test_explicit_bind_is_used_without_public_ip_lookup(self):
        result = run_shell('curl() { exit 91; }; connection_host "::1"')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip(), "::1")

    def test_wildcard_lookup_checks_address_family_and_response(self):
        for bind, reply, valid in (
            ("0.0.0.0", "8.8.8.8", True), ("::", "2606:4700:4700::1111", True),
            ("0.0.0.0", "::1", False), ("::", "8.8.8.8", False),
            ("0.0.0.0", "0.0.0.0", False), ("::", "::", False),
            ("0.0.0.0", "<html>error</html>", False),
        ):
            with self.subTest(bind=bind, valid=valid):
                result = run_shell('''
reply=$2
curl() { printf '%s' "$reply"; }
connection_host "$1"
''', bind, reply)
                self.assertEqual(result.returncode == 0, valid, result.stderr)
                self.assertEqual(result.stdout.strip(), reply if valid else "")

    def test_lookup_failure_is_reported_without_an_address(self):
        result = run_shell('curl() { return 28; }; connection_host 0.0.0.0')
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(result.stdout, "")

    def test_existing_install_can_supply_link_credentials(self):
        parent = ROOT / ".test-artifacts" / secrets.token_hex(8)
        parent.mkdir(parents=True)
        password = secrets.token_hex(16) + ":@%/#?"
        config = {"services": [{"handler": {"auth": {"username": "admin", "password": password}}}]}
        # Match the format produced by the existing installer, including punctuation.
        (parent / "config.json").write_text(
            '  "auth": ' + json.dumps(config["services"][0]["handler"]["auth"]) + ',\n',
            encoding="utf-8",
        )
        (parent / "install.meta").write_text("format=1\nbind=0.0.0.0\nport=1080\n")
        result = run_shell('''
CONFIG="$1/config.json"; STATE="$1/install.meta"
load_link_config
render_link proxy.example 443 "$USERNAME" "$PASSWORD"
''', parent.as_posix())
        self.assertEqual(result.returncode, 0, result.stderr)
        uri = urlsplit(result.stdout.strip())
        self.assertEqual((uri.hostname, uri.port, uri.username), ("proxy.example", 443, "admin"))
        self.assertTrue(unquote(uri.password) == password, "stored password must round-trip")


if __name__ == "__main__":
    unittest.main()
