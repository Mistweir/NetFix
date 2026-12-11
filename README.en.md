# NetFix v2 — Windows network rescue toolkit

[中文说明](README.md) · [Runbook](docs/runbook.md) · [Architecture](docs/architecture.md) · [Security](SECURITY.md)

NetFix is a small, dependency-free Windows PowerShell 5.1 toolkit for
recovering a machine whose network stack is broken (notably Code 56 /
`CM_PROB_NEED_CLASS_CONFIG`), establishing a temporary remote channel, and
cleanly undoing the changes afterwards.

It is **not** a one-click universal network fix. Every mutating action supports
`-DryRun`, asks for confirmation unless `-Yes`, records reversible changes in a
journal, and can be rolled back.

## Why this exists

The original toolkit was a pile of 20 numbered `.bat`/`.ps1` files written
during a live incident. This rewrite keeps the useful fault tree and fixes the
parts that did not work reliably:

- finds OpenSSH in `Program Files`, `System32\OpenSSH`, `PATH`, or the service
  `PathName` (Windows 11 usually uses `System32\OpenSSH`);
- offline install from `vendor\OpenSSH-Win64.zip`, or the Windows optional
  capability; installs the client too when needed;
- elevation preserves every bound option (`-DryRun`, `-Yes`, `-KeepSSH`,
  `-BackupFile`, `-Config`, …);
- discovers Code 56 devices and NET-class drivers dynamically instead of
  hard-coding one incident's instance IDs and `oem*.inf` names;
- journal-driven rollback instead of a hard-coded backup timestamp;
- SSH self-test uses the banner and `BatchMode=yes` instead of hanging on a
  password prompt;
- shell channels require an HMAC token, a confirmation, and a scoped firewall
  rule instead of unauthenticated `Invoke-Expression` on `0.0.0.0`;
- tunnels only stop the tunnel process NetFix started, not every `ssh`;
- network adapters are classified safely (Wi-Fi/Bluetooth/virtual/WAN Miniport
  are excluded from "wired" operations);
- all PowerShell files are UTF-8 with BOM, which PowerShell 5.1 requires for
  non-ASCII scripts.

## Requirements

- Windows 10 1903+ or Windows 11
- Windows PowerShell 5.1
- Administrator rights for most repair/transport actions (diagnostics do not
  need elevation)
- Optional: official `OpenSSH-Win64.zip` in `vendor\` for fully offline install

## Quick start

1. Download `NetFix-2.0.0.zip` from Releases and extract it to a USB stick.
2. Double-click `NetFix.cmd`.
3. Run `diagnose` first (read-only).
4. Preview any repair with `-DryRun`, then run it without `-DryRun`.
5. When finished, run `rollback -DryRun`, then `rollback`.

```powershell
cd E:\NetFix
powershell -NoProfile -ExecutionPolicy Bypass -File .\netfix.ps1 -Action diagnose
powershell -NoProfile -ExecutionPolicy Bypass -File .\netfix.ps1 -Action netclass -Stage rebuild -DryRun
powershell -NoProfile -ExecutionPolicy Bypass -File .\netfix.ps1 -Action setup-ssh
powershell -NoProfile -ExecutionPolicy Bypass -File .\netfix.ps1 -Action rollback -DryRun
```

## Actions

| id | Role | Risk | Purpose |
|---|---|---|---|
| `diagnose` | faulty | read | Adapters, PnP, NET class, OpenSSH, connectivity report |
| `netclass` | faulty | repair | `-Stage analyze\|scan\|rebuild\|drivers\|all`; supports `-DryRun` |
| `reinstall-nic` | faulty | repair | Discover and reinstall Code 56 devices |
| `repair-system` | faulty | repair | sfc / DISM / dynamic driver reinstall |
| `net-reset` | faulty | destructive | `netcfg -d`; requires reboot |
| `setup-ssh` | faulty | repair | Find/install OpenSSH, config, account, key, firewall |
| `ssh-service` | faulty | repair | Register/fix the sshd service and privileges |
| `ssh-task` | faulty | repair | Run sshd as a SYSTEM scheduled task |
| `fallback` | faulty | repair | Restart NICs, rescan PnP, optional static IP |
| `bth-link` | faulty | transport | Bluetooth PAN channel with a scoped firewall rule |
| `direct-server` | faulty | transport | Token-authenticated LAN command channel |
| `tunnel` | faulty | transport | Reverse tunnel via serveo/localhost.run |
| `shell-server` | faulty | transport | Command channel with an optional tunnel |
| `rollback` | faulty | repair | Reverse the journal; `-KeepSSH` keeps the account/service |
| `probe` | helper | read | Inspect local subnets, target port, key |
| `connect` | helper | read | SSH to the faulty machine |
| `shell-client` | helper | read | Send commands to the shell channel |

## Security

Read [SECURITY.md](SECURITY.md). In short:

- Use only on devices you own or are explicitly authorized to administer.
- The shell channel is remote code execution by design. It requires a token,
  a confirmation, and a subnet-scoped firewall rule, but it is not a sandbox.
- Public relays are third-party infrastructure; use them only temporarily.
- No telemetry. Run folders may contain IPs/hostnames; redact before sharing.

## Testing and building

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Invoke-Tests.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\build.ps1
```

CI runs the same tests on `windows-latest`, plus PSScriptAnalyzer and a package
build (`.github/workflows/ci.yml`).

## Limitations

- Destructive paths cannot run in CI; validate them in a VM snapshot.
- `net-reset` is disruptive and requires a reboot.
- `reinstall-nic` needs Windows 10 1903+.
- OpenSSH binaries are not bundled.
- Only Windows 10/11 + PowerShell 5.1 is targeted.

## License

MIT. See [LICENSE](LICENSE).
