# Changelog

## 2.0.0 — 2026-12-11

### 重构
- 统一入口 `NetFix.cmd` / `netfix.ps1`，动作清单 `src/actions/actions.psd1`。
- 公共模块：配置、日志、运行目录、提权、网络、OpenSSH、journal、命令通道协议。
- 角色分离：故障机动作 / 协助机动作。
- 所有脚本统一 UTF-8 with BOM（PowerShell 5.1 中文要求）。

### 修复
- OpenSSH 位置：支持 `System32\OpenSSH`、`Get-Command`、服务 `PathName`。
- 离线安装：`vendor\OpenSSH-Win64.zip` + Windows 可选功能。
- 自动生成 SSH 密钥；无公钥时 `-KeyOnly` 自动回退密码，避免锁死。
- 提权不再丢参数（`-DryRun`、`-Yes`、`-BackupFile`、`-KeepSSH`、`-Config` 等）。
- Code 56 设备动态发现；不再写死 InstanceId。
- NET 驱动动态发现；不再写死 `oem28/oem52/oem61`。
- 回滚改为 `out/journal.jsonl` 驱动；保留旧版 `-Legacy` / `-BackupFile`。
- SSH 自测改为 banner + `BatchMode=yes`，不再卡密码输入。
- 命令通道加入 HMAC 令牌；防火墙限制到真实网段。
- 隧道只结束自己的 PID，不再杀所有 `ssh`。
- 所有运行产物固定到 `out\runs\<时间戳>\`。

### 新增
- `diagnose` 只读诊断报告。
- `probe` / `connect` / `shell-client` 协助机动作。
- `tests/Invoke-Tests.ps1` 无 Pester 自测。
- `tools/build.ps1` 打包 ZIP + SHA256。
- GitHub 发布配套：`LICENSE`、`SECURITY.md`、`CONTRIBUTING.md`、`.editorconfig`、`.gitattributes`、CI、Release 工作流、Issue/PR 模板、`docs/architecture.md`、`docs/publishing.md`、英文 README。

### 安全加固
- `sshd_config` 增加 `AllowUsers <remoteUser>`。
- 命令通道增加启动确认；token 在 `run.json` 中写为 `***`。
- 自动解析真实用户 profile（`ProfileList`），不再假设 `C:\Users\<name>`。
- 安装 OpenSSH Server 时按需补装 OpenSSH Client。
- `reinstall-nic` 增加 Windows 10 1903+ 版本检查。
- 测试覆盖提权参数保留、token 泄漏、动作清单 schema、已批准动词。
