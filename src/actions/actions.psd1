@{
    Version = 2
    Actions = @(
        @{
            Id        = 'diagnose'
            Title     = '只读诊断：网卡 / Code 56 / OpenSSH / 连通性'
            Role      = 'faulty'
            Risk      = 'read'
            Admin     = $false
            Function  = 'Invoke-NetFixDiagnose'
            Scenario  = 'A. 先诊断'
            Synopsis  = '生成一份完整报告，不做任何修改。'
        }
        @{
            Id        = 'netclass'
            Title     = '分析/修复 NET 类配置（Code 56）'
            Role      = 'faulty'
            Risk      = 'repair'
            Admin     = $true
            Function  = 'Invoke-NetFixNetClass'
            Scenario  = 'B. 网卡修复'
            Synopsis  = '-Stage analyze|scan|rebuild|drivers|all；支持 -DryRun。'
        }
        @{
            Id        = 'reinstall-nic'
            Title     = '强制重装 Code 56 网卡'
            Role      = 'faulty'
            Risk      = 'repair'
            Admin     = $true
            Function  = 'Invoke-NetFixReinstallNic'
            Scenario  = 'B. 网卡修复'
            Synopsis  = '自动发现所有 Code 56 设备，不再写死 InstanceId。'
        }
        @{
            Id        = 'repair-system'
            Title     = '系统组件修复（sfc / DISM / 驱动）'
            Role      = 'faulty'
            Risk      = 'repair'
            Admin     = $true
            Function  = 'Invoke-NetFixRepairSystem'
            Scenario  = 'B. 网卡修复'
            Synopsis  = '长时间操作；动态发现 NET 驱动，不再写死 oem 编号。'
        }
        @{
            Id        = 'net-reset'
            Title     = '深度重置网络（netcfg -d，破坏性）'
            Role      = 'faulty'
            Risk      = 'destructive'
            Admin     = $true
            Function  = 'Invoke-NetFixNetReset'
            Scenario  = 'B. 网卡修复'
            Synopsis  = '所有网卡会暂时消失，必须重启；执行前自动备份。'
        }
        @{
            Id        = 'setup-ssh'
            Title     = '建立远程访问（安装/配置 OpenSSH + 账户/公钥）'
            Role      = 'faulty'
            Risk      = 'repair'
            Admin     = $true
            Function  = 'Invoke-NetFixSetupSsh'
            Scenario  = 'C. 远程访问'
            Synopsis  = '自动识别 System32\OpenSSH；支持离线 zip、随机密码、密钥。'
        }
        @{
            Id        = 'ssh-service'
            Title     = '修复 sshd Windows 服务'
            Role      = 'faulty'
            Risk      = 'repair'
            Admin     = $true
            Function  = 'Invoke-NetFixFixSshService'
            Scenario  = 'C. 远程访问'
            Synopsis  = '注册/修正服务、授予认证特权、抓取失败原因。'
        }
        @{
            Id        = 'ssh-task'
            Title     = '计划任务运行 sshd（SYSTEM）'
            Role      = 'faulty'
            Risk      = 'repair'
            Admin     = $true
            Function  = 'Invoke-NetFixSshTask'
            Scenario  = 'C. 远程访问'
            Synopsis  = '服务模式崩溃时的替代方案。'
        }
        @{
            Id        = 'fallback'
            Title     = '兜底：重启网卡 + 重新枚举 + sshd'
            Role      = 'faulty'
            Risk      = 'repair'
            Admin     = $true
            Function  = 'Invoke-NetFixFallback'
            Scenario  = 'C. 远程访问'
            Synopsis  = '重启有线网卡、扫描 PnP、必要时设静态 IP。'
        }
        @{
            Id        = 'bth-link'
            Title     = '蓝牙 PAN 通道'
            Role      = 'faulty'
            Risk      = 'transport'
            Admin     = $true
            Function  = 'Invoke-NetFixBthLink'
            Scenario  = 'D. 备用通道'
            Synopsis  = '利用唯一正常的蓝牙网络接口，自动计算防火墙网段。'
        }
        @{
            Id        = 'direct-server'
            Title     = '局域网直连命令通道（令牌认证）'
            Role      = 'faulty'
            Risk      = 'transport'
            Admin     = $true
            Function  = 'Invoke-NetFixDirectServer'
            Scenario  = 'D. 备用通道'
            Synopsis  = '不依赖 sshd/第三方；随机令牌 + HMAC，防火墙限网段。'
        }
        @{
            Id        = 'tunnel'
            Title     = '反向隧道（serveo / localhost.run）'
            Role      = 'faulty'
            Risk      = 'transport'
            Admin     = $true
            Function  = 'Invoke-NetFixTunnel'
            Scenario  = 'D. 备用通道'
            Synopsis  = '只结束自己上次的隧道，不再杀所有 ssh 进程。'
        }
        @{
            Id        = 'shell-server'
            Title     = '命令通道服务端（可选公网隧道）'
            Role      = 'faulty'
            Risk      = 'transport'
            Admin     = $true
            Function  = 'Invoke-NetFixShellServer'
            Scenario  = 'D. 备用通道'
            Synopsis  = '令牌认证；可加 -Relay 暴露到公网。'
        }
        @{
            Id        = 'rollback'
            Title     = '按变更日志回滚所有 NetFix 改动'
            Role      = 'faulty'
            Risk      = 'repair'
            Admin     = $true
            Function  = 'Invoke-NetFixRollbackAction'
            Scenario  = 'E. 收尾'
            Synopsis  = '读取 journal.jsonl 逐条撤销；旧版可用 -Legacy/-BackupFile。'
        }
        @{
            Id        = 'probe'
            Title     = '协助机：探测本机链路/网段/目标端口'
            Role      = 'helper'
            Risk      = 'read'
            Admin     = $false
            Function  = 'Invoke-NetFixProbe'
            Scenario  = 'F. 协助机'
            Synopsis  = '只读；先确认同网段、SSH 端口和私钥。'
        }
        @{
            Id        = 'connect'
            Title     = '协助机：连接故障机（SSH）'
            Role      = 'helper'
            Risk      = 'read'
            Admin     = $false
            Function  = 'Invoke-NetFixConnect'
            Scenario  = 'F. 协助机'
            Synopsis  = '-Target <IP>；有私钥走免密，没有则回退密码。'
        }
        @{
            Id        = 'shell-client'
            Title     = '协助机：命令通道客户端'
            Role      = 'helper'
            Risk      = 'read'
            Admin     = $false
            Function  = 'Invoke-NetFixShellClient'
            Scenario  = 'F. 协助机'
            Synopsis  = '-HostName/-Port/-Token；支持 -Command 或 -CommandFile。'
        }
    )
}
