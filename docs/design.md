# SOCKS5 安装器设计

面向 Debian 12+、Ubuntu 22.04+（systemd）与 Alpine 3.20+（OpenRC），使用 gost v3.3.3 提供带用户名密码认证的 SOCKS5 TCP 代理。安装器使用 POSIX sh，无需 Docker。

`install.sh` 是可单独下载执行的入口。它验证输入、下载官方归档并核对固定 SHA-256、生成 JSON 配置、创建专用系统账户、安装服务并验证运行状态。`status`、`restart`、`logs`、`uninstall` 管理同一个服务，直接运行显示中文菜单。

默认监听 `0.0.0.0:1080`，支持指定 IPv4 或 IPv6 地址。使用 1024–65535 端口以便非特权账户运行。密码通过终端隐藏输入或 `--password-file` 读取，保存在 root 和服务组可读的配置中。状态输出不显示密码。程序与服务名称采用 `socks5-gost`，避免覆盖其他 gost 安装。

安装前验证操作系统、服务管理器、架构、端口占用和目标路径。已经安装时拒绝覆盖。配置与恢复记录在同一文件系统暂存后整体发布，之后程序或服务安装失败时可以备份卸载再重试。卸载支持部分安装，创建并校验 root 可读的恢复归档后，只移除本安装器管理的固定路径。防火墙和 NAT 端口映射由用户按 README 设置。

核心下载来源为 go-gost/gost 官方 release；安装器自身独立实现，参考 xia-66/socks5-installer 的交互流程。仓库不包含真实服务器地址、认证凭据或本机配置。

验证包含 shell 语法、ShellCheck、输入与生命周期测试、真实 gost 的正确/错误密码与匿名连接测试，以及 GitHub Actions 中 Ubuntu/systemd 和 Alpine/OpenRC 的安装、重启、卸载测试。交付为 GitHub 仓库和安装命令；远端部署需要选定目标服务器。
