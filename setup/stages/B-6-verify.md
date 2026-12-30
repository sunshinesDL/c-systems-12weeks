# B-6　验收与收尾

> 执行者：B。前置阶段：B-5。预计用时：40 分钟，加一次重启。**本阶段分两段**：第一段跑三个验证脚本、处理 FAIL、念八项人工确认，到「重启」就停；重启之后用户重开 opencode 再说一次「做 B-6」，第二段做完余下的确认项和收尾。
> 验收脚本只读：不改任何配置，不提交，不推送。有 FAIL 的按 `reference/troubleshooting.md` **一次只改一处**，改完重跑。全部通过（SKIP 不算）才算完成；解决不了就停下，把 `work/` 下的报告交给用户。

## 进入条件

逐条核对，任何一条不满足就停下告诉用户，不要绕过：

- `work/progress.md` 里 B-5 是「完成」
- （只读命令）这是哪一段：B-6 没有行，或是「进行中」→ **第一段**，从第 1 步做起；B-6 是「等用户」且备注写着「停在重启」→ **第二段**，从第 7 步接着做
- （用户确认，第二段才问）电脑重启过了：输过磁盘口令、登录进了桌面

## 本阶段做什么

**第一段**

**1.（你）先快速看一眼**：`bash scripts/verify.sh --quick > work/verify-quick.log 2>&1; tail -n 3 work/verify-quick.log`。

**2.（你）全量验收**（3～5 分钟）。输出别整段留在对话里，读报告：

```bash
bash scripts/verify.sh > work/verify-run.log 2>&1; tail -n 3 work/verify-run.log
grep -n '| FAIL |\|| SKIP |' work/report.md          # 只看没过的和跳过的
```

**3.（你）工具链基线**：`bash scripts/verify-toolchain.sh > work/toolchain-run.log 2>&1; grep -E '^\[FAIL\]' work/toolchain-run.log`（没有输出就是全过）。冒烟测试不过时，源文件留在它指出的 `/tmp/verify-toolchain.*` 里。

**4.（你）处理 FAIL**：按 `reference/troubleshooting.md`，一次只改一处，改完重跑第 2 步。**已知可接受的一项**：`terminal:ghostty` 报缺 `font-size = 10`——参照机的配置里就没有这一行，用户已定不处理；它只报这一条时记进 `work/hardware-quirks.md`，不算阻塞。别的 FAIL 都要处理掉，或者停下。

**5.（你）把 `work/report.md` 末尾的八项人工确认逐条念给用户**，记下每一项的回答：

1. 重启一次：输磁盘口令，登录，输入法和 Clash Verge 自己起来；opencode 在终端里启动后能正常对话（它不开机自启，参照机也一样）。（留到重启之后，现在只提醒）
2. 中文输入：Ghostty、Firefox、Neovim 里打中文，候选框位置正确。
3. Ghostty：opencode 里 Shift+Enter 换行；Ctrl+Shift+V 粘贴；含中文的行没有整行变黑。
4. Neovim：打开一个 `.c` 文件，有补全、诊断，保存时格式化。
5. VS Code：能打开学习仓库，一个 `.c` 文件有补全和诊断。
6. 扬声器、麦克风、亮度调节、合盖休眠再唤醒；唤醒之后 Wi-Fi 自动重连。
7. 外接显示器（有条件）。
8. opencode：发一句话有回复；锁屏再解锁之后还正常。（重启之后再确认一次）

**6.（你）到「重启」就停。**

**第二段（重启、重开 opencode 之后）**

**7.（你）确认第 1 项和第 8 项**（问用户），把八项的结果写进 `work/progress.md` 的备注；不过的写进 `work/hardware-quirks.md`，带回参照机的会话分析，不阻塞学习。

**8.（你）收尾**：

- 要带回参照机复核的五份文件：`inventory-report.md`、`backup-verify.md`（这两份擦盘前在移动硬盘的 `thinkbook-bundle/work-from-wsl/`；后者在备份盘上叫 `logs\verify.md`）、`inventory-linux-report.md`、`report.md`、`live-hw-report.txt`（在移动硬盘的 `thinkbook-bundle/work/`）。复制完让用户安全弹出，带回参照机的会话复核。
- 实际版本、硬件小毛病、没完成的事，写进 `work/hardware-quirks.md` 和学习仓库的 `setup/env-baseline.md`（没有就建：`payload/versions.env` 里钉的版本、`work/system-versions.txt` 里的实际版本、`hardware-quirks.md` 的要点）。**提交和推送由用户做**，或者用户点名让你做。
- 提醒用户：移动硬盘上的备份和 Windows 系统镜像、恢复 U 盘，至少保留到在新系统上连续用满一个月；安装 U 盘留到稳定使用一两周之后。

## 停下条件

| 情况 | 怎么办 |
| --- | --- |
| 有 FAIL 解决不了 | 停下，把 `work/report.md` 和对应的明细日志交给用户 |
| 到了「重启」 | 停。等用户重启、重开 opencode |
| 第 2 步里 `package:manifest` 不过 | 交接包坏了：先核对 zip 自己的 `.sha256`，回到参照机重新拷贝 |
| 你想改的东西不在排障表里 | 停下问用户，不要临场发挥（硬规则 5、8） |

## 产出

- `work/report.md`（`verify.sh` 写的，末尾带人工检查清单）、`work/hardware-quirks.md`、学习仓库的 `setup/env-baseline.md`、`work/` 下带回复核的几份报告

## 完成后

1. 把 `work/progress.md` 里 B-6 改成「完成」，备注写验收的通过数、八项人工确认的结果、已知可接受的失败项。整个交接到此完成。
2. 告诉用户：「B-6 完成，交接结束。备份盘至少留一个月；学习仓库以后开始学习先 `git pull`，结束前 `git commit`、`git push`。」然后停下。
