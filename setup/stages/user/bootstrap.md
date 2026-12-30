# 引导段：新系统上第一次装 opencode

> 你来做，装好 Ubuntu 第一次进桌面之后。新系统上没有 opencode，也没有代理，所以这一段由你跑一个脚本，把 opencode 和它的配置离线装好。约 15 分钟，其中大部分是等 apt。
> 做完对 opencode 说「做 B-1」。

## 操作步骤

**1.** 接着电源。插上移动硬盘，在「文件」里点一下让它挂载，找到挂载点（打开终端，按 `Ctrl+Alt+T`）：

```bash
lsblk -o NAME,SIZE,LABEL,FSTYPE,MOUNTPOINTS | grep -v loop      # 移动硬盘的挂载点，形如 /media/reborn/<卷标>
```

**2.** 运行引导脚本。会要一次密码（`sudo`）：

```bash
bash /media/reborn/<卷标>/thinkbook-bundle/handoff/thinkbook-native-linux/scripts/bootstrap.sh
```

新装的系统常在后台跑更新，脚本会先等它结束（最多 10 分钟），别急。

**3.** 放模型的 API Key（从密码管理器取）。配置里引用的是这个文件，没有它 opencode 没有模型可用。目录引导脚本已经建好。**用编辑器写，别用 `echo`**，免得 Key 进了 shell 历史：

```bash
touch ~/.config/opencode/secrets/zhipuai-api-key
chmod 600 ~/.config/opencode/secrets/zhipuai-api-key
vi ~/.config/opencode/secrets/zhipuai-api-key
```

`vi` 的最少按键：按 `i` 进入插入模式，粘贴 Key，按 `Esc`，输入 `:wq` 回车。不习惯 vi 就用「文本编辑器」打开这个文件粘贴、保存，效果一样。Key 末尾有没有换行都行。

**4.** 在交接包的目录里启动 opencode（这个目录里的执行规则会被加载）：

```bash
cd ~/thinkbook-native-linux && opencode
```

对它说：**「做 B-1」**。

## 引导脚本做了什么

| 步骤 | 做什么 | 说明 |
| --- | --- | --- |
| 0 | 预检：是 Ubuntu 26.04，全盘加密已启用，接着电源，能访问清华镜像 | 不满足就停，按提示处理 |
| 1 | 把交接包复制到 `~/thinkbook-native-linux/`，校验 `MANIFEST.sha256` | 移动硬盘多是 NTFS 或 exFAT，不适合当工作目录；家目录是 ext4 |
| 2 | 等 apt 的锁 | 最多 10 分钟 |
| 3 | 软件源换成清华镜像（原文件备份在同目录），刷新索引 | **要密码** |
| 4 | 装 `curl`、`ca-certificates`、`gnupg`、`git` | 要密码（和上一步共用一次） |
| 5 | Node 解压到 `~/.local/lib/nodejs/`，核对校验和，在 `~/.local/bin` 里建链接 | 和参照机同一个路径 |
| 6 | 解压 opencode 的离线包，建 `~/.local/bin/opencode`，核对版本 | 不行就自动改成从 npmmirror 在线装 |
| 7 | opencode 的配置和技能落地，放入 `~/Dev/env/ubuntu-dev-setup`；没有 `~/.npmrc` 时写入 npmmirror 的源（和参照机一致，已有的不动）；把 `~/.config/opencode` 建成 Git 仓库（给全局 `AGENTS.md` 留版本用的 `snapshot.sh` 要它，和参照机一样） | 不含任何凭据。配置里的 MiniMax 标成停用（和参照机一致，它的 Key 可以不放）。Git 仓库只收配置文件和模板，`secrets/`、主配置不进 |
| 8 | 安装 Clash Verge（**只装不启动**），放好它的 geo 数据文件 | 要密码。deb 在 `thinkbook-bundle/offline/` 里 |
| 9 | 打印「引导完成」和下一步 | 同时写 `~/thinkbook-native-linux/work/bootstrap.done` |

离线包（Node、opencode、geo 数据、输入法的 deb）随交接包走，在它的 `payload/offline/` 里；只有 Clash Verge 的 deb 单独放在 `thinkbook-bundle/offline/`。

**每一步都能重跑**，已经做过的会跳过。脚本在终端里显示的内容同时记在 `~/thinkbook-native-linux/work/bootstrap.log`。

## 看到什么算做完

最后一行附近有 **「引导完成」**。opencode 启动之后能对话，就对它说「做 B-1」。

## 先别做的事

- **先别打开 Clash Verge。** 它已经装好但没启动。B-1 要先做系统层安装，那一大段下载不该走代理；B-1 做完之后 opencode 会提示你打开它。
- 系统自带的「软件更新」如果自己弹出来，关掉就行：B-1 会做同样的事。

## 停下了怎么办

看终端最后几行。以「错误：」开头的就是原因，常见三种：

| 提示 | 怎么办 |
| --- | --- |
| 没检测到 LUKS 加密 | 安装时没选「Encrypt with a passphrase」。和已确认的决定不符，回参照机的会话商量 |
| 访问清华镜像得到 000 / 别的码 | 网络没通。连上 Wi-Fi（或手机 USB 共享网络）再重跑 |
| 离线包里没有 Clash Verge 的 deb | A-3 没把它放进移动硬盘的 `thinkbook-bundle/offline/`。在参照机上跑 `bash scripts/fetch-clash-deb.sh <某个目录>` 下载，拷到移动硬盘的 `thinkbook-bundle/offline/`，再重跑引导脚本。这时 opencode 其实已经装好了（第 8 步在它之后），只是脚本没走到最后 |

其余的：把 `work/bootstrap.log` 的最后 30 行带回参照机的会话。处理之后**重跑同一条命令**，它会从停下的地方接着做。
