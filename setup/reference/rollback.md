# 回滚与救援

> 专题，要撤回一次改动、或者机器出问题的时候读。撤回之前先说清楚撤的是哪一层：每一层的办法不一样。

## 先分清是哪一层

| 层 | 谁改的 | 怎么撤 | 谁做 |
| --- | --- | --- | --- |
| 引导段（擦盘后的第一件事） | `scripts/bootstrap.sh` | 见下面「引导段」 | 用户（要 root 的部分） |
| 系统层 | `scripts/install-system.sh`（apt 包、Ghostty 的 snap、一个 apt 源） | 没有脚本。头注释里列了命令，都要 root | 用户 |
| 用户层配置 | `scripts/apply-config.sh`、`scripts/install-user.sh`、`scripts/bootstrap-nvim.sh` | `bash scripts/rollback.sh`，默认只列，`--apply` 才执行 | 执行者 B 列出来，和用户确认后执行 |
| 输入法 | `~/Dev/env/ubuntu-dev-setup/ime-voice/install.sh` | `ime-voice/rollback.sh`，见该目录 `README.md` 的「回滚」 | 执行者 B；键盘出问题时由用户在 TTY 里做 |
| Clash 的规则 | B-2 写入的 `profiles/Script.js` | 用 B-2 留的备份换回去，再请用户点「重新激活订阅」 | 执行者 B |

## 擦盘之前

所有操作都只是往移动硬盘和 WSL 家目录里新增文件，不改 Windows 和 WSL 的配置。撤销就是把新增的文件删掉。

## 擦盘点之后

安装这一步不能撤销，但留了回去的路，见下一条。

**想回到原来的 Windows**：用清盘前做的恢复 U 盘启动 →「系统映像恢复」→ 选移动硬盘上的 `WindowsImageBackup`。它会覆盖整块硬盘，Ubuntu 和里面的东西全没了，所以恢复之前先把 Ubuntu 里要留的东西推到 GitHub。恢复时要用到 BitLocker 恢复密钥。这条路在清盘前实际启动验证过。整件事由用户亲手做。

## 引导段

`bootstrap.sh` 的头注释里有完整的清单。用户做（其中卸载软件包和恢复 APT 源要 root）：

- 删掉 `~/thinkbook-native-linux/`、`~/.local/lib/nodejs/`、`~/.local/lib/node_modules/@opencode`，以及 `~/.local/bin/` 里引导段建的链接（`node`、`npm`、`npx`、`opencode`）。
- APT 源用 `/etc/apt/sources.list.d/ubuntu.sources.bak-*` 恢复。
- Clash Verge 只装没启动过：`sudo apt remove clash-verge`。
- `~/thinkbook-native-linux/work/` 里有这几天的报告，删之前先拷走。

## 系统层

`rollback.sh` **不管**系统层。`install-system.sh` 的头注释列了撤回办法，都要 root，由用户在终端里做：

```bash
snap refresh --unhold ghostty && snap remove ghostty
sudo rm /etc/apt/sources.list.d/vscode.sources /usr/share/keyrings/microsoft.gpg && sudo apt-get update
# 装过的包：/var/log/apt/history.log 里有这次装的清单
```

## 用户层配置：`scripts/rollback.sh`

```bash
bash scripts/rollback.sh            # 只列出将要做的事，不改任何东西
bash scripts/rollback.sh --apply    # 真正执行
```

- **恢复的依据**是 `~/.setup-backup/`：第一次运行 `apply-config.sh` 时留下的底（落地之前的 `~/.bashrc`、Neovim 配置等，GNOME 设置的原值，几个关键目录当时的条目清单，`~/.local/bin` 当时的条目）。之后的运行不再备份。这个目录不存在时脚本拒绝执行，不去猜。
- **恢复什么**：`apply-config.sh`、`install-user.sh`、`bootstrap-nvim.sh` 改过的用户层东西。只认备份里记下的清单，不靠「列出目录下所有东西」去找。
- **不动什么**：引导段放的东西（opencode 的配置、技能、`ubuntu-dev-setup`、Clash Verge）；系统层；与这次无关的文件。
- **用户数据不恢复**：`~/.bash_history`、zoxide 的库这类在落地之后被正常使用改写的东西，回滚不碰。
- **GNOME 设置**：按备份里记下的原值设回去；当时读不到的键就 `reset` 回系统默认值。回滚要 D-Bus，opencode 的后台服务连不上时，请用户在桌面终端里跑。
- **做完之后**备份目录改名为 `~/.setup-backup.restored-<时间>` 留作存档。所以回滚之后再跑 `apply-config.sh`，会重新备份、重新落地。
- 一个动作失败不影响其余动作；全部做完之后统一报告，有没做成的事就以非 0 退出。把它列出来的项原样告诉用户。

这套流程在参照机的沙箱里演练过：回滚后的家目录和备份那一刻逐字节相同，回滚之后 opencode 仍能运行。

## 输入法

```bash
cd ~/Dev/env/ubuntu-dev-setup/ime-voice
./rollback.sh base       # 回到 IBus + 智能拼音：恢复 GNOME 输入源，移除 fcitx5 自启，停掉 fcitx5，启动 ibus
./rollback.sh wowtype    # 卸载 WowType，并把它的扩展移出启用列表
./rollback.sh wetypex    # 卸载 WeTypeX
./rollback.sh all
```

- `base` 之后注销重登，完全回到安装前的状态。卸载软件包要密码。
- 键盘输入出问题时，按 Ctrl+Alt+F3 切到 TTY 登录，在那里运行 `./rollback.sh base`。
- 只想撤掉 Ctrl+Shift 切换：见 `README.md` 的「回滚」一节。

## 系统起不来

用安装 U 盘进 Live 环境，输磁盘口令解锁后可以挂载硬盘取数据；修不好就重装，数据从备份盘恢复。

**忘记磁盘口令**：数据不可恢复。

## 备份盘

个人数据的备份、Windows 系统镜像、恢复 U 盘，至少保留到你在新系统上连续用满一个月。想回到 Windows 的念头往往出现在头几周。不要拿备份盘当安装盘。
