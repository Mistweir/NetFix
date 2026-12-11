可选离线依赖目录

把官方 OpenSSH-Win64.zip（Microsoft OpenSSH for Windows）放到：
  vendor\OpenSSH-Win64.zip

NetFix 在找不到系统 OpenSSH Server 时会优先使用它。
也支持 Windows 自带的可选功能：
  设置 -> 系统 -> 可选功能 -> 添加功能 -> OpenSSH 服务器
或管理员执行：
  Add-WindowsCapability -Online -Name OpenSSH.Server~~~~0.0.1.0

本目录不会内置任何第三方二进制。
