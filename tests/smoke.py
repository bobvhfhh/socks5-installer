"""Real SOCKS5 protocol checks against a supplied binary or installed service."""
import argparse
import http.server
import json
import os
from pathlib import Path
import secrets
import socket
import struct
import subprocess
import threading
import time

ROOT = Path(__file__).resolve().parents[1]


def exact(sock, size):
    result = b""
    while len(result) < size:
        part = sock.recv(size - len(result))
        if not part:
            raise AssertionError("unexpected EOF")
        result += part
    return result


def login(host, port, username, password, accepted=True):
    sock = socket.create_connection((host, port), timeout=5)
    sock.sendall(b"\x05\x01\x02")
    assert exact(sock, 2) == b"\x05\x02", "server must require password auth"
    user, secret = username.encode(), password.encode()
    sock.sendall(b"\x01" + bytes([len(user)]) + user + bytes([len(secret)]) + secret)
    reply = exact(sock, 2)
    assert (reply == b"\x01\x00") == accepted, "unexpected authentication result"
    return sock


class Endpoint(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200)
        self.send_header("Content-Length", "21")
        self.end_headers()
        self.wfile.write(b"socks5-forwarding-ok\r\n")

    def log_message(self, *args):
        pass


def check_proxy(host, port, username, password):
    with socket.create_connection((host, port), timeout=5) as sock:
        sock.sendall(b"\x05\x01\x00")
        assert exact(sock, 2) == b"\x05\xff", "anonymous access must fail"
    print("PASS anonymous access rejected")
    with login(host, port, username, secrets.token_hex(16), accepted=False):
        pass
    print("PASS wrong password rejected")
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Endpoint)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        # A domain-form SOCKS request verifies server-side hostname resolution.
        with login(host, port, username, password) as sock:
            name = b"localhost"
            sock.sendall(b"\x05\x01\x00\x03" + bytes([len(name)]) + name + struct.pack("!H", server.server_port))
            header = exact(sock, 4)
            assert header[:2] == b"\x05\x00", f"CONNECT failed: {header!r}"
            if header[3] == 1:
                exact(sock, 4)
            elif header[3] == 4:
                exact(sock, 16)
            else:
                exact(sock, exact(sock, 1)[0])
            exact(sock, 2)
            sock.sendall(b"GET / HTTP/1.0\r\nHost: localhost\r\n\r\n")
            response = b""
            while True:
                chunk = sock.recv(4096)
                if not chunk:
                    break
                response += chunk
            assert b"200 OK" in response and b"socks5-forwarding-ok" in response
        print("PASS authenticated CONNECT, DNS and HTTP forwarding")
        for command in (2, 3):
            with login(host, port, username, password) as sock:
                sock.sendall(bytes([5, command, 0, 1]) + b"\x00" * 6)
                assert exact(sock, 2)[1] != 0, "BIND/UDP must remain disabled"
        print("PASS BIND and UDP requests rejected")
    finally:
        server.shutdown()
        server.server_close()
        thread.join()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--binary")
    parser.add_argument("--config", default="/etc/socks5-gost/config.json")
    args = parser.parse_args()
    process = None
    log = None
    if args.binary:
        # Artifacts are ignored by git. Random credentials never appear in logs.
        artifacts = ROOT / ".test-artifacts" / secrets.token_hex(8)
        artifacts.mkdir(parents=True, mode=0o700)
        with socket.socket() as probe:
            probe.bind(("127.0.0.1", 0))
            port = probe.getsockname()[1]
        env = dict(os.environ, SOCKS5_SOURCE_ONLY="1", TEST_PASSWORD=secrets.token_hex(20))
        shell = os.environ.get("TEST_SHELL", "sh")
        rendered = subprocess.run(
            [shell, "-c", '. ./install.sh; render_config 127.0.0.1 ' + str(port) + ' smoke "$TEST_PASSWORD"'],
            cwd=ROOT, env=env, check=True, capture_output=True,
        ).stdout
        config = artifacts / "config.json"
        config.write_bytes(rendered)
        config.chmod(0o600)
        log = (artifacts / "gost.log").open("wb")
        process = subprocess.Popen([str(Path(args.binary).resolve()), "-C", str(config)], stdout=log, stderr=log)
    else:
        config = Path(args.config)
    settings = json.loads(config.read_text())["services"][0]
    host, port = settings["addr"].rsplit(":", 1)
    host = host.strip("[]")
    if host == "0.0.0.0":
        host = "127.0.0.1"
    elif host == "::":
        host = "::1"
    credentials = settings["handler"]["auth"]
    try:
        deadline = time.monotonic() + 15
        while True:
            try:
                with socket.create_connection((host, int(port)), timeout=1):
                    break
            except OSError:
                if time.monotonic() > deadline:
                    raise
                time.sleep(0.1)
        check_proxy(host, int(port), credentials["username"], credentials["password"])
    finally:
        if process:
            process.terminate()
            process.wait(timeout=10)
            log.close()


if __name__ == "__main__":
    main()
