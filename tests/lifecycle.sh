#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
password_file=$(mktemp)
chmod 0600 "$password_file"
python3 -c 'import secrets; print(secrets.token_hex(20))' > "$password_file"
sh install.sh install --bind 127.0.0.1 --port 21080 --user ci-proxy --password-file "$password_file"
sh install.sh status
python3 tests/smoke.py
before=$(sha256sum /etc/socks5-gost/config.json)
if sh install.sh install --port 21080 --user ci-proxy --password-file "$password_file"; then
    echo 'FAIL duplicate install should be rejected' >&2
    exit 1
fi
[ "$before" = "$(sha256sum /etc/socks5-gost/config.json)" ]
[ "$(stat -c %a /etc/socks5-gost/config.json)" = 640 ]
sh install.sh restart
python3 tests/smoke.py
sh install.sh uninstall --yes
[ ! -e /etc/socks5-gost ]
[ ! -e /usr/local/bin/socks5-gost ]
if sh install.sh status; then exit 1; fi
backup=$(find /var/backups -name restore.tar.gz | head -n 1)
[ -n "$backup" ]
tar -tzf "$backup" >/dev/null
# Restore the actual archive, then verify service and protocol again.
tar -xzf "$backup" -C /
if [ -f /etc/alpine-release ]; then
    rc-update add socks5-gost default
    rc-service socks5-gost start
else
    systemctl daemon-reload
    systemctl enable --now socks5-gost
fi
python3 tests/smoke.py
sh install.sh uninstall --yes
# Reproduce a binary publication failure with all other filesystem operations real.
if SOCKS5_SOURCE_ONLY=1 sh -ec '
    . ./install.sh
    require_platform
    BIND=127.0.0.1; PORT=21080; USERNAME=ci-proxy
    PASSWORD=$(cat "$1")
    WORK_DIR=$(mktemp -d)
    printf binary > "$WORK_DIR/gost"
    install() { return 73; }
    publish_install
' test "$password_file"; then
    echo 'FAIL injected publication error should fail' >&2
    exit 1
fi
[ -f /etc/socks5-gost/install.meta ]
[ ! -e /usr/local/bin/socks5-gost ]
sh install.sh uninstall --yes
[ ! -e /etc/socks5-gost ]
python3 tests/interactive_install.py
python3 tests/smoke.py
python3 tests/manage_lifecycle.py
sh install.sh uninstall --yes
[ ! -e /etc/socks5-gost-21081 ]
sh -lc 'socks5 help' >/dev/null
echo 'PASS install, auth, duplicate protection, permissions, restart, backup, restore and partial uninstall'
