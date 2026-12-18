# Day 01 启动日：Linux 摸底与第一个 C 程序

> 目标：跑通 Ghostty + VS Code 工作流，完成 Linux 核心命令摸底与练习，手写 `hello.c` 并走完四阶段编译，留下第一份可提交的练习记录。

## 时间安排

从开始时刻 T 起算，共约 2 小时 40 分钟。

| 时间 | 内容 |
| --- | --- |
| T+0:00–0:15 | 启动、摸底、记录起点 |
| T+0:15–1:05 | Linux 核心命令练习 |
| T+1:05–1:15 | 休息 |
| T+1:15–2:00 | `hello.c` 四阶段编译 |
| T+2:00–2:10 | 休息 |
| T+2:10–2:30 | Git 提交、演化卡、收尾 |
| T+2:30–2:40 | 缓冲：补未完成项或做一点扩展观察 |

## 1. 启动与摸底（15 分钟）

```bash
cd ~/Dev/c-systems-12weeks
mkdir -p week01/day01 build/day01
code .
```

在 VS Code 中打开 `week01/day01/notes.md`，先写三行：当前时间、今天的目标、现在对 Linux 和 C 的感受。

然后不看资料，尝试完成下面 5 个小任务，不会就记下来，不要立刻查：

1. 显示当前目录、列出隐藏文件，创建目录 `/tmp/opencode/day01-test`。
2. 在该目录创建 `a.txt`，写入三行文本，复制为 `b.txt`，再重命名、删除。
3. 用 `grep`、`wc`、`sort`、`uniq` 和管道处理一个文本文件。
4. 用 `ls -l` 查看权限，并把一个文件改成 `644`。
5. 启动 `sleep 300 &`，用 `ps` 找到它，再 `kill` 掉。

把不会的项目记在 `notes.md` 的“摸底”小节。这个摸底不评分，只用于确定今天需要补哪些命令。

## 2. Linux 核心命令练习（50 分钟）

针对摸底中不会的内容，优先用 `man 命令`、`命令 --help` 自己查。练习范围：

- 文件与目录：`pwd`、`ls -la`、`cd`、`mkdir -p`、`cp`、`mv`、`rm`、`find`
- 查看与筛选：`cat`、`less`、`head`、`tail`、`grep -n`、`wc`、`sort`、`uniq`、`cut`
- 权限：`ls -l`、`chmod 644`、`chmod 755`、`chmod u+x`
- 环境变量：`echo $PATH`、`which`、`export`、`env | grep`
- 进程：`sleep 300 &`、`jobs`、`ps`、`kill`、`wait`

阶段小练习：自己造一个 `app.log`，混合 `INFO`、`WARN`、`ERROR` 三种行，然后不看笔记完成：

```bash
grep ERROR app.log
grep -c ERROR app.log
grep ERROR app.log | sort | uniq
tail -n 5 app.log
```

把实际使用的命令和输出记到 `notes.md`。

## 3. `hello.c` 四阶段编译（45 分钟）

`hello.c` 已放在本目录。先直接编译运行：

```bash
cd ~/Dev/c-systems-12weeks
gcc -Wall -Wextra -Werror -g -O0 week01/day01/hello.c -o build/day01/hello
./build/day01/hello
echo $?
```

然后手工走四阶段：

```bash
gcc -E week01/day01/hello.c -o build/day01/hello.i
gcc -S build/day01/hello.i -o build/day01/hello.s
gcc -c build/day01/hello.s -o build/day01/hello.o
gcc build/day01/hello.o -o build/day01/hello
```

观察产物：

```bash
file build/day01/hello.i build/day01/hello.s build/day01/hello.o build/day01/hello
size build/day01/hello
nm build/day01/hello | head
readelf -h build/day01/hello | head
```

在 `notes.md` 里用自己的话写四句话，分别解释 `.i`、`.s`、`.o` 和最终可执行文件是什么。不要求看懂汇编。

## 4. Git 提交与收尾（20 分钟）

```bash
cd ~/Dev/c-systems-12weeks
git status
git add week01/day01
git commit -m "day01: Linux drills and first C compile"
git log --oneline -n 3
```

确认 `build/` 没有被提交（`.gitignore` 已忽略 `build/`）。

在 `notes.md` 末尾写演化卡，回答四个问题：

1. 今天之前我已经会什么？
2. 今天遇到什么新需求或卡点？
3. 今天引入了什么新命令、新文件类型或新抽象？
4. 我用什么实验证明自己会了？

最后列出 3 个仍然不懂的问题，留到明天或后续解决。

## 今日验收清单

| 验收项 | 通过标准 |
| --- | --- |
| Ghostty + VS Code 工作流 | 能在 Ghostty 执行命令，在 VS Code 编辑文件，不依赖图形文件管理器 |
| Linux 摸底与练习 | 摸底中不会的命令，至少补到能独立完成文件操作、权限修改、管道筛选、进程终止 |
| `hello.c` | 通过 `-Wall -Wextra -Werror` 编译并运行，退出码为 `0` |
| 四阶段产物 | 能展示 `.i`、`.s`、`.o` 和可执行文件，并用一句话解释每一步 |
| Git | 至少一次清晰提交，`git status` 干净，`build/` 未被跟踪 |
| 笔记 | `notes.md` 包含摸底记录、命令练习、四阶段解释、演化卡和 3 个问题 |

## 今天明确不做

- 不学 gdb、指针、结构体
- 不读 CSAPP
- 不做 HFC 第 1 章的 `cards.c`、`bermuda.c`
- 不深入 Git 分支、回滚和远程操作
- 不追求把 Linux 命令全部学完
