# NetFix 操作手册

## 0. 先判断“这台机器现在能做什么”

运行：

```powershell
.\netfix.ps1 -Action diagnose
```

报告会明确给出：

- 是否有 `CM_PROB_NEED_CLASS_CONFIG`（Code 56）设备；
- NET 类配置里哪些子键的 `DeviceInstanceID` 为空；
- OpenSSH 到底在哪里（Program Files / System32 / 未安装）；
- SSH 端口是否监听；
- 是否有互联网；
- 下一步建议。

不要把“诊断”和“修复”混在一起。先拿到报告，再选动作。

## 1. Code 56 / NET 类损坏

### 1.1 分析

```powershell
.\netfix.ps1 -Action netclass -Stage analyze
```

看两项：

- `Get-NetFixCode56Devices`：PnP 层报 Code 56 的设备；
- `Get-NetFixBadNetClassRows`：注册表 NET 类下“有 DriverDesc 但 DeviceInstanceID 为空”的项。

### 1.2 按破坏性从小到大

1. **只扫描**：`-Stage scan` → `pnputil /scan-devices`。
2. **重建类项**：`-Stage rebuild` → 备份 Class 键，删除坏子键，再扫描。
3. **重装驱动**：`-Stage drivers` → 动态解析 `pnputil /enum-drivers` 中的 NET 类 INF，`/add-driver /install`。
4. **卸载设备**：`reinstall-nic` → 自动发现 Code 56 设备，`pnputil /remove-device` + 扫描。
5. **系统组件**：`repair-system` → sfc / DISM / 驱动导出重装（耗时 20~60 分钟）。
6. **最后手段**：`net-reset` → `netcfg -d`，必须重启。

每一步都可以先加 `-DryRun`：

```powershell
.\netfix.ps1 -Action netclass -Stage rebuild -DryRun
.\netfix.ps1 -Action reinstall-nic -DryRun
.\netfix.ps1 -Action net-reset -DryRun
```

### 1.3 重启后

```powershell
.\netfix.ps1 -Action diagnose
.\netfix.ps1 -Action netclass -Stage analyze
```

如果 Code 56 消失但链路仍不通，回到 `fallback` 或 `reinstall-nic`。

## 2. 建立远程访问

### 2.1 首选：OpenSSH

```powershell
.\netfix.ps1 -Action setup-ssh
```

它会：

1. 查找 Program Files / System32 / 服务路径中的 sshd；
2. 找不到时依次尝试 `vendor\OpenSSH-Win64.zip`、Windows 可选功能，并按需补装 OpenSSH Client；
3. 写 `C:\ProgramData\ssh\sshd_config`（含 `AllowUsers <remoteUser>`）并生成主机密钥；
4. 创建 `netfix` 账户（随机密码，控制台只显示一次），加入 Administrators；
5. 生成/安装公钥到真实 profile（从 `ProfileList` 解析，不假设 `C:\Users\<name>`）；
6. 放行 SSH 端口（限制到实际网段）；
7. 启动服务并读 SSH banner 自检，再用公钥做 `BatchMode=yes` 登录测试。

常用开关：

- `-NoIPChange`：不改 IP；
- `-KeyOnly`：禁用密码登录（没有可用公钥时会自动恢复密码，避免锁死）；
- `-RelaxPermissions`：sshd 对权限特别挑剔时使用（StrictModes no）；
- `-ResetPassword`：重置已存在账户的密码（不会自动删除非 NetFix 创建的账户）；
- `-AllowSmbFallback`：额外启用 `LocalAccountTokenFilterPolicy` 和 445/135（默认关闭）；
- `-PubKeyPath`：使用已有公钥而不是生成新密钥；
- `-DryRun`：只展示计划，不安装、不生成密钥、不写配置/账户/防火墙，也不写 journal；
- `-Yes`：非交互运行（如无人值守/自动化）必须加，否则创建管理员账户的确认会取消。

### 2.2 服务起不来

```powershell
.\netfix.ps1 -Action ssh-service
```

它会：

- 只结束用户会话里的 sshd，不动 SYSTEM 服务进程；
- 用 `Get-CimInstance Win32_Service.PathName` 核对/修正服务二进制路径；
- 授予 `SeAssignPrimaryTokenPrivilege` / `SeTcbPrivilege` / `SeBackupPrivilege` / `SeRestorePrivilege` / `SeImpersonatePrivilege`；
- 启动失败时抓 Application 事件日志，并前台跑 8 秒 `sshd -d`。

还不行：

```powershell
.\netfix.ps1 -Action ssh-task
```

计划任务 `NetFixSSH`，以 SYSTEM 运行 `sshd -D`，绕开 SCM。

### 2.3 没有可用网络

- 蓝牙：`bth-link`
  - 先完成配对和“蓝牙网络共享”；
  - 脚本会找到 PAN 接口、打印地址、按该网段放行防火墙。
- 同网段直连：`direct-server`
  - 生成随机令牌；
  - 协助机用 `shell-client` 连。
- 有互联网但不同网段：`tunnel`
  - 只结束自己上次的隧道；
  - 成功后会打印公网主机/端口。

## 3. 协助机

```powershell
.\netfix.ps1 -Action probe
.\netfix.ps1 -Action connect -Target 10.95.218.143 -Port 2222
```

- `probe` 只读，确认同网段、SSH 端口、私钥。
- `connect` 有私钥时 `BatchMode=yes` 免密；没有私钥时回退密码登录。
- 私钥默认在 `ssh\id_ed25519`（工具包内），也会查 `%USERPROFILE%\.ssh\id_ed25519`。

命令通道：

```powershell
.\netfix.ps1 -Action shell-client -HostName 10.95.218.143 -Port 4444 -Token <令牌> -Command "hostname"
```

## 4. 回滚

```powershell
.\netfix.ps1 -Action rollback
```

默认撤销：

- 本次/历次 journal 里的防火墙规则；
- `NetFixSSH` 计划任务；
- NetFix 创建的本地账户；
- 静态 IP（恢复原地址/DHCP）；
- 服务启动类型/状态；
- `sshd_config` 备份恢复；
- NetFix 安装的可选功能；
- 注册表备份导入。

保留 SSH（同时保留临时账户和 Administrators 组关系）：

```powershell
.\netfix.ps1 -Action rollback -KeepSSH
```

默认回滚会删除 NetFix 创建的账户；如果账户是 `setup-ssh` 之前就存在且不是
NetFix 创建的，只会记录“未删除”，不会误删。

旧版遗留：

```powershell
.\netfix.ps1 -Action rollback -Legacy
.\netfix.ps1 -Action rollback -BackupFile "D:\...\NetClass_backup_20261121_101538.reg"
```

## 5. 常见问题

**Q: 提权后参数丢了吗？**
不会。`Assert-NetFixAdmin` 会按绑定参数重建命令行，`-DryRun`、`-Yes`、`-BackupFile`、`-KeepSSH`、`-Config` 都会保留，并给子进程加 `-NoPause`。

**Q: 为什么没有生成 `bin\OpenSSH-Win64.zip`？**
项目不内置第三方二进制。优先用 Windows 自带 OpenSSH；需要离线安装时把官方 zip 放到 `vendor\OpenSSH-Win64.zip`。

**Q: 报告在哪？**
`out\runs\<时间戳>\`：
- `log.txt`：本工具的结构化日志；
- `transcript.txt`：完整控制台记录；
- `journal.jsonl`：本次变更；
- `reports\`：诊断报告；
- `backup\`：注册表/配置备份。

**Q: 命令通道安全吗？**
服务端要求 HMAC 令牌、启动确认，防火墙默认只放行本机实际网段，`run.json` 里的 token 写为 `***`。但 `Invoke-Expression` 本质上就是远程执行，令牌泄漏等于把机器交出去；用完立即关闭窗口并 `rollback`。

**Q: 隧道为什么失败？**
公共中转可能限流/屏蔽。换 `bth-link` 或 `direct-server` 更可靠。

**Q: 端口显示监听但连不上？**
`Start-NetFixSshd` 会检查监听进程名；如果不是 `sshd`，会明确报告被哪个进程占用，而不是误报成功。用 `Get-NetTCPConnection -LocalPort <port>` 和 `Get-Process -Id <pid>` 进一步排查。

**Q: 为什么 GitHub 上的 PowerShell 文件必须有 BOM？**
Windows PowerShell 5.1 对无 BOM UTF-8 的中文脚本会按 ANSI 解析，直接语法错误。`.editorconfig`、`.gitattributes`、测试和 CI 都会检查这一点。

**Q: 如何验证发布包没有被改动？**
发布页附 `SHA256SUMS.txt`；下载后执行：

```powershell
Get-FileHash .\NetFix-2.0.0.zip -Algorithm SHA256
```
