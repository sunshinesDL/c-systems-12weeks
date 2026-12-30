# 两台机器之间什么同步、什么不同步

> 专题，想「这个东西要不要也搬到另一台机器」的时候查。

## 同步与不同步

| 类别 | 内容 |
| --- | --- |
| 经 GitHub 仓库同步（`sunshinesDL/c-systems-12weeks`，public） | 学习代码、笔记、12 周计划、交接文档和脚本 |
| 一次性搬运，之后各走各的 | `~/Dev/env/ubuntu-dev-setup` 目录树、`~/.config/` 下的各项配置、`~/.agents/skills/`、opencode 的配置 |
| 不同步 | opencode 的会话和数据库、Clash 的订阅、各机器自己的凭据 |

交接文档和脚本（`HANDOFF.md`、`AGENTS.md`、`stages/`、`reference/`、`scripts/`、`pack.sh`、`selftest.sh`）同时放在学习仓库的 `setup/` 里，由参照机那边提交和同步（B-5 克隆下来就有）。`payload/`、`MANIFEST.sha256`、`work/` 不进仓库，所以 `setup/` 里的脚本不能直接跑；要跑的是交接包里的那一份。

**同步没有自动机制**：参照机每改一次包、演练通过之后，要手工做一遍下面这几条（2026-12-22 到 12-30 之间漏了，仓库里的 `setup/` 一直是 12-22 的版本，带着后来修掉的 `snap hold` 漏洞）：

```bash
cd ~/Dev/c-systems-12weeks && git pull --rebase
K=~/文档/thinkbook-native-linux
for f in AGENTS.md HANDOFF.md pack.sh selftest.sh; do cp -p "$K/$f" setup/$f; done
rm -r setup/stages setup/reference setup/scripts && cp -a "$K"/{stages,reference,scripts} setup/
find setup -name '__pycache__' -prune -exec rm -r {} +
git status --short          # 看一眼改了哪些，应当只有 setup/ 下的文件
git add -A setup && git commit -m "setup: sync handoff docs and scripts（日期）" && git push
```

目标机上已经装好的那份 `~/thinkbook-native-linux/` 不会跟着更新（它的 `MANIFEST.sha256` 钉着旧脚本）；要让某个脚本的修复在目标机上生效，从 `setup/scripts/` 拷过去，再更新清单里对应的那一行。仓库是 public：不要把密钥、订阅链接、个人配置放进去。

**已知缺口：** 两台机器的 `~/Dev/env/ubuntu-dev-setup` 会各自演化，改了一边另一边不知道。哪天需要同步，再决定是否把它变成私有仓库。它里面的 `agents-md-history/` 是一个嵌套的独立 Git 仓库，动手前要先处理。

## 与参照机的已知差异

| 方面 | 参照机 | 目标机 |
| --- | --- | --- |
| 主机名 | 参照机自己的 | `thinkbook` |
| 用户名 | `seven` | `reborn`（2026-12-28 定）。交接包的检查项以它为准（`inventory-linux.sh`、`verify.sh` 读 `THINKBOOK_TARGET_USER`，不设就是 `reborn`）；`ubuntu-dev-setup` 各 SOP 里写的 `/home/seven/...` 是参照机的路径，照着做时换成 `~/` |
| 时区 | `Asia/Kuala_Lumpur`（2026-12-28 起，有意改的） | `Asia/Shanghai`（安装器里设的，B-6 验）。时区不进包；参照机演练里 `system:timezone` 列为预期失败 |
| 屏幕 | 外接显示器，固定位置 | 内置高分屏，缩放比例和 Ghostty 的字号可能要调。带过去的 Ghostty 配置没有写字号，用的是默认值 |
| 电源 | 一直插电 | 用电池时性能和风扇策略不同 |
| 浏览器 | Firefox、Edge、Chromium | 只有 Firefox。Edge 和 Chromium 可选，按参照机的 apt 源配置 |
| LocalSend | 有 | 可选（snap） |
| VS Code | deb 版 | 也装 deb 版，微软官方 apt 源 |
| 翻译、截图、剪贴板、鼠标 | 有（pot / Manggo / Plyph、Snipaste、Clipboard Indicator、Solaar） | 没有。各自的域文档在交接包里，以后想做再按文档做 |
| VMark | 有 | 没有 |
| opencode 的会话历史 | 有 | 从零开始 |
| `ubuntu-dev-setup/temp/` | 有 | 不带 |
| `ubuntu-dev-setup/ime-voice/input-method-panel-caret-status-indicator/` | 有（进行中的工作） | 不带 |
| Input Method Panel 扩展的光标状态补丁（输入光标旁常驻「中 / 英」状态标签） | 有：2026-12-22 打的本地补丁，当时还在等注销重登后验收 | 没有。`ime-voice/AGENTS.md` 里「Input Method Panel 打了本地补丁」那一段和它指向的 `apply-kimpanel-patch.sh` 说的是参照机；补丁的材料在上面那个不带的目录里，目标机上不要去找 |
| 系统更新调度 | snap 侧改成了半月一次 | 保持系统默认。想改要先确认接受安全更新的延迟 |

## 这次不做的

- 百度网盘 CLI 的安装和登录：技能目录随包带走，CLI 按 `baidu-netdisk-config` 的 SOP 另行处理。
- 把 Windows 里的软件逐个装到 Ubuntu 上：不做。只留一份能整体恢复的系统镜像。
- 把 `ubuntu-dev-setup` 变成 Git 仓库，或同步两台机器的系统配置。
