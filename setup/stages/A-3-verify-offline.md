# A-3　验证与离线包

> 执行者：A。前置阶段：A-2。预计用时：1～2 小时，看数据量。本阶段一段。做完它是擦盘前的最后一道关卡：**擦盘许可**。
> 验证脚本由你按下面的规格现场编写，放进 `work/on-site/`（硬规则 4 的例外）。

## 进入条件

逐条核对，任何一条不满足就停下告诉用户，不要绕过：

- （只读命令）`grep -E '^\| A-2 \|' work/progress.md` 里有「完成」
- （只读命令）移动硬盘插着：`lsblk -f` 里能看到它，`/mnt/<盘符>/thinkbook-backup-<日期>/` 存在
- （用户确认）系统镜像和恢复介质都做完了，并且恢复介质实际启动过、能看到那份镜像（`stages/user/windows-image-and-recovery.md`）

## 本阶段做什么

**先做离线包（1～4 步），再做验证（5～8 步）。**

**1.（你）把交接包复制到移动硬盘**，不带 `work/`（那是这台机器的工作目录，会被擦掉）：

```bash
mkdir -p "/mnt/<盘符>/thinkbook-bundle/handoff" "/mnt/<盘符>/thinkbook-bundle/work"
tar -C ~ --exclude=thinkbook-native-linux/work -cf - thinkbook-native-linux | tar -xf - -C "/mnt/<盘符>/thinkbook-bundle/handoff"
cd "/mnt/<盘符>/thinkbook-bundle/handoff/thinkbook-native-linux" && sha256sum -c MANIFEST.sha256 --quiet; echo "校验退出码 $?"
```

退出码必须是 0。移动硬盘（NTFS 或 exFAT）不保留可执行位，没关系：包里的脚本都是用 `bash` 调的，带执行位的文件引导脚本会按 `payload/exec-bits.txt` 补回。

**2.（你）下载 Clash Verge 的 deb**（在 GitHub 上，要带上代理变量）。版本以 `payload/versions.env` 的 `CLASH_VERGE_VERSION` 为准：

```bash
( set -a; . work/proxy.env; set +a; bash scripts/fetch-clash-deb.sh "/mnt/<盘符>/thinkbook-bundle/offline" )
```

脚本从官方 Release 里找 amd64 的 deb，下载后把 sha256 记进上一级的 `SHA256SUMS`；目标目录里已有同名、同校验和的文件就不重下。预期文件名 `Clash.Verge_2.5.10_amd64.deb`，约 99 MB。

**3.（你）核对 deb 和参照机下载的是同一份**：`grep CLASH_VERGE_DEB_SHA256 payload/versions.env` 里的值，应当和 `SHA256SUMS` 里 `offline/…deb` 那一行的值相同（参照机打包当天下载过同一个 Release 的资产）。不同：把两个值给用户看，一起确认 Release 的资产有没有被替换过，不要自作主张。

**4.（你）补全并校验 `SHA256SUMS`**：`thinkbook-bundle/` 顶层的东西各登记一行（路径相对 `thinkbook-bundle/`）——`offline/` 里的 deb（脚本已写）、可选的 `iso/` 里的 ISO、交接包的 zip 和它的 `.sha256`（在 `thinkbook-bundle/` 里留一份备用的话）。然后：

```bash
cd "/mnt/<盘符>/thinkbook-bundle" && sha256sum -c SHA256SUMS       # 每一行都要是 OK
```

ISO 是可选的：取 26.04 最新的点版本，桌面版，amd64，来源用官方 `https://releases.ubuntu.com/26.04/` 或清华镜像 `https://mirrors.tuna.tsinghua.edu.cn/ubuntu-releases/26.04/`。校验分两步：下载同目录的 `SHA256SUMS` 做 `sha256sum -c`；再把 `SHA256SUMS` 本身和另一处来源比对一致。

**5.（你）备份验证**，脚本放 `work/on-site/`，结果写备份目录里的 `logs\verify.md`。四件事，任一项不过脚本以非 0 退出：

1. **复核。** 对每个复制过的目录再跑一次 robocopy 的 `/L` 模式比较，要求 Copied、FAILED、Mismatch、Extras 都是 0。
2. **抽样哈希。** 每个顶层目录随机抽 20 个文件（不足 20 个全抽），`config\` 里全抽，两端分别算 SHA-256 比对。
3. **WSL 导出校验。** 同 A-2 第 3 步的三项。
4. **容量对账。** 源端的字节数等于目标端的字节数。

**6.（你）核对用户亲手做的两项**，记录都在 `logs\verify.md`：Windows 系统镜像的三项核对（`WindowsImageBackup\<计算机名>\` 存在、`.vhd` 的大小和各分区已用空间对得上；`wbadmin get versions` 能列出这次备份（命令可用时）；创建时间、大小、路径、用的工具、怎么恢复都记了）；恢复介质实际启动过、恢复环境里能看到那份镜像，看到的菜单和结果也记了。缺记录就请用户补做或补记。

**7.（你）把 `work/` 里要留给以后的报告拷到移动硬盘**的 `thinkbook-bundle/work-from-wsl/`。WSL 里的东西擦盘后就没了，而 `inventory-report.md`、`wipe-permit.md` 以后要带回参照机。**不要拷 `work/proxy.env`**（里面有代理的口令）。

**8.（你）六项全过之后，把下面这份擦盘许可清单逐条念给用户，每一条都要用户回答「是」。** 有一条不是「是」就停，回到对应的阶段。回答和时间写进 `work/wipe-permit.md`：

1. 我看过盘点报告和备份清单。
2. WSL 发行版已导出并通过校验。
3. Windows 数据复制完成，复核 0 差异，抽样哈希一致。
4. Windows 系统镜像已做好，恢复 U 盘实际启动过、能看到那份镜像。
5. BitLocker 恢复密钥已保存到这台电脑以外。恢复 Windows 系统镜像时要用到它。
6. 聊天记录已按软件自带的方式备份，或确认不需要。
7. 浏览器的书签和密码已同步或导出。
8. 安装 U 盘是已有的那个，做过「检查光盘缺陷」。
9. 离线包已放在移动硬盘上并通过校验。
10. 我知道擦盘之后 Windows 和里面的 WSL2 就不在硬盘上了，回去的路只有移动硬盘上的备份和系统镜像。

第 8、9 两条在本阶段的离线包完成之后才成立。第 8 条用户之前没做过的话，如实记「尚未做：Live 验收的第一件事就是它，不通过就不擦盘」。

## 停下条件

| 情况 | 怎么办 |
| --- | --- |
| 备份验证六项里任一项不过 | 复核或哈希不过：回到 A-2 重做那一个目录，再验。系统镜像或恢复介质的记录不全：请用户补做 |
| 清单十条里有一条用户没答「是」 | 停下，回到对应的阶段，不要劝 |
| deb 的校验和和参照机的对不上 | 停下，把两个值给用户看 |
| `MANIFEST.sha256` 或 `SHA256SUMS` 校验不过 | 停下：重新复制或重新下载，再校验 |

## 产出

- `thinkbook-bundle/`（`handoff/`、`offline/`、`SHA256SUMS`，可选的 `iso/`，`work/` 和 `work-from-wsl/`）、备份盘上的 `logs\verify.md`、`work/wipe-permit.md`

## 完成后

1. 把 `work/progress.md` 里 A-3 改成「完成」，备注写擦盘许可十条的回答和 `SHA256SUMS` 的校验结果。
2. 告诉用户：「A-3 完成，擦盘许可已经记录。接下来都是你亲手做：先做 Live 环境硬件验收（`stages/user/live-check.md`），阻断项全部通过之后按 `stages/user/installer.md` 安装；装好之后按 `stages/user/bootstrap.md` 引导，再对新的 opencode 说『做 B-1』。我这边的工作到此为止。」然后停下。
