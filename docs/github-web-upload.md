# 不用 git：在 GitHub 网页直接上传

这份文档只讲**网页拖拽上传**，不需要 `git init`、`git push`。

要分清两件事：

1. **源代码** — 上传到仓库文件区（GitHub 的 `Code` 页面）。
2. **给用户下载的工具包** — 上传到 `Releases` 的附件里。

## 0. 先准备一个干净目录

发布包已经整理好了：

```
E:\Desktop\NetFix\dist\NetFix-2.0.0\
```

这个目录里没有：

- `out/`（运行报告）
- `ssh/id_ed25519`（私钥）
- `config/netfix.local.json`（本机配置）
- `vendor/*.zip`（第三方二进制）

它包含：

- `NetFix.cmd`、`netfix.ps1`、`src/`、`config/`、`docs/`、`tests/`、`tools/`
- `README.md`、`README.en.md`、`LICENSE`、`SECURITY.md`、`CONTRIBUTING.md`
- `.github/`（CI 和 Release 工作流）
- `.editorconfig`、`.gitattributes`、`.gitignore`

如果你改过源码，先重新生成：

```powershell
cd E:\Desktop\NetFix
powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\build.ps1
```

## 1. 创建仓库

1. 打开 https://github.com/new
2. Repository name 填 `NetFix`
3. 选择 Public
4. **不要**勾选 “Add a README file”“Add .gitignore”“Choose a license”
   （发布包里已经有这些文件，空仓库上传最干净）
5. 点 Create repository

## 2. 上传源代码（网页拖拽）

1. 在 Windows 资源管理器打开：
   ```
   E:\Desktop\NetFix\dist\NetFix-2.0.0
   ```
2. 按 `Ctrl+A` 选中**里面的所有文件和文件夹**。
   - 注意：是打开文件夹后选中里面的内容，**不要**直接把 `NetFix-2.0.0` 这个文件夹拖进去，否则仓库里会多一层 `NetFix-2.0.0/`。
3. 在浏览器打开新仓库，点：
   **Add file → Upload files**
4. 把选中的内容拖到上传区域。
5. 确认列表里能看到：
   - `README.md`
   - `NetFix.cmd`
   - `netfix.ps1`
   - `src/`、`config/`、`docs/`、`tests/`、`tools/`
   - `.github/`、`.editorconfig`、`.gitattributes`、`.gitignore`
6. 在下方 Commit changes 里填：
   ```
   NetFix v2: Windows network rescue toolkit
   ```
7. 点 **Commit changes**。

### 如果看不到 `.github` / `.gitignore`

Windows 资源管理器默认可能隐藏“点开头”的文件。打开：

**查看 → 显示 → 隐藏的项目**

然后再选中上传。`.github` 不上传的话，CI 和 Release 工作流不会运行。

### 文件数量限制

GitHub 网页一次最多上传约 **100 个文件**，单文件最大 **25 MB**。
这个发布包约 60 个文件、ZIP 约 100 KB，一次能传完。
如果以后文件变多，分批上传即可。

## 3. 检查 CI

上传完成后：

1. 打开仓库的 **Actions** 标签。
2. 应该看到 `CI` 工作流自动运行。
3. 它会做：
   - 24 项自测
   - PSScriptAnalyzer
   - 打包
4. 全绿说明仓库结构、BOM、文档、脚本都正常。

> 第一次运行可能需要点一下 “I understand my workflows, go ahead and enable them”。

## 4. 上传工具包到 Releases（给用户下载）

1. 打开仓库右侧 **Releases** → **Draft a new release**。
2. Tag 填 `v2.0.0`，标题填 `NetFix v2.0.0`。
3. 把这两个文件拖到 “Attach binaries” 区域：
   ```
   E:\Desktop\NetFix\dist\NetFix-2.0.0.zip
   E:\Desktop\NetFix\dist\SHA256SUMS.txt
   ```
4. 可以点 “Generate release notes”，或写一段说明。
5. 点 **Publish release**。

这样普通用户只需在 Releases 下载 ZIP，不需要看源码。

## 5. 不要上传的东西

以下内容只应留在本机：

- `out/`（运行日志、报告、journal）
- `ssh/id_ed25519`、`ssh/id_ed25519.pub`
- `config/netfix.local.json`
- `vendor/*.zip`（除非你确认许可证允许再分发）
- `NetClass_backup_*.reg`、`drv_backup/` 等现场备份
- 任何包含 IP、账户名、token、密码的截图或文本

## 6. 常见问题

**Q: 拖整个文件夹进去，为什么仓库里多了一层 `NetFix-2.0.0/`？**
因为你拖的是文件夹本身。打开它，`Ctrl+A` 选中里面的内容再拖。

**Q: 上传后 CI 没运行？**
检查仓库根目录是否有 `.github/workflows/ci.yml`。没有就是 `.github` 没上传；补传即可。

**Q: 我可以只上传 ZIP 吗？**
可以，但那是“发布附件”，不是源码仓库。建议源码上传到 Code，ZIP 上传到 Releases。

**Q: 以后修改代码怎么办？**
网页上直接点文件 → 铅笔图标编辑，或再次 Add file → Upload files 覆盖对应文件；也可以在本地改完后重新上传。需要正式版本管理时再学 `git`。
