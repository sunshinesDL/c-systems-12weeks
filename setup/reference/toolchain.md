# 工具基线表

> 专题，B-1 核对系统层版本、B-6 验收不过的时候查。两台机器共用这一张表：参照机和目标机跑的都是 `bash scripts/verify-toolchain.sh`。

## 怎么核对

```bash
bash scripts/verify-toolchain.sh --versions   # 只比版本
bash scripts/verify-toolchain.sh              # 版本 + 冒烟测试（多文件构建、ASan、TSan、valgrind、gdb、strace、cmake+ninja、ab）
```

- **以 `payload/versions.env` 为准。** 它是打包当天在参照机上用同一个脚本的 `--dump` 生成的，两边的提取方式是同一段代码。下面的表里写的版本是打包当天的值，只是给人看的。
- **比的是上游版本**，不含 `-` 之后的发行版修订号：apt 的安全更新会让修订号不同，那不算不一致。python3 和 clangd 只比主.次。
- **`LTRACE`、`NINJA`、`PKG_CONFIG`、`APACHE_BENCH` 四项也登记了版本**（参照机 2026-12-22 装齐之后打的包），和别的工具一样比对。只有版本表里值为空的工具才只验装了没，现在没有空值。
- **`FIREFOX` 只记录、不比对**（2026-12-30 起）：它是 snap，会自己升级，两台机器装不装、升到哪也各自定（之后两台都换成了 Brave 和 Edge）。结果里照实写本机的版本或「未装」，算通过。
- 冒烟测试不过时，源文件和输出留在它指出的临时目录里，可以带回去看。

## 基线

| 工具 | 参照机版本 | 来源 | 用在哪一段 | 验收命令 |
| --- | --- | --- | --- | --- |
| gcc、g++ | 15.2.0 | apt（build-essential） | 全程 | `gcc --version` |
| GNU Make | 4.4.1 | apt | 第 1、3、5 周，第 10～12 周 | `make --version` |
| gdb | 17.1 | apt | 第 2 周起 | `gdb --version` |
| valgrind | 3.26.0 | apt | 第 3、6、8 周 | `valgrind --version` |
| strace | 6.19 | apt | 第 5 周 | `strace --version` |
| ltrace | 0.7.91 | apt | 第 5 周 | `ltrace --version` |
| binutils（objdump、readelf、nm、ar） | 2.46 | apt | 第 2、4 周 | `objdump --version` |
| cmake | 4.2.3 | apt | 第 10～12 周 | `cmake --version` |
| ninja | 1.13.2 | apt | 第 10～12 周 | `ninja --version` |
| pkg-config | 2.5.1 | apt | 第 10～12 周 | `pkg-config --version` |
| git | 2.53.0 | apt | 全程 | `git --version` |
| gh | 2.46.0 | apt | 第 10～12 周 | `gh --version` |
| python3 | 3.14 | apt | 测试脚本，第 7～9 周 | `python3 --version` |
| curl | 8.18.0 | apt | 第 7～9 周 | `curl --version` |
| ab | 2.3（ab 自己的版本号，不是 apache2-utils 包的） | apt（apache2-utils） | 第 8～9 周 | `ab -V` |
| clangd、clang-format | llvm-21 | apt | Neovim 的 C 补全和格式化 | `clangd --version` |
| manpages-dev、manpages-zh | 6.17、1.6.4.3 | apt | 查手册 | `verify.sh` 的 `shell:man` |
| tmux、ripgrep、fd-find、bat | 略 | apt | 终端和 Neovim | 各自的 `--version` |
| Neovim | 0.11.6 | apt，加 `nvim-config/install-system.sh` | 编辑器 | `nvim --version` |
| starship、fzf、zoxide | 1.22.1、0.67.0、0.9.8 | apt | shell | 各自的 `--version` |
| Ghostty | 1.4.0 | snap，classic | 终端 | `ghostty --version` |
| Node、npm | 26.13.1、11.20.0 | 官方二进制包，在 `~/.local/lib/nodejs`（引导段从离线包解压） | opencode 和语言服务器 | `node --version` |
| opencode | 以打包当天为准（见 `payload/versions.env` 的 `OPENCODE_VERSION`） | npm 全局 `@opencode/cli`（引导段从离线包解压） | AI 辅助 | `opencode --version` |
| uv、Go、gopls 及语言服务器 | 0.13.9、1.27.4、0.24.0 等 | `scripts/install-user.sh`（由 `nvim-config/install-user.sh` 合并而来），版本都钉在 `payload/versions.env` | Neovim 的语言功能 | `verify-toolchain.sh --versions`、`verify.sh` 的 `nvim:checks` |
| fcitx5、WeTypeX、WowType | 5.1.19、3.0.2.689、0.7.14 | apt 加 `ime-voice/install.sh` | 中文输入 | `./install.sh check` |
| Clash Verge Rev | 2.6.0 | GitHub Release 的 deb（`fetch-clash-deb.sh` 下载，引导段安装）。2026-12-28 从 2.5.10 改：参照机 12-22 被应用自动升级了 | 代理 | `/rules` |
| Noto CJK 字体 | 略 | apt | 中文显示 | `fc-list :lang=zh family` |
| Firefox | 可选，只记录不比对（两台机器后来都换成 Brave 和 Edge） | snap（系统自带） | 浏览器 | 人工 |

## 可选加装

**不进基线，两台机器装不装各自决定：** `clang`、`lld`、`shellcheck`、`jq`、`tree`、`wget`、`python3-pip`、`netcat-openbsd`、`tcpdump`、`iperf3`、`dnsutils`。对学系统和后端有帮助，但参照机上没有，所以不算两台机器的共同基线。目标机上由 `install-system.sh` 顺带装上，个别装不上只记下。
