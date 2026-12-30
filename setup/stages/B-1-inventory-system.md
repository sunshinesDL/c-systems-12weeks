# B-1　盘点与系统层

> 执行者：B。前置阶段：无（这是执行者 B 的第一个阶段）。预计用时：40～70 分钟，几乎全是等系统层安装。本阶段一段。
> 系统层安装要 root，由**用户在另一个终端里**运行（硬规则 3）。你不跑 `sudo`，也不找 `pkexec` 之类的办法绕。

## 进入条件

逐条核对，任何一条不满足就停下告诉用户，不要绕过：

- （只读命令）引导段真正走完了：`test -f work/bootstrap.done && echo 完成`（沙箱演练用的 `--skip-sudo` 模式不写这个文件）
- （只读命令）引导段放的东西在位、可执行：`test -x ~/Dev/env/ubuntu-dev-setup/ime-voice/install.sh && test -x ~/.config/opencode/scripts/snapshot.sh && ls ~/.agents/skills >/dev/null && echo 在位`
- （本来就是）你能对话，说明模型接口是通的。不通就停下，按 `reference/credentials.md` 让用户核对 API Key
- `work/progress.md` 里没有 B 开头的行属正常：执行者 B 只看 B 开头的行，本阶段新建自己的那份（A 的那份在 WSL 里，擦盘时没了）

## 本阶段做什么

**1.（你）新建 `work/progress.md`**。状态只有进行中、等用户、完成三种，只有「完成」的阶段才算通过。表头写「阶段 | 状态 | 更新时间 | 停在哪 / 备注」，把 B-1 记成「进行中」。

**2.（你）盘点**：`bash scripts/inventory-linux.sh`。只读。产出 `work/inventory-linux-report.md`：系统版本和内核、主机名和用户、磁盘布局（`lsblk`，要有 `crypto_LUKS`）、显卡驱动、会话类型、网络、APT 源、相关包的安装情况、snap 列表、`id -u`、locale、时区、移动硬盘上离线包是否齐全、Node 和 opencode 的版本。报告末尾是「与文档假设的核对」，退出码 2 表示有「停下」项。发现对照这张表：

| 发现 | 怎么处理 |
| --- | --- |
| 不是 Ubuntu 26.04，或用户名不是 `reborn` | 停下。路径假设全部失效，交回用户决定 |
| 没启用 LUKS | 注意。和已确认的决定不符，要不要重装由用户定 |
| 显卡不是 `amdgpu`，或会话不是 Wayland | 注意，记进 `work/hardware-quirks.md`（脚本遇到「注意」会自己建这个文件） |
| `id -u` 不是 1000 | 注意。clash 域 SOP 里控制接口的路径带着 `users/1000`，后面要相应改 |
| 移动硬盘上的离线包缺文件 | 回不去 Windows 了。缺的按 `reference/network.md` 在线获取 |
| apt 的锁被占 | 等它结束，不去抢 |

顺带看一眼 npm 的源（只读）：`npm config get registry` 应输出 `https://registry.npmmirror.com`（末尾有没有斜杠都行）。引导段在没有 `~/.npmrc` 时写入了这一行，和参照机一致；已有的 `~/.npmrc` 不动。不是这个值就告诉用户一句，不阻塞：包里的脚本都显式指定了源，受影响的只有 opencode 配置里 MCP 的 `npx`。

**3.（你）问用户 Live 环境验收的结果**（报告在移动硬盘的 `thinkbook-bundle/work/live-hw-report.txt`，插上移动硬盘就能读）。把里面记下的可接受项（Wi-Fi 会断流、扬声器之类）抄进 `work/hardware-quirks.md`；没有可接受项、脚本也没建这个文件的话，不建。

**4.（用户）系统层安装**，在另一个终端里：

```bash
cd ~/thinkbook-native-linux && sudo bash scripts/install-system.sh
```

要 20～40 分钟，联网，**不走代理**（所以 Clash Verge 先别打开）。它依次做：确认软件源是清华镜像，`apt-get update` 和 `apt-get full-upgrade`；装学习工具链和 Neovim 的系统层；装 Ghostty 的 snap（classic，并 hold 在这个版本）；配微软的 apt 源、装 VS Code；装可选加装的那批工具；把各工具的版本写进 `work/system-versions.txt`。幂等，可重跑。终端输出同时记在 `work/install-system.log`。

**5.（你）用户跑完之后核对版本**：

```bash
bash scripts/verify-toolchain.sh --versions        # 只比版本，每一项都要 PASS
```

每一项都要 PASS。`LTRACE`、`NINJA`、`PKG_CONFIG`、`APACHE_BENCH` 四项也登记了版本（参照机 2026-12-22 装齐之后打的包），同样要比对；见 `reference/toolchain.md`。

**6.（你）确认没有 apt 或 dpkg 还在跑**：`pgrep -x 'apt|apt-get|dpkg'` 没有输出。有的话等它结束——下一步要打开 Clash 的 TUN，apt 的大流量不该走代理。

## 停下条件

| 情况 | 怎么办 |
| --- | --- |
| 不是 Ubuntu 26.04，或用户名不是 `reborn` | 停下，交回用户决定 |
| `inventory-linux.sh` 以退出码 2 结束 | 停下，把报告末尾「与文档假设的核对」原样告诉用户 |
| `install-system.sh` 中途停下 | 把 `work/install-system.log` 的最后 30 行告诉用户。处理之后由用户重跑同一条命令，它会接着做 |
| `verify-toolchain.sh --versions` 有 FAIL | 报「没装或不可用」：多半是系统包没装全，请用户重跑 `install-system.sh`。报「本机 X，参照机 Y」是版本和参照机不同：先记进 `work/`，B-6 收尾时写进学习仓库的 `setup/env-baseline.md`，不阻塞（见 `reference/troubleshooting.md` 的 `toolchain:*`） |

## 产出

- `work/inventory-linux-report.md`、`work/hardware-quirks.md`（有才建）、`work/system-versions.txt` 和 `work/install-system.log`（这两份是 `install-system.sh` 写的）

## 完成后

1. 把 `work/progress.md` 里 B-1 改成「完成」，备注写内核版本、`verify-toolchain.sh --versions` 的结果、`hardware-quirks.md` 里记了几条。
2. 告诉用户：「B-1 完成。下一步你先打开 Clash Verge：安装服务模式，导入订阅，开启 TUN 模式，关闭系统代理（和参照机一致）。弄好之后对我说『做 B-2』。」然后停下。
