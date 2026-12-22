# B-4　输入法

> 执行者：B。前置阶段：B-3。预计用时：30～45 分钟，加一次注销重登。**本阶段分两段**：第一段从 `preflight` 做到 `switchkey`，提示用户注销重登就停；重登之后用户重开 opencode 再说一次「做 B-4」，从第二段（`./install.sh check`）接着做。
> 全程照 `~/Dev/env/ubuntu-dev-setup/ime-voice/README.md`。只有 apt 的部分要密码：`install.sh` 自己用 `pkexec` 弹系统密码框，**由用户在框里输**；其余都是用户级操作。

## 进入条件

逐条核对，任何一条不满足就停下告诉用户，不要绕过：

- `work/progress.md` 里 B-3 是「完成」
- （只读命令）`test -x ~/Dev/env/ubuntu-dev-setup/ime-voice/install.sh && echo 可执行`
- （只读命令）`curl -s -o /dev/null -w '%{http_code}' -m 15 https://github.com` 打印 200（WowType 的 deb、GNOME 扩展都要从外面下）
- （只读命令）这是哪一段：`work/progress.md` 里没有 B-4 的行，或 B-4 是「进行中」→ **第一段**，从第 1 步做起；B-4 是「等用户」且备注写着「停在注销重登」→ **第二段**，从第 6 步接着做，第 1～5 步不要重做
- （用户确认，第一段才问）用户在电脑前：要输密码，还要决定是否接受 WeTypeX 的上游许可

## 本阶段做什么

**第一段**

**1.（你）把离线包里的两个 deb 放进缓存**，省一次下载（`install.sh` 会自己校验 sha256，不对就重下）：

```bash
mkdir -p ~/.cache/ime-voice && cp -n "$HOME"/thinkbook-native-linux/payload/offline/ime/*.deb ~/.cache/ime-voice/
```

**2.（你）在 `~/Dev/env/ubuntu-dev-setup/ime-voice` 里逐条运行**，每条等结果，通过了再跑下一条。会弹密码框的步骤（`preflight` 缺 fcitx5 组件时、`wowtype`、`wetypex`）先提醒用户：

```bash
cd ~/Dev/env/ubuntu-dev-setup/ime-voice
./install.sh preflight   # 预检，下载并校验安装包，不改系统（缺 fcitx5 组件时会装，弹密码框）
./install.sh base        # 阶段 1：GNOME 输入源去掉 IBus，fcitx5 开机自启
./install.sh start
./install.sh check
./install.sh wowtype     # 阶段 2a：WowType、离线语音模型、GNOME 扩展
./install.sh test
./install.sh switchkey   # 可选：Ctrl+Shift 在 英文 / WowType / 拼音 / WeTypeX 之间循环切换
```

`wetypex`（阶段 2b）单独一步，见第 3 条，放在 `wowtype` 之后、`test` 之前。

**3.（你 → 用户 → 你）WeTypeX。** 它不是腾讯的官方产品：首次设置要从微信输入法官方下载服务获取专有的原版运行时，需要接受微信输入法的上游许可；使用中会连接腾讯的服务（云候选、在线语音识别、问 AI）。**先把这几条原样告诉用户，问是否接受。** 接受：`IME_VOICE_ACCEPT_WETYPEX_LICENSE=1 ./install.sh wetypex`（弹密码框）。不接受：跳过它，在 `work/progress.md` 的备注里写「目标机没有 WeTypeX」，后面凡是要 WeTypeX 的检查都按已知项处理。

**4.（你）核对输入法列表的顺序**，必须是 `keyboard-us wowtype pinyin wetypex`（没装 WeTypeX 时是 `keyboard-us wowtype pinyin`）：

```bash
awk '/^\[Groups\/0\/Items\//{on=1; next} /^\[/{on=0} on && /^Name=/{sub(/^Name=/,""); printf "%s ", $0} END{print ""}' ~/.config/fcitx5/profile
```

顺序不对，`test` 会整批失败；在 fcitx5 配置工具里拖回这个顺序，再跑一次 `test`。

**5.（你）提示用户注销重登，停。** 重登之后 GNOME 输入源的改动和扩展才生效。**重登之前不要锁屏**（改过 GNOME 扩展之后，重登前锁屏可能出问题）。

**第二段（用户重登、重开 opencode 之后）**

**6.（你）只跑检查**，不从 `preflight` 重来：

```bash
cd ~/Dev/env/ubuntu-dev-setup/ime-voice
./install.sh check        # fcitx5 在运行并已接管 IBus；XIM 握手
./install.sh test         # 自动检查，并打印需要人工确认的清单
```

两条的输出写进 `work/ime-check.txt`。`check` 报 XIM 握手失败：`./install.sh restart` 之后再跑一次 `check`。`test` 末尾打印的人工清单念给用户。

**7.（你，可选）参照机的 fcitx5 配置放入**（`payload/fcitx5/` 的 `profile`、`config`、`wetypex.json`，这样快捷键和设置与参照机一致）：**用户要求才做，未演练**。顺序不能反：先 `fcitx5-remote -e` 停掉 fcitx5，备份并替换文件，再 `./install.sh start`。fcitx5 只在退出时才把配置写回磁盘，顺序反了改动会被旧值覆盖。

## 停下条件

| 情况 | 怎么办 |
| --- | --- |
| 到了第 5 步 | 停。等用户注销重登，不替用户等 |
| 用户不在电脑前，而下一步要弹密码框 | 停，等用户 |
| 用户不接受 WeTypeX 的许可 | 跳过 `wetypex`，记进备注；不替用户决定 |
| `test` 整批失败 | 先看输入法列表的顺序（第 4 步）；再按 `README.md` 的「已知情况与注意事项」排查 |
| 输入彻底出问题（键盘打不了字） | 由用户按 Ctrl+Alt+F3 切到 TTY 登录，在那里运行 `./rollback.sh base`，注销重登后回到安装前。把情况带回参照机的会话 |
| 重登之前 | 不要锁屏 |

## 产出

- `work/ime-check.txt`：第二段里 `check` 和 `test` 的输出

## 完成后

1. 把 `work/progress.md` 里 B-4 改成「完成」，备注写有没有装 WeTypeX、`test` 里需要人工确认的项的结果。
2. 告诉用户：「B-4 完成。下一步你先准备三样：把 GitHub PAT 放进 `~/.config/opencode/secrets/github_pat`（权限 600）；在自己的终端里运行 `getnote auth login` 授权得到大脑；在 GitHub 网页上新建一个私有仓库，并把要用的 Git 提交身份（姓名、邮箱）告诉我。准备好了对我说『做 B-5』。SSH 公钥到 B-5 里才会生成，届时再请你加进仓库。」然后停下。
