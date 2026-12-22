# A-2　备份

> 执行者：A。前置阶段：A-1。预计用时：看数据量，可能几个小时。**本阶段分两段**：第一段做到把自导出的 `.ps1` 交给用户就停；用户退出 opencode、在 PowerShell 里运行它、重开 opencode 之后再说一次「做 A-2」，从第二段接着做。
> 备份脚本由你按下面的规格现场编写，放进 `work/on-site/`（硬规则 4 的例外）：幂等，重跑接着做；每个目录一个日志；每条 robocopy 先加 `/L` 预演，汇总给用户看过，再真跑。

## 进入条件

逐条核对，任何一条不满足就停下告诉用户，不要绕过：

- （用户确认）用户说了「清单确认了，做 A-2」。这句话就是对备份清单的确认：把它和时间写进 `work/backup-plan.md` 的抬头（改成「用户已确认」），把 `work/progress.md` 的 A-1 改成「完成」，再核对下面几条
- （只读命令）`grep -q '用户已确认' work/backup-plan.md`
- （只读命令）移动硬盘插着、是 NTFS，剩余空间够：`lsblk -f` 看 `FSTYPE` 是 ntfs；`df -h /mnt/<盘符>` 的可用空间不少于 `work/backup-plan.md` 里的容量核算。FAT32 就停
- （只读命令）这是哪一段：`work/progress.md` 里没有 A-2 的行，或者 A-2 是「进行中」→ **第一段**，从第 1 步做起；A-2 是「等用户」且备注写着「停在 WSL 自导出」→ 用户已经重开，**从第 7 步（第二段）接着做**，第 1～6 步不要重做

## 本阶段做什么

**第一段**

**1.（你）列出要退出的软件**（微信、QQ、浏览器、IDE，按盘点结果），交给用户。**（用户）准备**：插好移动硬盘，接上电源，退出这些软件，等 OneDrive 同步完成，备份期间别让电脑睡眠。

**2.（你）定下备份目录** `<盘符>:\thinkbook-backup-<日期>\`（WSL 里是 `/mnt/<盘符>/thinkbook-backup-<日期>/`），按 `reference/backup-checklist.md` 的结构建子目录。把目录名记进 `work/progress.md` 的备注，第二段要用同一个。

**3.（你）导出其它发行版并校验**（执行者自己所在的这个不在这一步里）：

```bash
WSL_UTF8=1 wsl.exe --export <发行版名> 'E:\thinkbook-backup-<日期>\wsl\<发行版名>-<日期>.tar'
```

每个 tar 都要校验：大小大于 0；`tar -tf` 能列出；抽出 `etc/lsb-release` 和家目录里任意一个文件，与原文件比对。`wsl -l -v` 的输出和 `.wslconfig` 也放进 `wsl\`。

**4.（你）写自导出的脚本** `work/on-site/export-wsl.ps1`（UTF-8 带 BOM）。内容就两条：`wsl --terminate <本发行版名>`，然后是和上面同一条 `wsl --export`。不要自己去导出自己所在的发行版——在运行中导出自己也多半可行，但未验证，只作为用户不想中断时的备选。

**5.（你）把脚本交给用户，停。** 用 `wslpath -w work/on-site/export-wsl.ps1` 得到 Windows 路径。

**第二段（用户重开 opencode 之后）**

**6.（你）校验自导出的 tar**，和第 3 步一样的三项。没通过：把 `.ps1` 再交给用户重跑一次。

**7.（你）robocopy 逐目录复制个人数据。** 每个顶层目录一条，**先带 `/L` 预演**，把汇总（每个目录会复制多少文件、多少字节）给用户看过，**再去掉 `/L` 真跑**。骨架（路径按盘点到的实际位置改）：

```bash
B='E:\thinkbook-backup-<日期>'
for d in Desktop Documents Pictures Videos Downloads Music; do
  robocopy.exe "C:\\Users\\<名字>\\$d" "$B\\windows\\Users\\<名字>\\$d" \
    /E /COPY:DAT /DCOPY:DAT /R:1 /W:1 /XJ /MT:16 /NP /NFL /NDL "/UNILOG:$B\\logs\\robocopy-$d.log" /L
  echo "$d 退出码 $?"
done
```

- 退出码小于 8 算成功，大于等于 8 要看日志。
- `/UNILOG` 写出来是 UTF-16，读的时候要转码；robocopy 在控制台的输出是 GBK。
- `/XJ` 跳过目录联接，避免绕进 `AppData` 或 OneDrive 的循环结构。
- 只复制盘点确认过的目录。不整盘复制 `AppData`。

**8.（你）配置与清单**，放进 `config\`：`.ssh`、`.gitconfig`、`.gnupg`（**整个目录复制，不显示内容**）、Windows Terminal 的 `settings.json`、VS Code 的用户设置和扩展列表、PowerShell 配置、`.wslconfig`、应用清单（`Get-StartApps`、`winget export`）。

**9.（你）写 `README.md` 和 `MANIFEST.sha256`**：README 写这份备份是什么、何时生成、来自哪台机器、怎么校验，并写明系统镜像在移动硬盘**根目录**的 `WindowsImageBackup\` 下、不在这棵树里。`MANIFEST.sha256` 是配置和清单类文件的全量校验和，大数据只记数量和字节数。

**10.（你）核对用户手工做的四样**（`stages/user/manual-backup.md`）都做了；没做的记下来，告诉用户。然后提醒：接下来由用户做系统镜像和恢复介质（`stages/user/windows-image-and-recovery.md`）。

## 停下条件

| 情况 | 怎么办 |
| --- | --- |
| 到了第 5 步 | 停。等用户退出 opencode 去跑那个 `.ps1`，不要自己导出自己所在的发行版 |
| robocopy 退出码不小于 8 | 看那个目录的日志，解决之后重跑那一条（幂等，接着做） |
| 移动硬盘是 FAT32 | 停下：单文件不能超过 4 GB，WSL 导出会失败，系统映像也要求 NTFS。交回用户，**不得擅自格式化** |
| OneDrive 有占位文件（没下载到本机的） | 停下问用户：等同步完成，还是确认数据都在云端、不备份 |
| 空间不够 | 停下，交回用户 |

## 产出

- 移动硬盘上的 `thinkbook-backup-<日期>\`、`work/on-site/` 里你写的脚本

## 完成后

1. 把 `work/progress.md` 里 A-2 改成「完成」，备注写备份目录、各目录的退出码、用户手工那四样的状态。
2. 告诉用户：「A-2 完成。下一步你先做系统镜像和恢复介质（`stages/user/windows-image-and-recovery.md`），做完了对我说『镜像和恢复介质做完了，做 A-3』。」然后停下。
