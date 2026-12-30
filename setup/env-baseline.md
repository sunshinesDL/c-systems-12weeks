# 目标机环境基线：ThinkBook 14+ 2026

> 2026-12-29 在 B-6 验收时采集。来源：交接包 `work/report.md`、`work/toolchain-run.log`、`work/system-versions.txt`、`work/hardware-quirks.md`，以及参照机打包时生成的 `payload/versions.env`。

## 机器与系统

| 项 | 值 |
| --- | --- |
| 机型 / 主机名 | ThinkBook 14+ 2026 / `thinkbook` |
| 系统 | Ubuntu 26.04.1 LTS（x86_64） |
| 内核 | 7.0.0-56-generic（与参照机相同） |
| 登录用户 | `reborn`（uid 1000） |
| 磁盘 | LUKS 全盘加密（crypto_LUKS → LVM → ext4） |
| 会话 / 显卡 | Wayland / amdgpu（HawkPoint1） |
| 语言 / 时区 | `zh_CN.UTF-8` / `Asia/Shanghai` |
| 无线网卡 | `wlp5s0`（驱动 `rtw89_8852be`），Wi-Fi 已连接 |
| 终端 | Ghostty 1.4.0（snap classic，已 hold） |

## 验收结果

- 全量验收：104 PASS / 3 FAIL / 0 SKIP（`work/report.md`，2026-12-29 14:02）。
- 工具链基线：52 PASS / 2 FAIL（`work/toolchain-run.log`）。
- 3 项 FAIL 都是已知可接受项，不阻塞学习：
  1. `terminal:ghostty`：只报 `~/.config/ghostty/config` 缺 `font-size = 10`；参照机配置里就没有这一行，已定不处理。
  2. `toolchain:WOWTYPE`：本机 0.7.18-1~ubuntu26.04，参照机 0.7.14-1~ubuntu26.04（2026-12-29 09:46 由 WowType 自带更新包升级）。
  3. `toolchain:FIREFOX`：验收时本机 snap 154.0-1，参照机 160.0.1-1；之后用户于 18:17 移除了 Firefox（见「验收后的变动」）。

## 版本对照

参照机钉住的版本来自 `payload/versions.env`，目标机实际版本来自 `work/system-versions.txt` 和 `work/toolchain-run.log`。

### 系统与工具链

| 工具 | 参照机（versions.env） | 目标机实际 | 结果 |
| --- | --- | --- | --- |
| GCC | 15.2.0 | 15.2.0 | 一致 |
| G++ | 15.2.0 | 15.2.0 | 一致 |
| make | 4.4.1 | 4.4.1 | 一致 |
| gdb | 17.1 | 17.1 | 一致 |
| valgrind | 3.26.0 | 3.26.0 | 一致 |
| strace | 6.19 | 6.19 | 一致 |
| ltrace | 0.7.91 | 0.7.91 | 一致 |
| binutils（objdump） | 2.46 | 2.46 | 一致 |
| cmake | 4.2.3 | 4.2.3 | 一致 |
| ninja | 1.13.2 | 1.13.2 | 一致 |
| pkg-config | 2.5.1 | 2.5.1 | 一致 |
| git | 2.53.0 | 2.53.0 | 一致 |
| gh | 2.46.0 | 2.46.0 | 一致 |
| python3 | 3.14.4 | 3.14.4 | 一致 |
| curl | 8.18.0 | 8.18.0 | 一致 |
| clangd | 21.1.8 | 21.1.8 | 一致 |
| clang-format | 未钉住 | 21.1.8 | — |
| nvim | 0.11.6 | 0.11.6 | 一致 |
| starship | 1.22.1 | 1.22.1 | 一致 |
| fzf | 0.67.0 | 0.67.0 | 一致 |
| zoxide | 0.9.8 | 0.9.8 | 一致 |
| tmux | 未钉住 | 3.6 | — |
| ripgrep（rg） | 未钉住 | 15.1.0 | — |
| fd-find（fdfind） | 未钉住 | 10.3.0 | — |
| bat（batcat） | 未钉住 | 0.25.0 | — |
| ghostty | 1.4.0 | 1.4.0 | 一致 |
| apache2-utils（ab） | 2.3 | 2.4.66-2ubuntu2.10（`ab -V` 报 2.3） | 一致 |
| manpages-dev | 6.17-1 | 6.17-1 | 一致 |
| manpages-zh | 1.6.4.3-1 | 1.6.4.3-1 | 一致 |
| fonts-noto-cjk | 未钉住 | 1:20240730+repack1-1build1 | — |
| VS Code | 未钉住 | 1.151.1（`work/system-versions.txt` 因脚本以 root 采集记成「未装」） | — |

### 用户层 / 桌面 / 输入法

| 工具 | 参照机（versions.env） | 目标机实际 | 结果 |
| --- | --- | --- | --- |
| Node / npm | 26.13.1 / 11.20.0 | 26.13.1 / 11.20.0 | 一致 |
| opencode（CLI） | 2.6.6 | 2.6.6 | 一致 |
| uv | 0.13.9 | 0.13.9 | 一致 |
| Go | 1.27.4 | 1.27.4 | 一致 |
| gopls | 0.24.0 | 0.24.0 | 一致 |
| ruff | 0.17.6 | 0.17.6 | 一致 |
| stylua | 2.6.0 | 2.6.0 | 一致 |
| shfmt | 3.14.1 | 3.14.1 | 一致 |
| marksman | 2026-02-08 | 2026-02-08 | 一致 |
| taplo | 0.10.0 | 0.10.0 | 一致 |
| fcitx5 | 5.1.19-1 | 5.1.19-1 | 一致 |
| WeTypeX（fcitx5-wetypex） | 3.0.2.689-1 | 3.0.2.689-1 | 一致 |
| WowType | 0.7.14-1~ubuntu26.04 | 0.7.18-1~ubuntu26.04 | 版本差（不阻塞） |
| Clash Verge | 2.6.0 | 2.6.0 | 一致 |
| Firefox | 160.0.1-1 | 验收时 snap 154.0-1；18:17 已移除 | 版本差；现状见下 |
| 全局 npm 包 | 9 个（basedpyright@1.40.2、bash-language-server@5.8.1、prettier@3.10.1、typescript-language-server@6.1.0、typescript@6.0.3、vscode-langservers-extracted@4.10.0、yaml-language-server@2.0.0、@getnote/cli@1.12.0、@kud/opencode-sessions-cli@1.0.0） | B-3 `install-user.sh` 核对一致 | 通过 |
| 技能目录 | 10 个 | 10 个 | 通过 |

## 验收后的变动（2026-12-29，用户自行操作）

- Firefox：14:08 试过 apt 版降级（162.0.2~build1）；14:49 安装 `brave-browser 1.101.68`；15:06 改回 snap 过渡包 `1:1snap1-0ubuntu9.1`；18:17–18:18 `snap remove firefox` 并 `apt purge firefox`。当前没有 Firefox。
- 另外安装：`microsoft-edge-stable 159.0.4402.72-1`（09:22）、`keyd 2.5.0-5`（09:58）。

## 硬件小毛病与未完成事项

要点同交接包 `work/hardware-quirks.md`：

- 麦克风：Live 验收时没测；装机后 B-6 第 6 项已确认可用。
- 外接显示器：仍未验证（手边没有外接显示器；可选，不阻塞）。
- 第 1 项重启自启：重启、输磁盘口令、登录桌面通过；输入法自启通过；Clash Verge 未自启，用户手动打开后开启了「开机启动」（已生成 `~/.config/autostart/Clash Verge.desktop`，未再重启验证）；opencode TUI 不随登录自启，需在交接包目录执行 `opencode`（参照机同样无开机自启，后台服务随 TUI 拉起）。
- 第 8 项：重启后 opencode 对话正常，锁屏解锁后正常。
- 其他未完成 / 已知偏差：B-5 双向同步演练延后（用户决定）；bdpan 跳过（用户选择）；B-4 的 switchkey 跳过（用户选择）；GitHub PAT scope 是 `repo` 而非脚本要求的 `public_repo`（用户点名保留继续）；`~/.config/opencode` 本机不是 git 仓库，`snapshot.sh` 跑不了。
- 参照机侧待办：交接包的三处 `snap hold` / `starship zoxide` 修复要带回参照机（修复包在移动硬盘 `thinkbook-bundle/carry-back-20261229/`）；五份验收文件带回参照机复核（见交接包 `work/progress.md`）。

## 2026-12-30 复核与同步之后

上面各节是 2026-12-29 验收当时的记录，原样保留。这一节记 12-30 在参照机上复核、两边同步之后的变化；和上面不一致的地方，以这一节为准。

- **WowType**：参照机 12-30 上午也由自带更新包升到 0.7.18-1~ubuntu26.04，两边一致。目标机交接包里的 `payload/versions.env` 已换成 12-30 打包的那份（`WOWTYPE_VERSION=0.7.18-1~ubuntu26.04`，`FIREFOX_VERSION` 为空）。
- **Firefox**：两台机器都已移除，都是 Brave 1.101.68 加 Edge 159.0.4402.72。交接包从 12-30 起 `toolchain:FIREFOX` 只记录、不比对。
- **GitHub PAT 的 scope**：`verify-gh-issue.sh` 已改成 `repo` 和 `public_repo` 都算过，scope 是 `repo` 不再算偏差。
- **`~/.config/opencode`**：12-30 已建成 Git 仓库（只有本地，没有远端），`snapshot.sh` 可用。交接包的引导脚本以后在新机器上会自动建。
- **Clash Verge 开机启动**：12-30 重启后已验证会随登录自己起来。
- **「参照机侧待办」两条都已完成**：三处修复 12-29 带回参照机并合入；五份验收文件 12-30 复核完毕。移动硬盘上的 `carry-back-20261229/` 已删除，上面提到的那个路径不存在了。
- **目标机的交接包**：`scripts/` 下的 `bootstrap.sh`、`install-system.sh`、`verify.sh`、`verify-toolchain.sh` 和 `payload/versions.env` 已换成 12-30 的版本，`MANIFEST.sha256` 对应的 5 行已更新。
- **交接文档和脚本**：参照机上 12-30 同步进了本仓库的 `setup/`（提交 8a4484c），以后以这里为准。
