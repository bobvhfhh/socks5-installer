"""Install through a real terminal; verify defaults and displayed credentials."""
import errno
import json
import os
from pathlib import Path
import pty
import re
import select
import signal
import time

ROOT = Path(__file__).resolve().parents[1]


def main():
    pid, terminal = pty.fork()
    if pid == 0:
        os.chdir(ROOT)
        os.execlp("sh", "sh", "install.sh", "install", "--bind", "127.0.0.1", "--port", "21080")

    output = bytearray()
    prompts = ["用户名", "密码（" + "回车随机生成"]
    answered = 0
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
                if answered < len(prompts) and prompts[answered].encode() in output:
                    os.write(terminal, b"\n")
                    answered += 1
        else:
            raise AssertionError("interactive installation timed out")
        _, status = os.waitpid(pid, 0)
        completed = True
        # Never echo the terminal transcript: it includes the generated secret.
        assert os.waitstatus_to_exitcode(status) == 0, "interactive installation failed"
        assert answered == 2, "both default prompts must be answered"
        config = json.loads(Path("/etc/socks5-gost/config.json").read_text())
        auth = config["services"][0]["handler"]["auth"]
        assert auth["username"] == "admin", "Enter must select admin"
        assert re.fullmatch(r"[0-9a-f]{32}", auth["password"]), "expected 128-bit random password"
        assert auth["password"].encode() in output, "generated password must be shown after installation"
        success = output.find("SOCKS5 已启动".encode())
        secret = output.find(auth["password"].encode())
        assert 0 <= success < secret, "password must be displayed only after startup succeeds"
        generated = output.find("随机密码已生成".encode())
        dependencies = output.find("[2/4]".encode())
        assert 0 <= generated < dependencies < success, "acknowledge Enter before slow package operations"
        print("PASS real terminal: Enter selects admin and generates a displayed working password")
    finally:
        if not completed:
            os.kill(pid, signal.SIGTERM)
            os.waitpid(pid, 0)
        os.close(terminal)


if __name__ == "__main__":
    main()
