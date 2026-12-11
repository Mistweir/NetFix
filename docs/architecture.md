# Architecture

NetFix is a small, dependency-free Windows PowerShell 5.1 toolkit. The goal is
not to be a framework; it is to make emergency network/SSH repair predictable,
auditable, and reversible.

## Layers

```
NetFix.cmd
  └─ netfix.ps1                  dispatcher: menu / -Action / -List / elevation relaunch
       └─ src/NetFix.psm1        module loader
            ├─ module/           shared primitives
            │    ├─ 00-Preflight.ps1   run folder, log, confirmation, elevation
            │    ├─ 10-Config.ps1      defaults + local override
            │    ├─ 20-Logging.ps1     console + file + redacted secrets
            │    ├─ 30-Network.ps1     adapters, TCP probes, NET class, firewall
            │    ├─ 40-OpenSsh.ps1     discovery/install/config/account/keys
            │    ├─ 50-Journal.ps1     change journal + reverse rollback
            │    └─ 60-ShellProtocol.ps1 token-authenticated command framing
            └─ actions/
                 ├─ actions.psd1       action registry
                 ├─ faulty/            actions run on the broken machine
                 └─ helper/            actions run on the helper machine
```

## Action lifecycle

1. `netfix.ps1` loads `actions.psd1` and resolves an action id.
2. `Start-NetFixRun` creates `out\runs\<timestamp>-<rand>\`:
   - `run.json` (action, machine, options with `Token` redacted)
   - `log.txt`, `transcript.txt`
   - `reports\` and `backup\`
3. The action function receives `$Context` and `$Options`.
4. If the action needs administrator rights and the process is not elevated,
   `Assert-NetFixAdmin` relaunches `netfix.ps1` with the **same options** and
   exits. The child gets `-NoPause`; the parent waits and pauses once.
5. Mutating steps:
   - honor `-DryRun` (no mutations, no journal entries);
   - ask for confirmation unless `-Yes`;
   - record reversible changes with `Add-NetFixJournal`.
6. `Complete-NetFixRun` stops the transcript and prints the run folder.

## Why an action registry instead of 20 numbered BAT files

- One launcher, one elevation path, one logging path.
- Adding an action is one function + one manifest entry.
- Role (`faulty` / `helper`), risk (`read` / `repair` / `destructive` /
  `transport`), and admin requirements are data, not duplicated boilerplate.
- The menu and `-List` are generated from the same registry, so they cannot
  drift apart.

## Journal and rollback

`out\journal.jsonl` is append-only. Each entry records:

```json
{"time":"...","runId":"...","action":"...","type":"firewall","name":"NetFix-SSH","data":{...},"note":"..."}
```

`rollback` reads all entries, lists them, and reverses them newest-first.
Supported types include:

- `firewall` – remove a `NetFix-*` rule
- `scheduled-task` – remove `NetFixSSH`
- `local-user` / `group-membership` – remove the temporary account or group membership
- `static-ip` / `static-ip-old` – remove the NetFix address / restore previous ones
- `service` – restore sshd start type and state
- `file` – restore `sshd_config` from the run backup
- `registry-value` – restore a previous registry value
- `registry-import` – re-import a `.reg` backup (NET class, netcfg reset)
- `capability` – remove a Windows optional capability installed by NetFix
- `token-policy` – restore `LocalAccountTokenFilterPolicy`

`-KeepSSH` keeps the service, task, account, and group membership, which is the
common case when the remote machine is still being used.

## Elevation

The old scripts rebuilt the command line by hand and silently dropped switches
such as `-DryRun` and `-KeepSSH`. NetFix centralizes this in
`Get-NetFixElevationArguments`, which serializes **every** bound option,
quotes paths with spaces, and appends `-NoPause`. The test suite asserts that
`-DryRun`, `-Yes`, `-KeepSSH`, `-Port`, `-Stage`, `-BackupFile`, and `-Config`
survive.

## Network classification

`Get-NetFixEthernetAdapters` explicitly excludes Wi-Fi/WLAN/802.11,
Bluetooth, Hyper-V/VMware/VirtualBox, VPN/TAP, loopback, kernel debug, and
WAN Miniport pseudo-adapters. This prevents the old failure mode where a
"point-to-point" static IP was assigned to Wi-Fi or a phantom device.

`Get-NetFixLocalScopes` computes real CIDRs from usable IPv4 addresses, and
firewall rules are created with `-RemoteAddress` scopes instead of `0.0.0.0`.

## SSH discovery

`Resolve-NetFixOpenSsh` checks, in order:

1. `%ProgramFiles%\OpenSSH\sshd.exe`
2. `%ProgramFiles(x86)%\OpenSSH\sshd.exe`
3. `%SystemRoot%\System32\OpenSSH\sshd.exe`
4. `Get-Command sshd.exe`
5. the `sshd` service `PathName`

The client and `ssh-keygen` are resolved from the same directory, then from
`Get-Command`, then from System32. Installation order is: system component →
`vendor\OpenSSH-Win64.zip` → Windows optional capability. The client capability
is installed too if needed for tunnels.

## Logging and secrets

- Everything is written under `out\runs\...` (or `%ProgramData%\NetFix\out`
  if the toolkit folder is read-only).
- `Write-NetFixLog` writes console + `log.txt`; `Start-Transcript` captures the
  full console.
- `Write-NetFixSecret` writes only to the console and is used for the generated
  account password and shell token.
- `run.json` replaces the `Token` option with `***`.
- SSH private keys live in `ssh\id_ed25519` and are excluded from Git and the
  release package.

## PowerShell 5.1 and UTF-8 BOM

Windows PowerShell 5.1 reads a script without a BOM using the system ANSI code
page. Chinese strings then break the parser (often reported as
"string is missing the terminator"). All `.ps1/.psm1/.psd1` files are therefore
stored as **UTF-8 with BOM**, enforced by `.editorconfig`, `.gitattributes`,
the test suite, and CI.

## Known limitations

- OpenSSH binaries are not bundled; offline install requires the official zip.
- `net-reset` (`netcfg -d`) is intentionally disruptive and requires a reboot.
- `reinstall-nic` requires Windows 10 1903+ for `pnputil /remove-device`.
- The command channel is remote code execution by design; it is protected by a
  token and a scoped firewall rule, not a sandbox.
- Public relays are third-party infrastructure.
- `sfc` / `DISM` / driver reinstalls are long-running and cannot be fully
  tested in CI.
- CI runs read-only/dry-run tests only; destructive paths require a VM snapshot.
