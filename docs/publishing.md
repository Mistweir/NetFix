# 发布到 GitHub

这份文档是给维护者看的，不是给最终用户看的。

> **不想用 git 命令行？** 直接看 [网页拖拽上传步骤](github-web-upload.md)。
> 那份文档只讲 GitHub 网页操作：上传源码到仓库、上传 ZIP 到 Releases。

## 1. 初始化仓库

```powershell
cd E:\Desktop\NetFix
git init
git add .
git commit -m "NetFix v2: portable Windows network rescue toolkit"
git branch -M main
git remote add origin https://github.com/<owner>/<repo>.git
git push -u origin main
```

`.gitignore` 已排除：

- `out/`（运行产物、报告、journal）
- `config/netfix.local.json`（本机覆盖）
- `ssh/id_ed25519*`（私钥）
- `vendor/*.zip`（第三方二进制）
- `dist/`（构建产物）

提交前检查：

```powershell
git status --short
# 确认没有 out/、id_ed25519、*.zip、netfix.local.json
```

## 2. 仓库设置建议

在 GitHub 仓库 Settings 中：

- **Actions → General**：允许运行工作流（默认即可）。
- **Code security and analysis**：启用 Dependabot alerts、Secret scanning。
- **Security → Advisories**：启用私密漏洞报告（配合 `SECURITY.md`）。
- **Branches**：为 `main` 添加保护规则（要求 CI 通过、禁止强推）。
- **About**：填写描述和 topics，例如
  `windows`, `powershell`, `network`, `ssh`, `code-56`, `rescue`, `sysadmin`。

## 3. 发布版本

版本号在 `VERSION`，模块版本在 `src/NetFix.psd1`，变更记录在
`CHANGELOG.md`。发布前同步这三处。

```powershell
# 1) 本地验证
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Invoke-Tests.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\build.ps1

# 2) 打标签并推送
git add VERSION src/NetFix.psd1 CHANGELOG.md
git commit -m "Release v2.0.0"
git tag v2.0.0
git push
git push origin v2.0.0
```

推送 `v*` 标签后，`.github/workflows/release.yml` 会：

1. 在 `windows-latest` 上跑自测；
2. 生成 `dist/NetFix-2.0.0.zip` 和 `SHA256SUMS.txt`；
3. 用 `gh release create` 创建 GitHub Release 并上传附件。

也可以手动在 Actions 页面运行 `Release` 工作流。

## 4. 发布前人工检查

- [ ] `tests/Invoke-Tests.ps1` 全绿；PSScriptAnalyzer 无 Error。
- [ ] `tools/build.ps1` 能生成 ZIP。
- [ ] 解压 ZIP 后双击 `NetFix.cmd` 能打开菜单。
- [ ] `netfix.ps1 -List` 显示 17 个动作。
- [ ] 发布包中不含 `out/`、`ssh/id_*`、`config/netfix.local.json`、`vendor/*.zip`。
- [ ] README 中的 Release 文件名与 `VERSION` 一致。
- [ ] 在 VM 快照中至少验证 `diagnose` 和一个 `-DryRun`。
- [ ] 如果本次改动了破坏性动作，在 VM 中完整走一遍修复 + 回滚。

## 5. 版本号规则

- 修复脚本错误、文档更新：`2.0.x`
- 新增动作/参数、行为变化：`2.x.0`
- 协议、配置格式、回滚语义不兼容：`3.0.0`

## 6. 不要把什么提交上去

- 真实机器的 `out/runs` 报告、IP、账户名、token、密码。
- `NetClass_backup_*.reg`、`drv_backup/` 等现场备份。
- 任何私钥。
- 第三方 `OpenSSH-Win64.zip`（除非你确认许可证允许再分发；默认不打包）。
