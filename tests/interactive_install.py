"""Install through a real terminal; verify defaults and displayed credentials."""
import errno
import json
import os
from pathlib import Path
import pty
import re
import select
import signal
import subprocess
import time
from urllib.parse import unquote, urlsplit

ROOT = Path(__file__).resolve().parents[1]


def run_terminal(args, prompts=(), redirect_output=None, prefix=None, workdir=None):
    pid, terminal = pty.fork()
    if pid == 0:
        os.chdir(workdir or ROOT)
        if redirect_output is not None:
            with redirect_output.open("wb") as stream:
                os.dup2(stream.fileno(), 1)
                os.dup2(stream.fileno(), 2)
        command = list(prefix or ["sh", str(ROOT / "install.sh")]) + list(args)
        os.execvp(command[0], command)

    output = bytearray()
    answered = 0
    consumed = 0
    deadline = time.monotonic() + 300
    completed = False
    try:
        while time.monotonic() < deadline:
            ready, _, _ = select.select([terminal], [], [], 1)
            if ready:
                try:
                    chunk = os.read(terminal, 65536)
                except OSError as error:
                    if error.errno != errno.EIO:
                        raise
                    break
                if not chunk:
                    break
                output.extend(chunk)
                if answered < len(prompts):
                    prompt = prompts[answered]
                    needle, answer = prompt if isinstance(prompt, tuple) else (prompt, "\n")
                    position = output.find(needle.encode(), consumed)
                    if position >= 0:
                        consumed = position + len(needle.encode())
                        os.write(terminal, answer.encode())
                        answered += 1
        else:
            raise AssertionError("interactive command timed out")
        _, status = os.waitpid(pid, 0)
        completed = True
        # Never echo the terminal transcript: it includes the generated secret.
        assert os.waitstatus_to_exitcode(status) == 0, "interactive command failed"
        assert answered == len(prompts), "all prompts must be answered"
        return output
    finally:
        if not completed:
            os.kill(pid, signal.SIGTERM)
            os.waitpid(pid, 0)
        os.close(terminal)


def check_link(output, host, port, auth):
    links = re.findall(rb"socks5://[^\s]+", output)
    assert len(links) == 1, "expected exactly one connection URL"
    uri = urlsplit(links[0].decode())
    assert (uri.hostname, uri.port) == (host, port), "wrong connection endpoint"
    assert unquote(uri.username) == auth["username"], "wrong connection username"
    assert unquote(uri.password) == auth["password"], "wrong connection password"


def main():
    output = run_terminal(
        ["install", "--bind", "127.0.0.1", "--port", "21080"],
        prompts=["用户名", "密码（" + "回车随机生成"],
    )
    config = json.loads(Path("/etc/socks5-gost/config.json").read_text())
    auth = config["services"][0]["handler"]["auth"]
    assert auth["username"] == "admin", "Enter must select admin"
    assert re.fullmatch(r"[0-9a-f]{32}", auth["password"]), "expected 128-bit random password"
    success = output.find("SOCKS5 已启动".encode())
    secret = output.find(auth["password"].encode())
    assert 0 <= success < secret, "password must be displayed only after startup succeeds"
    generated = output.find("随机密码已生成".encode())
    dependencies = output.find("[2/4]".encode())
    assert 0 <= generated < dependencies < success, "acknowledge Enter before slow package operations"
    check_link(output, "127.0.0.1", 21080, auth)
    assert output.find(b"socks5://") > success, "URL must appear only after successful startup"
    # Read existing credentials, override NAT endpoint, and keep the URL out of logs.
    artifacts = ROOT / ".test-artifacts"
    artifacts.mkdir(exist_ok=True)
    log = artifacts / "link-output.log"
    output = run_terminal(
        ["link", "--host", "proxy.example", "--public-port", "443"], redirect_output=log,
    )
    check_link(output, "proxy.example", 443, auth)
    assert auth["password"].encode() not in log.read_bytes(), "password must stay out of redirected logs"
    assert b"socks5://" not in log.read_bytes(), "URL must stay out of redirected logs"
    output = run_terminal(["link", "--host", "::1"])
    check_link(output, "::1", 21080, auth)
    detached = subprocess.run(
        ["sh", "install.sh", "link"], cwd=ROOT, capture_output=True, start_new_session=True,
    )
    assert detached.returncode == 0, "detached command should explain how to view the URL"
    assert auth["password"].encode() not in detached.stdout + detached.stderr, "detached logs must omit password"
    assert b"socks5://" not in detached.stdout + detached.stderr, "detached logs must omit URL"
    print("PASS real terminal: default credentials, install URL, existing-install URL, IPv6, NAT and private output")


if __name__ == "__main__":
    main()
