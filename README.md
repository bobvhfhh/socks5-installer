# SOCKS5 一键安装与管理

在 VPS 上部署带用户名密码认证的 SOCKS5 代理。提供中文菜单、开机自启、状态、重启、日志与备份卸载。支持 **Debian 12+ / Ubuntu 22.04+（systemd）** 和 **Alpine 3.20+（OpenRC）**，支持 x86_64、ARM64、ARMv7、32 位 x86。

协议核心使用 [gost v3.3.3](https://github.com/go-gost/gost/releases/tag/v3.3.3)，安装器独立实现。选型对比与来源见 [方案调研](docs/research.md)。

## 安装

在目标 VPS 以 root 运行。先准备 curl：

```sh
# Debian / Ubuntu
apt-get update && apt-get install -y curl ca-certificates

# Alpine
apk add --no-cache curl ca-certificates
```

下载到本机后进入菜单：

```sh
curl --proto '=https' -fsSL https://raw.githubusercontent.com/bobvhfhh/socks5-installer/main/install.sh -o /root/socks5-install.sh
sh /root/socks5-install.sh
```

选 `1` 安装，默认监听 `0.0.0.0:1080`。用户名和密码都可以直接按回车：

```text
用户名（默认 admin，回车使用）:
密码（回车随机生成，或输入 12–128 位密码，不回显）:
```

用户名留空使用 `admin`，密码留空则从系统随机源生成 32 位随机密码，安装成功后显示在当前终端，请保存用于客户端连接。也可以自行输入用户名和密码。

安装成功后还会显示可复制的连接链接，格式为 `socks5://用户名:密码@地址:端口`。密码中的特殊字符会自动进行 URL 编码，IPv6 地址会加方括号。

提交密码后会立即确认，并依次显示环境检查、依赖安装、程序下载、服务启动四个阶段。软件源下载和包管理器输出会直接显示；APT 单次 HTTP/HTTPS 连接超时为 30 秒，失败最多重试 2 次，安装时最多等待包管理器锁 60 秒。

需要指定端口或 IPv6 时：

```sh
sh /root/socks5-install.sh install --port 20080 --user proxy
sh /root/socks5-install.sh install --bind :: --port 20080 --user proxy
```

自定义密码通过终端隐藏输入，长度 12–128 位，支持 ASCII 可见字符，空格、双引号和反斜杠除外。用户名允许 1–32 位字母、数字、点、下划线、短横线。监听端口范围为 1024–65535。

自动化部署使用已有的、仅管理员可读的单行密码文件：

```sh
sh /root/socks5-install.sh install --port 20080 --user proxy --password-file /root/proxy-password.txt
```

下载归档使用仓库内固定的 SHA-256 核验。服务运行在专用 `socks5-gost` 系统账户下，密码保存在 `/etc/socks5-gost/config.json`（root 所有、服务组可读，0640），进程参数只包含配置文件路径。

## 客户端与端口

| 客户端项目 | 填写内容 |
| --- | --- |
| 类型 | SOCKS5 |
| 地址 | VPS 的公网 IP 或域名 |
| 端口 | 安装时设置的 TCP 端口 |
| 用户名 / 密码 | 安装时设置的值 |

在服务商安全组和已有防火墙中允许所选 TCP 端口。NAT 小鸡需在服务商面板设置：**公网 TCP 端口 → 小鸡内网 IP:监听端口**，客户端填写公网地址和公网端口。

已安装的机器可从菜单选择 `6) 连接链接`，或运行：

```sh
sh /root/socks5-install.sh link
# NAT 小鸡：填写服务商提供的公网地址和映射端口
sh /root/socks5-install.sh link --host 你的公网IP或域名 --public-port 你的公网端口
```

`link` 读取现有账号密码，指定公网地址和端口只影响本次显示的链接。旧版安装的机器更新脚本后也可以直接使用此命令。

监听 `0.0.0.0` 或 `::` 时，通过 HTTPS 向 ipify 查询对应地址族的出口 IP，最多等待 5 秒；指定监听 IP 时直接使用该地址。查询失败时显示以 `your-server.example` 为地址的模板，需替换成实际公网地址。NAT 的入站公网地址和映射端口以服务商面板为准。

完整链接包含密码，只显示在当前交互终端，重定向的输出和无终端的自动化安装不会输出链接。支持该 URI 格式的客户端可直接导入，也可按上表手动填写。

默认 `0.0.0.0` 接受 IPv4 入站；IPv6 入站使用 `--bind ::` 或指定 IPv6 地址。`::` 是否同时接受 IPv4 由系统的双栈设置决定。代理的出口地址由 VPS 路由决定；IPv6 单栈机器访问 IPv4 目标需要服务商提供相应出口能力。

本项目启用 SOCKS5 TCP CONNECT（适用于网页、下载、程序代理），关闭 UDP ASSOCIATE 与 BIND。普通 SOCKS5 的认证和应用流量没有传输加密；需要加密时应通过 SSH 或 VPN 连接。不要将 SOCKS5 密码用于 SSH 或其他账户。

外部客户端测试（curl 会提示输入代理密码）：

```sh
curl --socks5-hostname '公网地址:公网端口' --proxy-user proxy https://api.ipify.org
```

`--socks5-hostname` 让代理解析目标域名。返回的 IP 应为该 VPS 的网络出口。

## 管理

```sh
sh /root/socks5-install.sh status
sh /root/socks5-install.sh link
sh /root/socks5-install.sh restart
sh /root/socks5-install.sh logs
sh /root/socks5-install.sh uninstall
```

直接运行脚本也可以从菜单操作。重复安装会被拒绝，避免覆盖现有凭据。改端口、密码或升级前，可备份卸载后重新安装。安装中程序复制或服务启动失败时，同样可用 `uninstall` 备份清理已有产物后重试。

卸载会先在 `/var/backups/socks5-gost.随机后缀/restore.tar.gz` 保存程序、配置和服务文件，并逐文件校验 SHA-256，再停止服务并删除这些固定路径。归档包含密码，目录权限 0700；服务账户及日志保留。恢复时以 root 解压并重新启用对应服务：

```sh
tar -xzf /var/backups/socks5-gost.实际后缀/restore.tar.gz -C /
# Debian / Ubuntu
systemctl daemon-reload
systemctl enable --now socks5-gost
# Alpine
rc-update add socks5-gost default
rc-service socks5-gost start
```

systemd 日志使用系统 journal；OpenRC 日志在 `/var/log/socks5-gost.log` 和 `/var/log/socks5-gost.err`，长期运行时可交给现有 logrotate 管理。安装工作目录保留在提示的 `/tmp/socks5-gost-download.*` 路径用于诊断，目录仅 root 可读，其中可能包含凭据配置；配置发布前中断还可能留下 `/etc/.socks5-gost-stage.*` 目录。

连接超时时，先查看 `status` 和 `logs`，再检查监听端口、安全组、防火墙和 NAT 映射。账户认证失败时检查客户端用户名密码。下载校验失败时安装器停止，不会执行该归档中的程序。

## 验证

```sh
sh -n install.sh
python3 -m unittest discover -s tests -v
python3 tests/smoke.py --binary /path/to/gost
```

GitHub Actions 对 Ubuntu/systemd 与 Alpine/OpenRC 执行安装、真实 SOCKS5 认证及转发、重启、备份恢复及半安装卸载测试。另执行 ShellCheck 与输入校验测试。[已执行的环境与结果](docs/verification.md)。

## 来源与许可

参考 [xia-66/socks5-installer](https://github.com/xia-66/socks5-installer) 的部署需求，独立编写本项目的安装与服务管理逻辑。gost 由 [go-gost](https://github.com/go-gost/gost) 维护，遵循其自身许可。本仓库安装器使用 [MIT License](LICENSE)。
