# Security Policy

NetFix is a **rescue / administration tool**. Several actions intentionally
change network configuration, create a local administrator account, open
firewall ports, or execute commands sent from another machine. Read this file
before using it on any machine you do not personally own.

## Supported versions

| Version | Windows | PowerShell | Supported |
|---|---|---|---|
| 2.x | Windows 10 1903+ / Windows 11 | 5.1 | Yes |
| 1.x (the old `NetFix更新` scripts) | — | 5.1 | No |

## Authorized use only

Use NetFix only on:

- your own devices, or
- devices you have explicit written authorization to administer.

Do not use it for unauthorized access, persistence on third-party machines,
or bypassing an organization's security controls.

## What the tool can change

Depending on the action you run, NetFix may:

- create a local user in the **Administrators** group;
- install/start OpenSSH Server and open TCP 22/2222 (or a configured port);
- add `NetFix-*` Windows Firewall rules, scoped to detected local subnets;
- set a static IPv4 address on an adapter;
- delete/rebuild NET class registry subkeys;
- run `netcfg -d`, `sfc`, or `DISM`;
- enable `LocalAccountTokenFilterPolicy` (only with `-AllowSmbFallback`);
- install the OpenSSH Server/Client Windows optional capabilities.

Every change made through the journal is recorded in `out/journal.jsonl` and
can be reviewed with `rollback -DryRun` and undone with `rollback`.

## Secrets

- The old fixed password `Fix@2026#Net` is **not** used anywhere.
- `setup-ssh` generates a random password and prints it to the console only.
  It is deliberately not written to the run log or `run.json`.
- Shell-channel tokens are printed to the console, HMAC-checked, and redacted
  (`***`) in `run.json`. Treat a token like a password.
- SSH private keys are generated under `ssh\id_ed25519` and are excluded from
  Git and from release packages.
- Run folders (`out\runs\...`) may contain machine names, IP addresses,
  command output, and configuration. Review/redact before sharing publicly.

## Remote command channel

`direct-server` and `shell-server` execute commands received over TCP **as the
account running NetFix** (normally an administrator). They require:

1. an explicit confirmation (unless `-Yes` is used),
2. a random HMAC-SHA256 token,
3. a firewall rule scoped to detected local subnets.

This is still remote code execution by design. Stop the listener as soon as
you are done, and run `rollback` to remove the firewall rule and temporary
account. Never expose the channel to the public internet unless you understand
the risk; prefer an SSH channel or a short-lived tunnel.

## Third-party relays

`tunnel` and `shell-server -Relay` use public relay services such as
`serveo.net` or `localhost.run`. Traffic passes through third-party
infrastructure. Use them only for temporary rescue sessions and close them
when finished.

## Reporting a vulnerability

Please open a **private GitHub Security Advisory** for this repository
("Security" → "Advisories" → "Report a vulnerability"). Do not open a public
issue for secrets, authentication bypasses, or remote-code-execution problems.

Include:

- affected version/commit,
- Windows build and PowerShell version,
- the exact action and options,
- a minimal reproduction (redact IPs, tokens, account names, and keys).

## No telemetry

NetFix does not phone home, collect analytics, or upload reports. The only
network traffic is what an action explicitly performs (SSH, Windows Update for
optional features/DISM, or a relay you selected).
