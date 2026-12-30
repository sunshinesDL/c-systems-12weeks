# 验收不过怎么办

> 专题，关卡四（B-6）有 FAIL 的时候读。先看清是哪一项：条目名就是 `work/report.md` 里「项」那一列（`组:项`），按下面的表找。一次只改一处，改完重跑 `bash scripts/verify.sh`。解决不了就停下来，把 `work/` 下的报告交给用户。
> 要 root 的重跑（系统层安装、apt）都是请用户在另一个终端里做，执行者不碰 `sudo`（硬规则 3）。明细日志都在 `work/verify/` 下。

## 清盘之前的门禁不过

不看下面那张表：

- 个人数据备份的复核或哈希不过：回到 A-2，重做那一个目录，再验。
- 系统映像工具不可用：按 `stages/user/windows-image-and-recovery.md` 走 Clonezilla 的备选，动手之前先告诉用户。
- 恢复介质启动不了，或者恢复环境里找不到镜像：换微软官方安装介质做恢复介质再试。还不行就停下，不清盘。

## 擦盘之后的验收不过

| 没过的项 | 常见原因与处理 |
| --- | --- |
| `package:manifest` | 交接包坏了或被动过。回到参照机重新拷贝，先核对 zip 自己的 `.sha256`（`sha256sum -c thinkbook-native-linux-<日期>.zip.sha256`）。明细 `work/verify/manifest.log` |
| `system:hostname`、`system:user`、`system:lang`、`system:timezone` | 安装器里设的和约定不符（主机名 `thinkbook`、用户 `reborn`、简体中文、上海）。交回用户决定，不要自己改 |
| `system:kernel` | 内核低于参照机（`payload/versions.env` 的 `KERNEL_VERSION`）。请用户跑 `sudo apt full-upgrade` 后重启 |
| `system:gpu`、`system:session` | 显卡不是 `amdgpu`，或会话不是 Wayland：记进 `work/hardware-quirks.md`，交回用户。不阻塞学习 |
| `system:luks` | 没启用全盘加密：和已确认的决定不符，交回用户 |
| `system:wifi` | Wi-Fi 没连上：请用户连。能连但断流：先关掉 Wi-Fi 的省电（`nmcli connection modify <连接名> wifi.powersave 2`），再测 30 分钟；还断就记进 `work/hardware-quirks.md`，带回参照机的会话分析 |
| `toolchain:*` | 看说明是哪一种。「没装或不可用」：系统包没装全，请用户在另一个终端重跑 `sudo bash scripts/install-system.sh`。「本机 X，参照机 Y」：版本和参照机不同，两边都跑过 `apt-get full-upgrade` 之后再比；仍不同就记进学习仓库的 `setup/env-baseline.md`（B-6 收尾时写的），不算停下。WowType 自带更新包，会比 apt 源领先（2026-12-29 目标机 0.7.18 对参照机 0.7.14），apt 升级追不上，直接记进 `env-baseline.md`。Firefox 不比对版本，不会报这一种 |
| `smoke:*` | 单独跑 `bash scripts/verify-toolchain.sh`，看每一项的说明。冒烟测试不过时，源文件和输出留在它指出的临时目录（`/tmp/verify-toolchain.*`）里，带给用户看。编译器本身的问题交回用户 |
| `apt:mirrors` | 源里有清华镜像之外的东西。微软的源是 VS Code 的，属预期；别的交回用户 |
| `apt:update-warnings` | `work/install-system.log` 里有 apt 的告警。把开头两行原样告诉用户 |
| `apt:audit` | `dpkg --audit` 有输出。把输出原样告诉用户，不要自己修 |
| `shell:*` | `~/.bashrc` 的受管区块没落地，或 `~/.bash_profile` 挡住了它。重跑 `bash scripts/apply-config.sh` |
| `shell:man` | `manpages-zh` 没装（系统层），或者环境里 `TERM`、`LC_ALL` 不对。`verify.sh` 已经给了和 Ghostty 里一样的环境；还不过，就请用户在 Ghostty 里手敲 `man ls` 看是不是中文 |
| `pty:bash-keys` | 多半是 `~/.bashrc` 没加载到，或 starship、fzf、zoxide 不可用（系统层）。明细 `work/verify/bash-pty.log` |
| `gnome:settings` | GNOME 设置没落地：opencode 的后台服务可能连不上 D-Bus。请用户在桌面终端里跑 `bash scripts/apply-config.sh --gnome-only`，再重跑验收 |
| `terminal:ghostty` | **参照机上也不过**：验收脚本要求配置里有 `font-size = 10`，而带过去的参照机配置里没有这一行，用户已定不处理。只有这一条不过属已知，记进 `work/hardware-quirks.md`，不算阻塞。明细 `work/verify/ghostty.log` 里若有别的行不过：不是默认终端，按 `~/Dev/env/ubuntu-dev-setup/terminal-config/AGENTS.md` 核对 `~/.config/ubuntu-xdg-terminals.list`；不是 classic 约束的 snap，是系统层安装的事（用户重跑 `sudo bash scripts/install-system.sh`） |
| `terminal:paste-keybind`、`terminal:font-fallback`、`terminal:split-focus` | 对应的文件没落地，或 GNOME 的键位没清：重跑 `bash scripts/apply-config.sh` |
| `nvim:version`、`nvim:vim-is-nvim` | 系统层的 Neovim 没装，或 `vim` 不指向它：`sudo bash scripts/install-system.sh`（用户） |
| `nvim:config-identical` | 配置和交接包不一致。重跑 `bash scripts/apply-config.sh`，再跑 `bash scripts/bootstrap-nvim.sh` |
| `nvim:lazy-commit`、`nvim:parsers` | 经代理访问 GitHub 间歇性断开。重跑 `bash scripts/bootstrap-nvim.sh`，它会接着装（明细 `work/bootstrap-nvim.log`） |
| `nvim:checks`、`nvim:pty-completion` | 对应的语言服务器没装上，或还没启动完。重跑 `bash scripts/install-user.sh`；明细 `work/verify/nvim-checks.txt`、`nvim-pty.log` |
| `fonts:noto-cjk` | `fonts-noto-cjk` 没装：系统层 |
| `opencode:version` | 版本和 `payload/versions.env` 不一致：后台服务还是旧版本。请用户跑 `opencode service restart` |
| `opencode:service` | 后台服务没起来。跑 `opencode service status` 看输出；TUI 开着的时候它应该在跑 |
| `opencode:config:*`、`opencode:skills` | 引导段没放全。重跑 `bash scripts/bootstrap.sh`（幂等，已放好的不动） |
| `opencode:auth` | 认证失败先跑 `opencode auth list`：凭据存储会盖过配置里的 apiKey。模型接口没通时，看是不是 Clash 的规则把它分流了 |
| `opencode:mcp` | `verify-mcp-secrets.sh` 会指出是哪一个（明细 `work/verify/mcp.log`）。`{file:}` 引用的文件要存在、权限 600。只有一处例外：MiniMax 的 MCP 是停用的，它的 `minimax-api-key` 没放不算问题，这种情况下验收照样记 PASS 并注明「已知例外」。别的文件缺了，由用户放 |
| `opencode:plugins` | `node --test ~/.config/opencode/plugins/prompt-undo/grouping.test.ts` 不过：多半是 Node 的版本不对，看 `opencode:version` |
| `proxy:running`、`proxy:tun` | Clash Verge 没开，或没开 TUN。请用户在 Clash 里打开：服务模式、TUN 开、系统代理关 |
| `proxy:rules` | 规则没生效：确认点过「重新激活订阅」；确认规则是前置的；确认脚本没有抛异常。回到 B-2 的步骤 |
| `proxy:github` | 订阅节点的问题，交给用户在 Clash 里换节点 |
| `github:ssh` | 公钥没加进去，或加的时候没给写权限；22 端口不通就换 443（`ssh.github.com`）。写法在 B-5 |
| `github:repo` | 学习仓库没克隆，或远端不可达。回到 B-5；明细 `work/verify/repo.log` |
| `ime:check`、`ime:test` | 先看输入法列表的顺序（必须是 `keyboard-us wowtype pinyin wetypex`）；再按 `~/Dev/env/ubuntu-dev-setup/ime-voice/README.md` 的「已知情况与注意事项」排查。输入彻底出问题时，由用户按 Ctrl+Alt+F3 进 TTY 运行 `./rollback.sh base`。没有图形会话时这两项是 SKIP，不算失败 |
| 硬件类（声音、休眠、外接显示） | 记进 `work/hardware-quirks.md`，带回参照机的会话分析，不阻塞学习 |

## 跳过（SKIP）不算失败

报告里每一项 SKIP 都写明了原因。目标机上可能出现的 SKIP 只有一种是正常的：`apt:update-warnings`（系统层还没装）。别的组整组 SKIP，多半是 `~/Dev/env/ubuntu-dev-setup` 或 `~/.config/opencode` 不在——那是引导段没做完，回到 B-1。
