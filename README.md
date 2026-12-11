# NetFix v2 — Windows 网络急救工具

[![ci](https://github.com/Mistweir/NetFix/actions/workflows/ci.yml/badge.svg)](https://github.com/Mistweir/NetFix/actions/workflows/ci.yml)
[![docs](https://github.com/Mistweir/NetFix/actions/workflows/pages.yml/badge.svg)](https://mistweir.github.io/NetFix/)
[![license: MIT](https://img.shields.io/badge/license-MIT-2dd4bf)](LICENSE)
[![PowerShell](https://img.shields.io/badge/PowerShell-5.1%2B-5391FE)](https://learn.microsoft.com/powershell/)

[English summary](README.en.md) · [在线文档](https://mistweir.github.io/NetFix/) · [操作手册](docs/runbook.md) · [架构说明](docs/architecture.md) · [安全策略](SECURITY.md)

核心场景：**网卡 Code 56 / NET 类配置损坏 → 建立远程通道 → 修复 → 回滚**。

> 这不是“一键修好所有网络问题”的万能工具。它是一套**有明确故障树、每步可预览、每步可回滚**的救援脚本。第一次使用请先跑只读诊断。

## 目录

- [项目定位](#项目定位)
- [这次修掉了哪些“用不了”](#这次修掉了哪些用不了)
- [环境要求](#环境要求)
- [快速开始](#快速开始)
- [动作列表](#动作列表)
- [典型流程](#典型流程)
- [配置](#配置)
- [安全说明](#安全说明)
- [测试与打包](#测试与打包)
- [常见问题](#常见问题)
- [已知限制](#已知限制)
- [贡献与许可](#贡献与许可)

## 项目定位

**适合：**

- 自己的 Windows 电脑/测试机网络栈损坏（Code 56、NET 类配置为空、sshd 起不来）；
- 需要临时建立一条远程通道，把机器救回来；
- 需要在事后把改过的账户、防火墙、服务、静态 IP 干净地撤销。

**不适合：**

- 没有授权的第三方机器；
- 需要长期驻留、隐藏、绕过安全控制的场景；
- 希望完全无人值守、无需确认的批量操作。

## 这次修掉了哪些“用不了”

| 旧问题 | v2 处理 |
|---|---|
| 只认 `C:\Program Files\OpenSSH`，Win11 自带的 `System32\OpenSSH` 全部报“sshd.exe 不存在” | `Resolve-NetFixOpenSsh` 依次查 Program Files、System32、`Get-Command`、`sshd` 服务的 `PathName` |
| 缺 `bin\OpenSSH-Win64.zip` / `ssh\id_ed25519` 时安装和连接必然失败 | 系统组件 → `vendor\OpenSSH-Win64.zip` → Windows 可选功能；客户端缺失也会补装；密钥缺失自动生成 |
| 提权时丢参数，`-DryRun` 可能变成真执行；`-KeepSSH` 失效 | 提权统一走 `Get-NetFixElevationArguments`，所有绑定参数原样保留，并通过自测 |
| `Reinstall-NIC` 写死两个设备 InstanceId，换机器失效 | 自动发现所有 `CM_PROB_NEED_CLASS_CONFIG` 设备 |
| `Fix-NetClass` / `Repair-System` 写死 `oem28/oem52/oem61` | 解析 `pnputil /enum-drivers`，按 NET 类 GUID 动态发现 |
| `Restore-All` 依赖写死日期的 `.reg` 备份 | 所有写操作写入 `out\journal.jsonl`，回滚按日志倒序撤销；旧版可用 `-Legacy` / `-BackupFile` |
| `Setup-RemoteAccess` 的 ssh 自测没加 `BatchMode`，会卡在密码输入 | 自测改为读取 SSH banner；公钥测试统一 `BatchMode=yes` |
| `DirectServer` / `RemoteShell-Server` 无认证监听 `0.0.0.0` 并执行任意命令 | 随机令牌 + HMAC-SHA256 校验 + 启动确认；防火墙只放行本机实际网段 |
| `Tunnel-Link` 会杀掉所有 `ssh` 进程 | 只结束自己上一次记录的隧道 PID |
| 报告散落在脚本目录 | 每次运行固定生成 `out\runs\<时间戳>\`（日志、transcript、journal、备份、报告） |
| PowerShell 5.1 读取无 BOM UTF-8 中文乱码 | 所有 `.ps1/.psm1/.psd1` 统一 UTF-8 **with BOM**，由测试和 CI 强制 |
| 在 Wi-Fi / VMware / 幽灵网卡上设点对点 IP、防火墙网段写死 | 网卡分类排除 Wi-Fi/蓝牙/虚拟/WAN Miniport；防火墙按实际 IPv4 计算 CIDR |
| `repair-system` 把 `netio.sys`/`ndis.sys` 当成 `System32` 下的文件 | 改为检查 `System32\drivers` |

额外加固：

- `sshd_config` 写入 `AllowUsers <remoteUser>`，只允许救援账户登录。
- 远程账户创建前需要确认；命令通道启动前也需要确认。
- `run.json` 中的 `Token` 写为 `***`。
- 用户 profile 从 `ProfileList` 解析，不再假设 `C:\Users\<name>`。
- 安装 OpenSSH Server 时按需补装 OpenSSH Client。
- `reinstall-nic` 检查 Windows 10 1903+ 的 `pnputil /remove-device` 支持。
- GitHub CI 运行自测、PSScriptAnalyzer 和打包。

## 环境要求

- Windows 10 1903+ 或 Windows 11
- Windows PowerShell **5.1**（不需要 PowerShell 7，不依赖 Pester）
- 管理员权限（大部分修复/通道动作需要；只读诊断不需要）
- 可选：官方 `OpenSSH-Win64.zip` 放在 `vendor\`，用于完全离线安装 OpenSSH Server

## 快速开始

1. 从 GitHub Releases 下载 `NetFix-2.0.0.zip`，解压到 U 盘或本地目录。
2. 在故障机上双击 `NetFix.cmd`。
3. 先选 `diagnose`（只读），根据报告里的“下一步建议”继续。
4. 对任何修复动作，先加 `-DryRun` 看它准备做什么：

```powershell
cd E:\NetFix
powershell -NoProfile -ExecutionPolicy Bypass -File .\netfix.ps1 -Action netclass -Stage rebuild -DryRun
```

5. 去掉 `-DryRun` 执行；破坏性动作会要求输入 `YES`。
6. 收尾时查看并执行回滚：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\netfix.ps1 -Action rollback -DryRun
powershell -NoProfile -ExecutionPolicy Bypass -File .\netfix.ps1 -Action rollback
```

## 动作列表

| id | 角色 | 风险 | 说明 |
|---|---|---|---|
| `diagnose` | 故障机 | 只读 | 网卡 / PNP / NET 类 / OpenSSH / 连通性，生成报告 |
| `netclass` | 故障机 | 修复 | `-Stage analyze\|scan\|rebuild\|drivers\|all`；支持 `-DryRun` |
| `reinstall-nic` | 故障机 | 修复 | 自动发现 Code 56 设备并卸载重装（Win10 1903+） |
| `repair-system` | 故障机 | 修复 | sfc / DISM / 动态驱动重装（长时间） |
| `net-reset` | 故障机 | 破坏性 | `netcfg -d`，所有网卡会暂时消失，必须重启 |
| `setup-ssh` | 故障机 | 修复 | 查找/安装 OpenSSH、配置、账户、密钥、防火墙 |
| `ssh-service` | 故障机 | 修复 | 注册/修正 sshd 服务，授予认证特权 |
| `ssh-task` | 故障机 | 修复 | 计划任务 + SYSTEM 运行 sshd |
| `fallback` | 故障机 | 修复 | 重启网卡、PnP 扫描、必要时静态 IP |
| `bth-link` | 故障机 | 通道 | 蓝牙 PAN；防火墙按真实蓝牙网段 |
| `direct-server` | 故障机 | 通道 | 局域网命令通道，令牌认证 + 启动确认 |
| `tunnel` | 故障机 | 通道 | serveo / localhost.run 反向隧道 |
| `shell-server` | 故障机 | 通道 | 命令通道 + 可选公网隧道 |
| `rollback` | 故障机 | 修复 | 按 journal 回滚；`-KeepSSH` 保留账户和服务 |
| `probe` | 协助机 | 只读 | 链路/网段/端口/私钥探测 |
| `connect` | 协助机 | 只读 | SSH 连接故障机 |
| `shell-client` | 协助机 | 只读 | 命令通道客户端 |

查看完整列表：

```powershell
.\netfix.ps1 -List
```

## 典型流程

### A. 网卡 Code 56 / NET 类损坏

```powershell
.\netfix.ps1 -Action diagnose
.\netfix.ps1 -Action netclass -Stage analyze
.\netfix.ps1 -Action netclass -Stage scan
.\netfix.ps1 -Action netclass -Stage rebuild -DryRun
.\netfix.ps1 -Action netclass -Stage rebuild
```

仍不行再按破坏性递增：`netclass -Stage drivers` → `reinstall-nic` → `repair-system` → `net-reset`（最后手段）。

### B. 建立远程访问

```powershell
.\netfix.ps1 -Action setup-ssh
```

完成后会打印：

- 本机所有可用 IPv4；
- SSH 端口和用户名；
- 随机密码（只显示一次，不写入日志）；
- 私钥路径（`ssh\id_ed25519`）；
- 协助机连接命令。

服务起不来：

```powershell
.\netfix.ps1 -Action ssh-service
# 还不行
.\netfix.ps1 -Action ssh-task
```

### C. 没有可用网络

- 蓝牙：`.\netfix.ps1 -Action bth-link`
- 同网段直连：`.\netfix.ps1 -Action direct-server`
- 有互联网但不同网段：`.\netfix.ps1 -Action tunnel`

### D. 协助机

```powershell
.\netfix.ps1 -Action probe
.\netfix.ps1 -Action connect -Target 10.95.218.143 -Port 2222
.\netfix.ps1 -Action shell-client -HostName 10.95.218.143 -Port 4444 -Token <令牌> -Command "hostname"
```

## 配置

默认值在 `config\netfix.default.json`。本机覆盖写到 `config\netfix.local.json`（已被 `.gitignore` 忽略）：

```json
{
  "linkNet": "192.168.137",
  "linkOctet": 2,
  "sshdPort": 2222,
  "shellPort": 4444,
  "remoteUser": "netfix",
  "firewallScopeToLinkNet": true
}
```

也可以运行时指定：

```powershell
.\netfix.ps1 -Action setup-ssh -Config D:\netfix.local.json
```

## 安全说明

完整策略见 [SECURITY.md](SECURITY.md)。三个要点：

1. **只在自己的或明确授权的机器上使用。**
2. `direct-server` / `shell-server` 本质是**远程代码执行**。它们需要令牌、启动确认和网段防火墙，但不是沙箱；用完立即关闭并回滚。非交互/自动化运行时必须显式加 `-Yes`，否则确认会取消。
3. 隧道是第三方中转，流量经过对方服务器；只用于临时救援。

其他行为：

- 不再使用旧的固定密码 `Fix@2026#Net`；`setup-ssh` 每次生成随机密码，只打印到控制台。
- `run.json` 中的 `Token` 会写成 `***`。
- SSH 私钥、`out\`、`config\netfix.local.json` 都不会进入发布包。
- 无遥测、无外传报告；只有动作显式发起的网络请求。

## 仓库结构

```
NetFix/
├─ NetFix.cmd                 # 双击入口
├─ netfix.ps1                 # 菜单 / -Action / -List / 提权
├─ src/
│  ├─ NetFix.psd1/.psm1
│  ├─ module/                 # 配置、日志、网络、OpenSSH、journal、通道协议
│  └─ actions/
│     ├─ actions.psd1         # 动作清单
│     ├─ faulty/              # 故障机动作
│     └─ helper/              # 协助机动作
├─ config/                    # 配置（local 覆盖不入库）
├─ docs/                      # runbook / architecture / transports / publishing
├─ tests/                     # 无 Pester 依赖的自测
├─ tools/build.ps1            # 打包 ZIP + SHA256
├─ ssh/                       # 运行时生成密钥（不入库）
├─ vendor/                    # 可选 OpenSSH-Win64.zip
├─ out/                       # 运行产物（不入库）
└─ .github/                   # CI / Release / Issue / PR 模板
```

## 测试与打包

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Invoke-Tests.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\build.ps1
```

测试覆盖：

- 所有脚本语法、UTF-8 BOM；
- 动作清单 schema、id 唯一、函数存在；
- 已批准 PowerShell 动词；
- 配置合并、CIDR、HMAC 帧、随机密码/令牌；
- journal 读写、回滚 dry-run；
- 提权参数保留（`-DryRun`、`-KeepSSH`、`-BackupFile` 等）；
- `run.json` 不泄漏 token；
- 网卡分类不把 Wi-Fi/蓝牙/虚拟网卡当成有线；
- 仓库元数据文件存在。

CI 在 `windows-latest` 上运行同一套测试 + PSScriptAnalyzer + 打包，见
`.github/workflows/ci.yml`。

## 常见问题

**Q: 为什么必须先跑 `diagnose`？**
它会区分“PnP 报 Code 56”“NET 类配置为空”“OpenSSH 没装”“只是没链路”等不同原因。直接跑 `net-reset` 会掩盖真正的问题。

**Q: `-DryRun` 真的不会改东西吗？**
所有写操作前置检查 `$Context.DryRun`，不会写注册表、账户、防火墙、服务或 journal。`setup-ssh -DryRun` 在未安装 OpenSSH 的机器上只显示“将安装”，不会安装。

**Q: 提权后参数还在吗？**
在。`Get-NetFixElevationArguments` 会把所有绑定参数重建到子进程命令行；自测覆盖了 `-DryRun`、`-Yes`、`-KeepSSH`、`-Port`、`-Stage`、`-BackupFile`、`-Config`。

**Q: `rollback` 默认保留 SSH 吗？**
不保留。默认撤销服务、计划任务和临时账户；需要保留时加 `-KeepSSH`。

**Q: 为什么没有内置 OpenSSH 二进制？**
项目不打包第三方二进制。优先用 Windows 自带可选功能；离线场景请把官方 `OpenSSH-Win64.zip` 放到 `vendor\OpenSSH-Win64.zip`。

**Q: 连不上怎么办？**
协助机先跑 `probe`，确认同网段、TCP 端口和 banner；故障机跑 `diagnose` 看 sshd 是否监听、是否被其他进程占用端口。

**Q: 报告在哪？**
`out\runs\<时间戳>\`：`log.txt`、`transcript.txt`、`journal.jsonl`、`reports\`、`backup\`。分享前请脱敏。

## 已知限制

- `net-reset`（`netcfg -d`）是破坏性操作，必须重启；不要在远程且没有备用通道时执行。
- `reinstall-nic` 依赖 Windows 10 1903+ 的 `pnputil /remove-device`。
- `sfc` / `DISM` / 驱动重装耗时较长，CI 无法完整覆盖。
- 命令通道不是沙箱；令牌泄漏等于把机器交出去。
- 公共中转可能限流或被屏蔽。
- 只验证了 Windows 10/11 + PowerShell 5.1；PowerShell 7 未作为目标平台测试。
- 破坏性路径无法在 CI 中执行，发布前请在 VM 快照中验证。

## 贡献与许可

- 贡献指南：[CONTRIBUTING.md](CONTRIBUTING.md)
- 安全问题：[SECURITY.md](SECURITY.md)
- 许可证：[MIT](LICENSE)

如果这个项目帮你救回了一台机器，欢迎补充你的故障树和 `diagnose` 报告（记得脱敏）。
