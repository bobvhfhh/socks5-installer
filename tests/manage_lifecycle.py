"""Exercise the installed command in fresh login shells and independent services."""
import hashlib
import json
import os
from pathlib import Path
import secrets
import subprocess

from interactive_install import ROOT, check_link, run_terminal
from smoke import check_proxy


def run_command(*args, success=True):
    result = subprocess.run(["socks5", *args], cwd="/", capture_output=True)
    assert (result.returncode == 0) == success, "unexpected manager command result: " + args[0]
    return result


def verify_proxy(path):
    config = json.loads(Path(path).read_text())["services"][0]
    port = int(config["addr"].rsplit(":", 1)[1])
    auth = config["handler"]["auth"]
    check_proxy("127.0.0.1", port, auth["username"], auth["password"])
    return auth


def main():
    manager = Path("/usr/local/bin/socks5")
    assert manager.is_file() and os.access(manager, os.X_OK), "persistent command missing"
    assert manager.stat().st_uid == 0 and manager.stat().st_mode & 0o777 == 0o755
    original_config = Path("/etc/socks5-gost/config.json")
    original_hash = hashlib.sha256(original_config.read_bytes()).digest()
    # Simulate adopting an existing install with no registered command.
    artifacts = ROOT / ".test-artifacts" / secrets.token_hex(8)
    artifacts.mkdir(mode=0o700)
    manager.rename(artifacts / "previous-manager")
    setup = subprocess.run(["sh", str(ROOT / "install.sh"), "setup"], capture_output=True)
    assert setup.returncode == 0, "setup must adopt an existing installation"
    assert hashlib.sha256(original_config.read_bytes()).digest() == original_hash
    verify_proxy(original_config)
    password_file = artifacts / "password"
    password_file.write_text(secrets.token_hex(20))
    password_file.chmod(0o600)
    run_command("add", "--bind", "127.0.0.1", "--port", "21081", "--password-file", str(password_file))
    additional_config = Path("/etc/socks5-gost-21081/config.json")
    additional_hash = hashlib.sha256(additional_config.read_bytes()).digest()
    additional_auth = verify_proxy(additional_config)
    verify_proxy(original_config)
    run_command("add", "--port", "21081", "--password-file", str(password_file), success=False)
    assert hashlib.sha256(additional_config.read_bytes()).digest() == additional_hash
    assert hashlib.sha256(original_config.read_bytes()).digest() == original_hash
    # Each session starts a new login shell outside the checkout.
    output = run_terminal(["socks5"], prefix=["sh", "-lc"], workdir="/", prompts=[
        ("请选择:", "2\n"), ("请选择:", "99\n"), ("请选择:", "0\n"),
    ])
    assert b"21080" in output and b"21081" in output, "menu must list both instances"
    assert "本次操作未完成".encode() in output, "menu should recover from invalid input"
    run_terminal(["socks5"], prefix=["sh", "-lc"], workdir="/", prompts=[
        ("请选择:", "1\n"), ("监听端口（", "21082\n"),
        "用户名", "密码（回车随机生成", ("请选择:", "0\n"),
    ])
    verify_proxy("/etc/socks5-gost-21082/config.json")
    output = run_terminal(["socks5 link --port 21081 --host ::1"], prefix=["sh", "-lc"], workdir="/")
    check_link(output, "::1", 21081, additional_auth)
    run_terminal(["socks5"], prefix=["sh", "-lc"], workdir="/", prompts=[
        ("请选择:", "5\n"), ("请选择要操作的监听端口:", "21082\n"),
        ("输入 yes:", "yes\n"), ("请选择:", "0\n"),
    ])
    assert not Path("/etc/socks5-gost-21082").exists(), "menu deletion must remove selected config"
    assert not Path("/usr/local/bin/socks5-gost-21082").exists(), "menu deletion must remove selected binary entry"
    verify_proxy(original_config)
    verify_proxy(additional_config)
    if Path("/etc/alpine-release").exists():
        # The selected service is no longer enabled; the similarly named second
        # service remains in default. Deletion must not try to disable it again.
        subprocess.run(["rc-update", "del", "socks5-gost", "default"], check=True, capture_output=True)
    run_command("remove", "--port", "21080", "--yes")
    assert not original_config.exists(), "legacy default should be removable independently"
    run_command("restart", "--port", "21081")
    verify_proxy(additional_config)
    assert manager.is_file(), "management command must survive proxy deletion"
    print("PASS fresh login menu, existing-install adoption, multi-proxy add/link/delete and surviving proxy forwarding")


if __name__ == "__main__":
    main()
