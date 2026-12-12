# 持久管理命令与多代理管理实施计划

目标：重新登录 SSH 后运行 `socks5` 打开管理菜单，按监听端口添加、查看和删除代理。

设计：完整管理脚本安装到 `/usr/local/bin/socks5`，保留现有默认安装路径。新增代理使用 `socks5-gost-端口` 的独立配置、程序入口和服务；同版本程序通过硬链接复用文件内容。删除每条代理只操作对应路径，保留管理命令供再次添加。

约束：POSIX sh；Debian/Ubuntu systemd 与 Alpine OpenRC；旧版账号密码保持可读；凭据不出现在进程参数和普通日志中；删除前校验恢复归档；不覆盖其他软件的同名 `socks5` 命令。

1. 持久命令：修改 `install.sh`，增加 `install_manager [source]` 和 `setup`，新安装及菜单入口自动注册。`tests/test_manager.py` 验证独立执行、未知命令冲突和更新备份。
2. 多代理：增加实例路径选择、按端口查询、`add`、`remove --port`；现有 `link/restart/logs` 支持 `--port`。独立二进制入口使删除一条代理不影响其余实例。单元测试验证旧版记录选择、重名端口拒绝和路径校验。
3. 菜单与交付：菜单循环处理操作和错误，`0` 退出。更新 README、真实终端测试和生命周期测试，在全新登录 shell 中执行 `socks5`，检查添加多条代理、链接、删除与剩余代理转发。执行语法、ShellCheck、单元测试及 Ubuntu/Alpine CI，审查后推送 GitHub。
