# Contributing

Thanks for helping improve NetFix. This project is intentionally small and
PowerShell 5.1-compatible; please keep changes conservative and testable.

## Requirements

- Windows 10 1903+ or Windows 11
- Windows PowerShell 5.1 (not PowerShell 7 only)
- No Pester required; the test runner is plain PowerShell

## Before you start

- Read `README.md`, `SECURITY.md`, and `docs/runbook.md`.
- Do not add machine-specific values (IPs, instance IDs, OEM INF names,
  passwords, account names) to code. Put defaults in `config\netfix.default.json`
  and let actions discover the rest.
- Mutating actions must:
  1. support `-DryRun`;
  2. ask for confirmation unless `-Yes`;
  3. back up or journal every reversible change;
  4. never kill unrelated processes or delete unrelated accounts/rules.

## Encoding and line endings

- `.ps1`, `.psm1`, `.psd1`: **UTF-8 with BOM**, CRLF.
- Markdown/YAML/JSON: UTF-8 without BOM, LF.
- `.editorconfig` and `.gitattributes` encode these rules. Do not remove the
  BOM: Windows PowerShell 5.1 misparses non-ASCII scripts without it.

## Code conventions

- Use approved PowerShell verbs (the test suite checks this).
- Keep the public surface in `src\module\`; actions live in `src\actions\`.
- Add new action:
  1. implement `Invoke-NetFixXxx` in the appropriate action file;
  2. register it in `src\actions\actions.psd1` (Id, Title, Role, Risk, Admin,
     Function, Scenario, Synopsis);
  3. update `README.md` and `docs\runbook.md`;
  4. add a test to `tests\Invoke-Tests.ps1`.
- Do not use `Write-Host` for secrets; use `Write-NetFixSecret` (console only).
- Do not persist tokens/passwords in `run.json` or logs.
- Avoid hard-coded `C:\Program Files\OpenSSH`; use `Resolve-NetFixOpenSsh`.

## Testing

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Invoke-Tests.ps1
```

- Run mutating actions in a VM snapshot, never on a production machine.
- At minimum, run the action with `-DryRun` and verify no journal entries or
  system changes are produced.
- CI runs the same tests on `windows-latest`.

## Pull requests

- Keep commits focused; describe the failure you fixed, not just the code.
- Include the output of the test script and, for UI/console changes, a
  redacted excerpt.
- If you change the remote shell protocol, bump the protocol documentation and
  update both server and client in the same PR.
- By contributing, you agree that your changes are licensed under the MIT
  License in `LICENSE`.

## Security issues

Do not open a public issue for a vulnerability. See `SECURITY.md`.
