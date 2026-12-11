## Summary

What problem does this PR fix, and how?

## Type of change

- [ ] Bug fix
- [ ] New action
- [ ] Documentation
- [ ] Test / CI
- [ ] Refactor (no behavior change)

## Safety checklist

- [ ] Mutating actions support `-DryRun` and confirmation.
- [ ] Reversible changes are recorded in the journal.
- [ ] No hard-coded machine-specific values (IPs, instance IDs, OEM INF names,
  account names, passwords).
- [ ] No secrets are written to logs, `run.json`, or Git.
- [ ] Destructive code was tested in a VM snapshot only.

## Verification

- [ ] `.\tests\Invoke-Tests.ps1` passes.
- [ ] `.\tools\build.ps1` succeeds.
- [ ] New/changed action is listed in `src\actions\actions.psd1` and documented
  in `README.md` / `docs\runbook.md`.

## Notes for reviewers

Anything risky, intentionally unsupported, or requiring a specific Windows
build/configuration.
