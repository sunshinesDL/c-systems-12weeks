# B-3　用户层与 Neovim

> 执行者：B。前置阶段：B-2。预计用时：20～40 分钟，看网络。本阶段一段。
> **顺序不能换**：先 `apply-config.sh --backup-only`，再 `install-user.sh`，再正式落地。备份是回滚的唯一依据（`~/.setup-backup/`），必须在任何东西装进去之前留；`install-user.sh` 要往里写回滚清单。
> **长脚本的输出别都留在对话里**：`install-user.sh` 和 `bootstrap-nvim.sh` 自己把详细输出写进 `work/*.log`，终端只打步骤标题和结果。

## 进入条件

逐条核对，任何一条不满足就停下告诉用户，不要绕过：

- `work/progress.md` 里 B-2 是「完成」
- （只读命令）`curl -s -o /dev/null -w '%{http_code}' -m 15 https://github.com` 打印 200（这一步的东西多半在 GitHub 上）
- （只读命令）引导段的 opencode 配置在位：`ls ~/.config/opencode/AGENTS.md ~/.config/opencode/cli.json ~/.config/opencode/opencode.json >/dev/null && [ "$(stat -c %a ~/.config/opencode/opencode.json)" = 600 ] && echo 在位`。引导段已经做过（不含任何凭据），这里只是核对；不在位就回到引导段，请用户重跑 `bash scripts/bootstrap.sh`

## 本阶段做什么

**1.（你）先备份**：

```bash
bash scripts/apply-config.sh --backup-only
```

把可能被这次改动的东西原样存进 `~/.setup-backup/`（权限 700）：`~/.bashrc`、`~/.profile`、`~/.tmux.conf`、Neovim 和终端的配置、GNOME 设置的原值、几个关键目录当时的条目清单。之后的运行不再备份。

**2.（你）用户层安装**（联网，要代理）：

```bash
bash scripts/install-user.sh
```

装 npm 的全局包（7 个语言服务器、`@getnote/cli`、`@kud/opencode-sessions-cli`）和 uv、Go、gopls、5 个格式化器，全部在 `~/.local` 和 `~/go` 下，版本钉在 `payload/versions.env`。每一步在子进程里跑，整轮跑完后对没成功的步骤自动再试两遍，还不行就以非 0 退出并列出失败项——处理之后重跑即可续上。明细在 `work/install-user.log`。

**3.（你）配置落地**：

```bash
bash scripts/apply-config.sh 2>&1 | tee work/apply-config.log
```

动这些：`~/.bashrc` 的两个受管区块（标记之外的内容一个字不动）；`~/.tmux.conf`（只在这台机器还没有时放入）；`~/.config/nvim/` 逐文件换成包里的 18 个文件（包里没有的不动）；Ghostty 配置、默认终端、字体回退规则；GNOME 设置的七个键（工作区切换键、`Super+A`、`Super` 单按、配色深色），写完读回核对。可重复执行。

**4.（你）Neovim 首次引导**（联网，要代理）：

```bash
bash scripts/bootstrap-nvim.sh
```

按锁文件装插件，把 lazy.nvim 钉到参照机的提交，等语法解析器全部装完再退出。一般 2～10 分钟，网络差时最长一个多小时才报出失败。重跑会接着装。明细在 `work/bootstrap-nvim.log`。

## 停下条件

| 情况 | 怎么办 |
| --- | --- |
| `apply-config.sh` 结尾列出「和参照机不一样、没有覆盖」的文件 | 把清单交给用户，逐个确认：用交接包的（用户自己把那个文件改名或删掉，再重跑 `apply-config.sh`），还是保留自己的（不覆盖；记进 `work/progress.md` 的备注，关卡四里对应的项会不过，到时候按已知项处理） |
| `install-user.sh` 以非 0 退出 | 看它列出的失败项和 `work/install-user.log` 的末尾；多半是 GitHub 间歇性断开，等几分钟重跑 |
| `bootstrap-nvim.sh` 以非 0 退出 | 看 `work/bootstrap-nvim.log` 的末尾；重跑会接着装 |
| `apply-config.sh` 说 GNOME 设置没做（连不上 D-Bus） | 请用户在桌面终端里跑 `bash scripts/apply-config.sh --gnome-only`，再往下做 |
| `~/.setup-backup/` 在第 1 步之前就已经存在 | 停下问用户：这台机器之前是不是跑过别的交接包。不要删它 |

## 产出

- `~/.setup-backup/`（回滚的依据，`scripts/rollback.sh` 读它）、`work/apply-config.log`、`work/install-user.log`、`work/bootstrap-nvim.log`

## 完成后

1. 把 `work/progress.md` 里 B-3 改成「完成」，备注写差异文件的确认结果和 `bootstrap-nvim.sh` 的结果。
2. 告诉用户：「B-3 完成。下一步做输入法，中途要你在密码框里输密码、确认是否接受 WeTypeX 的上游许可，装完要注销重登。你坐到电脑前了就对我说『做 B-4』。」然后停下。
