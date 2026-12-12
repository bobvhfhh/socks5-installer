# SOCKS5 安装器实施计划

**目标：** 发布可直接在 VPS 上使用的自包含安装器。

**架构：** POSIX sh 管理输入、官方发布包、受限配置与服务生命周期；Python 标准库测试通过子进程执行 shell，并对实际 gost 进程执行 SOCKS5 握手和 HTTP 转发。

**设计：** [design.md](design.md)

## 实施步骤

- [x] 先编写并运行 `tests/test_installer.py`：覆盖端口边界、非法用户名、弱密码、非法监听地址、架构选择、JSON 凭据保持、校验失败及无修改失败路径。
- [x] 实现 `install.sh` 的纯验证与配置生成，运行 `python -m unittest discover -s tests -v` 使对应测试通过。
- [x] 实现 Debian/Ubuntu 与 Alpine 依赖安装、官方归档下载、SHA-256 校验、专用账户、systemd/OpenRC 服务、状态与恢复归档卸载。
- [x] 编写 `tests/smoke.py`：启动本机 HTTP 服务，通过真实 gost 做 SOCKS5 用户名密码协商和转发，拒绝错误密码与匿名连接。
- [x] 编写 `.github/workflows/test.yml`：Ubuntu runner 验证 systemd 生命周期，Alpine 容器验证 OpenRC 生命周期；运行语法检查、ShellCheck、单元测试与真实协议测试。
- [x] 编写中文 README、MIT LICENSE、忽略规则；验证所有安装 URL 指向本仓库。
- [x] 执行代码审查、修复问题、运行验证，创建 `bobvhfhh/socks5-installer` 并推送；等待 Actions 结果并检查公开下载链接。
