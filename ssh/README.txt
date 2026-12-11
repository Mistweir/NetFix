NetFix SSH keys

setup-ssh 会在这里生成 id_ed25519 / id_ed25519.pub（如果不存在）。
把 id_ed25519 拷到协助机的同一位置，或运行 connect 时用 -KeyPath 指定。

注意：
- id_ed25519 是私钥，不要发给无关的人。
- 这两个文件已被 .gitignore 忽略，不会进入发布包。
- 如果使用密码登录，不需要这里的文件。
