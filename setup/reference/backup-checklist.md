# 备份清单

> 专题，A-1 列备份清单和 A-2 做备份的时候查。执行者 A 盘点时按这张表逐类核对，用户在 `stages/user/manual-backup.md` 里做标了「用户」的那几类。

| 类别 | 内容 | 谁做 | 怎么验证 |
| --- | --- | --- | --- |
| Windows 系统 | 系统镜像（移动硬盘根目录的 `WindowsImageBackup\`）和恢复 U 盘 | 用户做（管理员操作、实际启动验证）；执行者 A 核对记录 | 恢复介质启动后能看到镜像 |
| WSL 发行版 | 每个发行版一个 tar | 执行者 A；自己所在的那个由用户运行脚本 | 能列出，能抽出文件 |
| 个人文件 | 桌面、文档、图片、视频、下载、音乐里要留的 | 执行者 A（robocopy） | 复核 0 差异，抽样哈希 |
| 聊天记录 | 微信、QQ 等 | 用户先用软件自带的备份；执行者 A 再做文件级复制 | 用户在软件里确认备份存在 |
| 浏览器 | 书签、密码 | 用户（账号同步或导出） | 用户确认 |
| 密钥 | `.ssh`、`.gnupg` | 执行者 A 复制到 `config\`，不看内容 | 文件数一致 |
| Git | `.gitconfig`、凭据管理器里的账号（用户自己记） | 执行者 A；用户 | — |
| 开发环境 | Windows Terminal 设置、VS Code 设置和扩展列表、PowerShell 配置、`.wslconfig` | 执行者 A | 文件存在 |
| 项目仓库 | Windows 侧和 WSL 侧的本地仓库 | 随个人数据或 WSL 导出带走 | 有远端的可以只记地址 |
| 应用清单 | `Get-StartApps`、`winget export` | 执行者 A | — |
| 许可和账号 | Office、付费软件、Windows 产品密钥 | 用户记进 `config\` | 人工 |
| BitLocker 恢复密钥 | 从微软账户或「管理 BitLocker」导出 | 用户 | 保存在电脑以外 |
| 容易漏的 | 密码管理器的导出、字体、Office 的签名和模板、脚本和定时任务、游戏存档、手机照片 | 用户 | 人工 |

## 备份目录长什么样

备份放在移动硬盘的 `<盘符>:\thinkbook-backup-<日期>\`。执行者 A 现场编写的脚本按这个结构落文件：

```text
thinkbook-backup-YYYYMMDD\
├── README.md               这份备份是什么、何时生成、来自哪台机器、怎么校验
├── MANIFEST.sha256         配置和清单类文件的全量校验和；大数据只记数量和字节数
├── wsl\
│   ├── <发行版>-<日期>.tar  wsl --export 的产物
│   ├── wsl-list.txt        wsl -l -v 的输出
│   └── .wslconfig
├── windows\
│   └── Users\<名字>\…      robocopy 的产物，保持原有的相对结构
├── config\                 小而重要的配置，单独放，方便找回
│   ├── ssh\  gitconfig  gnupg\        含私钥，提醒用户妥善保管
│   ├── windows-terminal-settings.json
│   ├── vscode-settings.json  vscode-extensions.txt
│   ├── apps.txt  winget-export.json
│   └── bitlocker-recovery-key.txt      用户手工保存
├── inventory\
│   ├── inventory-report.md
│   └── sizes.csv
└── logs\
    ├── robocopy-<目录>.log
    └── verify.md
```

Windows 系统镜像**不在这棵树里**：自带工具把它写在移动硬盘**根目录**的 `WindowsImageBackup\` 下。README 里要写明。

## 三条规矩

- 个人数据只统计数量和大小，不打开文件内容（硬规则 6）。`.ssh`、`.gnupg` 整个目录复制，不显示内容。
- 不整盘复制 `AppData`。只复制盘点确认过的目录。
- 不得擅自格式化移动硬盘。是 FAT32 或空间不够就停下，交回用户（A-2 的停下条件）。
