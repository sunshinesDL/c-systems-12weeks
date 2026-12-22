# 开始之前：解压交接包、启动 opencode

> 你来做，在目标机的 WSL（Ubuntu）终端里。做完对 opencode 说「做 A-1」。大约 5 分钟。

## 1. 把两个文件拷到目标机

从参照机的 `~/文档/` 拷这两个文件（移动硬盘、局域网都行）：

- `thinkbook-native-linux-<日期>.zip`
- `thinkbook-native-linux-<日期>.zip.sha256`

放进 WSL 的家目录。已经放在 Windows 的「下载」文件夹也行，那它们的路径是 `/mnt/c/Users/<名字>/Downloads/`。

## 2. 校验、解压、再校验

```bash
cd ~
sha256sum -c thinkbook-native-linux-<日期>.zip.sha256      # 必须打印 OK
unzip -q thinkbook-native-linux-<日期>.zip                  # 提示没有 unzip：sudo apt install unzip
cd thinkbook-native-linux
sha256sum -c MANIFEST.sha256 --quiet && echo 交接包完整
```

- 第一条不是 OK，或者最后没有打印「交接包完整」：文件在拷贝中坏了或者被改过。重新拷，不要继续。
- 解压到家目录里。不要解压到 `/mnt/c` 下：Windows 的盘上权限不对，路径也和文档对不上。
- 家目录里已经有 `thinkbook-native-linux/`：先改名或删掉，再解压。
- 没有 unzip 也不想装：`python3 -m zipfile -e thinkbook-native-linux-<日期>.zip .` 一样能解压。

## 3. 启动 opencode

```bash
opencode
```

对着它说：**「做 A-1」**。

## 接下来会发生什么

- A-1 先做自检，其中一项是它**复述这个目录的九条执行规则**：规则写在目录里的 `AGENTS.md`，opencode 在这个目录里启动就会加载，复述得出来才算真的加载了。复述不出来它会停下——那时把情况带回参照机的会话，不要继续。
- 然后它盘点整台机器（只读，不改任何东西），给你一份盘点报告和备份清单。**你确认备份清单之后**，对它说「清单确认了，做 A-2」。
- 旧的那个交接包 `~/wsl-laptop-align`（上次给 WSL 对齐环境用的）如果还在，不用管，也不要运行它。

## 出问题的时候

| 现象 | 怎么办 |
| --- | --- |
| `opencode: command not found` | WSL 里没装 opencode。停下，回参照机的会话里商量，不要自己装 |
| 它复述不出九条硬规则 | 停下。执行规则没被加载，后面的约束都不算数。把情况带回参照机的会话 |
| `MANIFEST.sha256` 校验不过 | 回到第 2 步，重新拷贝 zip |
