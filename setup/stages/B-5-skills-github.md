# B-5　技能核对与 GitHub

> 执行者：B。前置阶段：B-4。预计用时：30 分钟，含用户在 GitHub 网页上的几次操作。本阶段一段。
> **`~/.ssh` 的内容不读**（硬规则 6；`opencode.json` 的权限兜底也 deny 了读 `~/.ssh/*`）：你只生成密钥，公钥由用户自己取。

## 进入条件

逐条核对，任何一条不满足就停下告诉用户，不要绕过：

- `work/progress.md` 里 B-4 是「完成」
- （只读命令）`bash ~/Dev/env/ubuntu-dev-setup/github-cli-config/github-cli-issue-submit-skill/materials/verify-gh-issue.sh` 全部通过（用户已把 GitHub PAT 放进 `~/.config/opencode/secrets/github_pat`）
- （只读命令）`getnote doctor -o json` 里 `ready=true`（用户已授权）
- （用户确认）学习仓库已经有了：`sunshinesDL/c-systems-12weeks`（public，2026-12-29 用户确认保持公开；所以仓库里不放密钥、订阅链接和个人配置），参照机那边 2026-12-22 已经把 `~/Dev/c-systems-12weeks` 推上去了；这台机器的公钥在第 7 步加进它的 Deploy keys。Git 的提交身份（姓名、邮箱）是……（用户告知）

## 本阶段做什么

**1.（你）MCP 与密钥文件**：

```bash
bash ~/Dev/env/ubuntu-dev-setup/opencode-config/opencode-mcp-secret-file-setup/materials/verify-mcp-secrets.sh --check-mcp
```

MiniMax 这一项是**停用**的（引导段生成配置时标的，和参照机一致），它的 Key 可以不放。所以上面这条命令会以非 0 退出、报三行 `FAIL`：两行「`…minimax-api-key` 引用的文件不存在」（MCP 和 `providers.minimax-cn` 各引用一次）和一行汇总「存在明文密钥或失效引用」。**只有这三行不算问题**，照实记进 `work/skills-check.txt` 就往下走；`opencode mcp list` 里它是 `disabled`，不算连接失败。除此之外多出任何一行 `FAIL`（别的文件缺了或为空、仍是明文、`[6]` 里有 `✗` 或「无法判定」）都要停，按下面的表处理。

**2.（你）插件自检**：`node --test ~/.config/opencode/plugins/prompt-undo/grouping.test.ts`。

**3.（你）GitHub PAT**（进入条件里已经跑过，结果记下）和 **getnote**：`bash ~/Dev/env/ubuntu-dev-setup/getnote-config/getnote-cli-install-skill-setup/materials/verify-getnote-setup.sh`。验证 getnote 只用只读命令，**不要用「保存测试笔记」**。PAT 的 scope 是 `public_repo` 或 `repo` 都算过（`verify-gh-issue.sh` 两种都认，2026-12-30 起；按最小权限建议只勾 `public_repo`）。

**4.（你，可选）bdpan**：用户想在这台机器上用百度网盘 CLI 的话，让用户按 `baidu-netdisk-config` 的 SOP 登录，再跑 `verify-bdpan-setup.sh`。不碰 `~/.config/bdpan/`。

**5.（你）终端的五个验收脚本**，都在 `~/Dev/env/ubuntu-dev-setup/terminal-config/` 下：

```bash
cd ~/Dev/env/ubuntu-dev-setup/terminal-config
bash ghostty-replace-ptyxis-default-terminal/materials/verify-ghostty-setup.sh
bash ghostty-paste-keybind-unify-ctrl-shift-v/materials/verify-paste-keybind.sh
bash ghostty-snap-font-fallback-blank-row/materials/verify-font-fallback.sh
bash ghostty-split-focus-gnome-ctrl-alt-arrow/materials/verify-split-focus.sh
env TERM=xterm-256color LC_ALL=C.UTF-8 HISTFILE=/dev/null bash man-zh-pages-lang-switch/materials/verify-man-lang-switch.sh
```

`verify-ghostty-setup.sh` 报「缺少 font-size = 10」是已知的（参照机的配置里就没有这一行，用户已定不处理），记下就好；它报别的才要处理。`verify-man-lang-switch.sh` 必须带上那三个环境变量，否则在你这个终端环境里会假失败。

**6.（你）生成这台机器专用的 SSH 密钥**：

```bash
mkdir -p ~/.ssh && chmod 700 ~/.ssh
ssh-keygen -t ed25519 -f ~/.ssh/id_ed25519_github_thinkbook -C "reborn@thinkbook" -N ""
```

口令留空，是为了关卡四重启之后 `git pull` 不用人工输入；想加口令由用户之后自己加（`ssh-keygen -p -f ~/.ssh/id_ed25519_github_thinkbook`）。私钥、公钥都不读。

**7.（用户）取公钥并加进仓库**：请用户在自己的终端里运行 `cat ~/.ssh/id_ed25519_github_thinkbook.pub`，把输出的那一行加到仓库的 Settings → Deploy keys，**勾上写权限**。

**8.（你）写 `~/.ssh/config`**（文件已存在就追加这一段），权限 600：

```
Host github.com
    HostName github.com
    User git
    IdentityFile ~/.ssh/id_ed25519_github_thinkbook
    IdentitiesOnly yes
```

**9.（你）验通**：`ssh -o BatchMode=yes -T git@github.com`，应答里要有 `successfully authenticated`。连不上（超时，或者 `Connection closed by … port 22`）：把 `HostName` 改成 `ssh.github.com`、再加一行 `Port 443`，再试一次。参照机的网络上 22 端口就不通、443 通（2026-12-21 实测），两台机器用同一套 Clash 配置，多半要直接走 443。还是 `Permission denied (publickey)`：公钥没加对，或加的时候没勾写权限，请用户核对。

**10.（你）写 Git 的提交身份**（用户告诉你的）：`git config --global user.name "<姓名>"`、`git config --global user.email "<邮箱>"`。

**11.（你）克隆**到和参照机相同的路径：

```bash
git clone git@github.com:sunshinesDL/c-systems-12weeks.git ~/Dev/c-systems-12weeks
git -C ~/Dev/c-systems-12weeks pull
```

**12.（你）提醒用户两件事**，由用户决定要不要你代做：往仓库的 README 里写同步纪律（开始学习先 `git pull`，结束前 `git commit`、`git push`；同一时间只在一台机器上改）；做一次双向同步演练（这台机器提交一个小文件并推送，参照机拉取；参照机再提交一次，这台机器拉取）。交接文档和脚本已经在仓库的 `setup/` 里（由参照机那边提交和同步）；那里没有 `payload/`，脚本要在交接包里跑。

第 1～5 步的输出写进 `work/skills-check.txt`。

## 停下条件

| 情况 | 怎么办 |
| --- | --- |
| `verify-mcp-secrets.sh` 指出缺文件（停用的 MiniMax 的 `minimax-api-key` 除外，见第 1 步）或 MCP 连接失败 | 把它指出的那一行原样告诉用户：缺哪个文件由用户放；连接失败多半是 `npx` 拉不到包或远程服务器连不上（Clash 的规则、节点），交回用户 |
| `verify-gh-issue.sh` 或 `getnote doctor` 不过 | 停在进入条件，告诉用户差什么 |
| `ssh -T` 换了 443 还是不通 | 把 `ssh -vT git@github.com` 的最后几行交给用户 |
| 参照机那边还没把仓库推上去 | 停，等那边完成。空仓库克隆下来是空的，看不出问题 |
| 克隆时报仓库不存在，或者 `Permission denied` | 仓库名、GitHub 用户名不对，或者 Deploy key 没加对：和用户核对 |

## 产出

- `work/skills-check.txt`：第 1～5 步各项的输出；`~/Dev/c-systems-12weeks`

## 完成后

1. 把 `work/progress.md` 里 B-5 改成「完成」，备注写仓库地址、走的是 22 还是 443 端口、bdpan 做没做。
2. 告诉用户：「B-5 完成。下一步对我说『做 B-6』。它会跑验收，大约 5 分钟，然后有八项要你亲眼确认，最后要重启一次。」然后停下。
