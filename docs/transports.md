# 远程通道对比

| 通道 | 依赖 | 认证 | 适用 | 风险 |
|---|---|---|---|---|
| SSH 直连 | OpenSSH Server | 密码/公钥 | 同网段、点对点、蓝牙 PAN | 低；注意端口和防火墙范围 |
| 蓝牙 PAN + SSH | 蓝牙配对 + 网络共享 | 同上 | 所有网卡都坏、蓝牙正常 | 低；速度慢 |
| 局域网直连命令通道 | 无需 sshd | HMAC 令牌 | 同网段，sshd 完全起不来 | 中；令牌即权限 |
| 反向隧道 + SSH | sshd + 公网中转 | 密码/公钥 | 不同网段但有互联网 | 中；流量经第三方 |
| 命令通道 + 隧道 | ssh 客户端 + 公网中转 | HMAC 令牌 | 不同网段且 sshd 不可用 | 中高；第三方 + 远程执行 |

## 建议顺序

1. **同网段**：SSH 直连。
2. **同网段但 sshd 坏了**：`direct-server`（令牌）。
3. **所有 PCI/USB 网卡 Code 56**：`bth-link`（蓝牙 PAN）。
4. **不同网段且有互联网**：`tunnel`。
5. **不同网段 + sshd 不可用**：`shell-server -Relay serveo.net`。

## 安全边界

- 所有监听端口都尽量通过防火墙限制到本机实际网段；`direct-server` / `shell-server` 会先探测本机 IPv4 并计算 CIDR。
- 命令通道启动前需要人工确认（除非 `-Yes`）；令牌写入 `run.json` 时替换为 `***`。
- 命令通道协议：`base64(命令).HMAC-SHA256(token, base64) + LF`；服务端校验失败直接拒绝。
- 令牌由 `RNGCryptoServiceProvider` 生成，只打印到控制台，不写入日志。
- SSH 通道的 `sshd_config` 会写入 `AllowUsers <remoteUser>`，只允许该救援账户登录。
- 隧道是第三方服务，只应临时使用；完成后关闭窗口并运行 `rollback`。
- 不要在没有授权的机器上使用；只用于自己的设备或明确授权的救援。
