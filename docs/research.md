# SOCKS5 部署方案调研

调研日期：2026-12-12。目标是给个人 VPS 部署带认证、可开机自启、容易维护的 SOCKS5 服务，并兼顾 Alpine 与常见 Debian/Ubuntu 系统。

| 方案 | 适用条件 | 对本项目的影响 |
| --- | --- | --- |
| OpenSSH `ssh -D` | 临时使用、客户端有 SSH、需要加密 | VPS 通常已有 SSH；客户端须保持隧道连接，认证方式是 SSH，不是独立 SOCKS5 账号密码 |
| MicroSocks | 功能单一、资源紧张，TCP 足够 | C 实现精简，原生 IPv4/IPv6/DNS；官方说明没有 UDP，认证通过命令参数配置 |
| Dante | 需要完整访问规则、系统/PAM 认证 | 配置入口和出口及 IPv4/IPv6 规则；常规用户名认证与系统账户关联 |
| 3proxy | 多用户、ACL、限速和流量管理 | C 实现，功能完整；适合需要精细代理策略的部署。跨发行版需处理软件包差异或构建 |
| gost v3 | 需要独立账号、跨架构分发和简单安装 | 官方提供 Linux 多架构归档、文件配置、用户名密码认证；Go 运行时的资源开销高于精简 C 程序 |

## 选择与实现

本次选择 gost v3.3.3，主要依据是官方多架构程序可以直接分发，Alpine 和 Debian/Ubuntu 无需各自编译，认证配置与系统账户分离。内核复用成熟开源程序，安装器承担输入检查、下载校验、配置权限、服务生命周期和诊断。

版本与 SHA-256 固定在代码中，不根据每次联网结果自动升级，便于复现。更新版本需要核对官方发布资产并重新跑真实协议测试。

第一版聚焦 TCP CONNECT。普通网页、下载和程序代理可以使用；UDP ASSOCIATE 还涉及动态 UDP 中继端口、NAT 公网地址与客户端兼容性，不能只开放 TCP 1080 就宣称支持。gost 的 UDP 与 BIND 功能在配置中显式关闭。

若机器内存极少且仅需要 TCP，优先考虑 MicroSocks；若需求发展为多用户配额、限速和 ACL，则优先评估 3proxy。没有实测的数据不作内存占用或吞吐量承诺。

## 官方资料

- [OpenSSH ssh 手册（-D 动态转发）](https://man.openbsd.org/ssh#D)
- [MicroSocks README（功能、认证参数与资源设计）](https://github.com/rofl0r/microsocks)
- [Dante 认证方式](https://inet.no/dante/doc/latest/config/auth_pam.html)
- [Dante 用户名认证与系统账户](https://www.inet.no/dante/doc/latest/config/auth_username.html)
- [Dante IPv6 配置](https://inet.no/dante/doc/latest/config/ipv6.html)
- [3proxy 配置手册](https://3proxy.org/doc/man5/3proxy.cfg.5.html)
- [3proxy 部署说明](https://github.com/3proxy/3proxy/wiki/How-To)
- [gost SOCKS5 协议配置](https://gost.run/en/tutorials/protocols/socks/)
- [gost 用户认证](https://gost.run/en/concepts/auth/)
- [gost v3.3.3 官方发布资产与校验值](https://github.com/go-gost/gost/releases/tag/v3.3.3)

## 部署实践交叉参考

- [Linux VPS 上的代理部署与拒绝访问测试](https://www.itechguides.com/how-to-set-up-your-own-proxy-server-on-a-linux-vps/)：讨论 Dante、3proxy、访问规则和日常管理。
- [VPS 上使用 3proxy 与 Dante](https://vds.guru/blog/post/how-to-set-up-a-socks5-proxy-server-on-a-vps-with-3proxy-and-dante/)：展示独立代理与 SSH 动态转发的配置场景。

这些教程用于确认常见部署模式，功能与配置语法以官方资料为依据。
