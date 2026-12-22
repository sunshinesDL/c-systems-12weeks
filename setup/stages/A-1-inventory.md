# A-1　盘点

> 执行者：A。前置阶段：无（这是第一个阶段，`work/progress.md` 不存在就新建）。预计用时：1～2 小时。本阶段一段。
> **全部只读**：不改任何文件、不装任何东西、不弹需要密码的提示。Windows 侧的命令由你按下面的规格现场编写（硬规则 4 的例外），放进 `work/on-site/`。

## 进入条件

逐条核对，任何一条不满足就停下告诉用户，不要绕过：

- （只读命令）在交接包目录里 `sha256sum -c MANIFEST.sha256 --quiet; echo $?` 打印 0
- （只读命令）`ls stages/user/start.md scripts/bootstrap.sh scripts/fetch-clash-deb.sh payload/versions.env` 没有报错

## 本阶段做什么

**1.（你）自检**，结果写进 `work/selfcheck.md`。全部只读：

| 查什么 | 怎么查 | 不符合时 |
| --- | --- | --- |
| 是不是 WSL2 | `grep -qi microsoft /proc/version`；`WSL_UTF8=1 wsl.exe -l -v` 看 VERSION 是 2 | WSL1 停下：这套脚本按 WSL2 写的 |
| 能不能调用 Windows 程序 | `command -v powershell.exe cmd.exe robocopy.exe`，再跑 `powershell.exe -NoProfile -NonInteractive -Command '$PSVersionTable.PSVersion.ToString()'` | 不行：Windows 侧的脚本交给用户在 PowerShell 里运行，你只读结果 |
| Windows 用户目录 | `powershell.exe -NoProfile -Command '$env:USERPROFILE'`，用 `wslpath` 转成 `/mnt/c/Users/<名字>` | — |
| 本发行版 | `lsb_release -ds`、`uname -r`、`getent passwd "$USER"` | 预期 Ubuntu 24.04，默认 shell 可能还是 zsh |
| 代理 | 当前这个非交互环境里 `curl -s -o /dev/null -w '%{http_code}\n' -m 15 https://github.com` | 不是 200：按 `reference/network.md` 处理 |
| 旧交接包 | `ls ~/wsl-laptop-align /mnt/c/Users/<名字>/Downloads/wsl-laptop-align-*.zip` | 只记录，不执行 |
| WSL 家目录可用空间 | `df -h ~` | 不到 5 GB：注意，下载的文件直接写到移动硬盘上 |
| 你自己 | `opencode --version`，记下版本；然后**不看任何文件**，把 `AGENTS.md` 的九条硬规则逐条复述进 `work/selfcheck.md` | 复述不出来：停下。执行规则没被加载，后面的规则就约束不住，把情况带回参照机的会话 |

**2.（你）编写盘点脚本**，放进 `work/on-site/`，全部是只读查询。Windows 侧的查询都通过 `powershell.exe` 从 WSL 里发起；**PowerShell 脚本一律存成 UTF-8 带 BOM**，否则中文 Windows 上的 Windows PowerShell 会把中文读成乱码。产出 `work/inventory-report.md`（密钥类的值遮掉，可以给用户看）和 `work/sizes.csv`：

| 类别 | 采集什么 | 要点 |
| --- | --- | --- |
| 身份与硬件 | 系统版本、机型、BIOS 版本和日期、CPU、内存、显卡、网卡、磁盘和分区、电池 | `Win32_OperatingSystem`、`Win32_ComputerSystem`、`Win32_BIOS`、`Win32_Processor`、`Win32_VideoController`、`Get-NetAdapter`、`Get-Disk`、`Get-Partition`、`Get-Volume`。预期：Ryzen 7 H 255、Radeon 780M、32 GB、一块 NVMe |
| 无线网卡 | 型号 | `Get-NetAdapter` 的 `InterfaceDescription`。用户报的是 Realtek RTL8852BE-VD |
| BitLocker | 是否开启（非管理员的粗判） | 读 `Shell.Application` 的 `System.Volume.BitLockerProtection`：1 是已开启，2 是关闭，其它值写「需确认」。未验证 |
| 系统映像工具 | 控制面板里有没有「备份和还原 (Windows 7)」；`wbadmin` 命令在不在 | `Get-Command wbadmin`。`wbadmin` 在家庭版上通常没有，图形界面各版本都有。Windows 11 26H2 上这套老工具还在不在，未验证 |
| 各分区的已用空间 | C 盘和其它分区的已用字节数 | 决定系统镜像的大小 |
| U 盘 | 手边有几个 U 盘、容量、现在装的是什么 | 问用户。需要两个：Ubuntu 安装 U 盘，和做恢复介质用的第二个（16 GB 以上，内容可清空） |
| 已知文件夹的真实位置 | 桌面、文档、图片、下载等是否被 OneDrive 重定向 | 读注册表 `User Shell Folders`，以实际路径为准 |
| 个人数据的大小 | 每个已知文件夹、聊天软件数据目录、OneDrive 目录的文件数和字节数 | 用 robocopy 的 `/L` 清单模式统计，不打开文件。微信的数据目录常见的是 `文档\xwechat_files` 或 `文档\WeChat Files`，QQ 是 `文档\Tencent Files`，以实际看到的为准 |
| 开发者配置 | `.ssh`、`.gitconfig`、`.gnupg`、`.wslconfig`、Windows Terminal 的 `settings.json`、VS Code 的用户设置和扩展列表、PowerShell 配置 | 只记录路径和是否存在。`.ssh`、`.gnupg` 只列文件名 |
| 已安装应用 | 应用清单、`winget export`（有 winget 时） | — |
| WSL | 全部发行版的名字、版本、状态，各自 vhdx 的大小，`.wslconfig` | `WSL_UTF8=1 wsl.exe -l -v`。Docker 之类的发行版可能很大，是否备份由用户定 |
| 当前发行版内部 | 家目录各顶层目录的大小、仓库清单（三层内的 `.git`）、opencode 和 nvim 配置目录里有哪些文件 | 只列名字 |
| 移动硬盘 | 盘符、文件系统、剩余空间 | 用户报的是 2 TB 的希捷。没插着就请用户插上再查 |
| 网络 | 清华镜像、npmmirror、GitHub 直连和经代理各自的状态码与速度 | 代理变量按 `reference/network.md` 的办法带上 |

**3.（你）容量核算**，写在报告里：备份总量 = 各 WSL 发行版 vhdx 大小之和 + 个人数据 + 配置 + 系统镜像（按各分区已用空间的 1.2 倍估）；离线包不到 1 GB。移动硬盘剩余空间要不少于两者之和的 1.2 倍。

**4.（你）写 `work/backup-plan.md`**：要备份的清单——每个要复制的顶层目录和它的字节数、要导出的 WSL 发行版、`config\` 里要放的每一项（照 `reference/backup-checklist.md`）；用户手工做的四样（`stages/user/manual-backup.md`）列成待办。抬头写「待用户确认」。报告的末尾必须有「与文档假设的核对」。

**5.（你）把报告和备份清单交给用户**，逐条说清「需确认」的项，然后停下等用户确认。盘点发现对照这张表处理：

| 盘点发现 | 怎么处理 |
| --- | --- |
| CPU 不是 Ryzen 7 H 255，或没有 Radeon 780M | 注意。不影响做法，Live 验收的重点相应调整 |
| 无线网卡不是 RTL8852BE | 注意。不影响做法，Live 验收里 Wi-Fi 的预期驱动相应调整 |
| 磁盘不止一块，或还有数据分区 | 需确认：安装时选哪一块，另一块怎么处理 |
| BitLocker 开着，恢复密钥没保存在这台电脑以外 | 停下。先让用户导出恢复密钥（`stages/user/manual-backup.md` 第 1 样）。以后改 BIOS 设置可能触发恢复提示，恢复系统镜像时也要用它 |
| 手边没有第二个 16 GB 以上的 U 盘 | 停下。可恢复的 Windows 是清盘的硬门禁。可以先做别的准备，等 U 盘到了再继续 |
| 内置的系统映像工具不可用 | 需确认。备选是 Clonezilla 之类的整盘镜像工具，要再做一个启动 U 盘，多花一两个小时；或者由用户重新决定要不要保留可恢复的 Windows |
| 移动硬盘是 FAT32，不是 NTFS，或空间不够 | 需确认：系统映像通常要求目标是 NTFS，FAT32 还会让 WSL 导出失败。**不得擅自格式化。** 空间不够就停下 |
| OneDrive 里有没下载到本机的文件 | 需确认：等同步完成再备份，或者用户确认数据都在云端、不备份。直接复制会触发逐个下载，慢且可能失败 |
| 当前环境访问 GitHub 不是 200 | 按 `reference/network.md` 处理，处理后重新验证 |
| 家目录里已经有 `thinkbook-native-linux` | 需确认是否覆盖 |

## 停下条件

| 情况 | 怎么办 |
| --- | --- |
| 自检时复述不出九条硬规则 | 停下，把情况带回参照机的会话 |
| 处理表里的「停下」项（BitLocker 恢复密钥未外存、没有第二个 U 盘、空间不够） | 停下，告诉用户缺什么 |
| 你想执行的命令不是只读的 | 不要执行。盘点阶段不改任何东西 |

## 产出

- `work/selfcheck.md`、`work/inventory-report.md`、`work/sizes.csv`、`work/backup-plan.md`（待用户确认）、`work/on-site/` 里你写的脚本

## 完成后

1. 把 `work/progress.md` 里 A-1 写成「等用户」，备注写「盘点完成，等用户确认备份清单」。
2. 告诉用户：「A-1 的盘点做完了，备份清单在 `work/backup-plan.md`。请逐条回答『需确认』的项，确认清单之后对我说『清单确认了，做 A-2』。」然后停下。
