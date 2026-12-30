# B-2　代理

> 执行者：B。前置阶段：B-1。预计用时：15 分钟。本阶段一段。
> Clash 域的红线，本阶段全都要守（原文，一句不删）：
> - **改 `profiles/` 下的脚本、规则或 Merge 文件后，必须点「重新激活订阅」**。Clash Verge 不监听这些文件的变化，直接改文件不会生效。
> - **规则只能「前置」**。「后置」排在订阅自带的 `MATCH` 之后，永远匹配不到。
> - **全局脚本的异常会被吞掉**。`main` 抛异常时原配置照常生效，看起来像成功了；改完必须用 `/rules` 或链路日志确认。
> - **别手改 `clash-verge.yaml` 和 `runtime/config.yaml`**。都是生成物，会被覆盖。
> - **别把控制接口的 `secret` 写进命令、文档或材料**，运行时从 `config.yaml` 读。
> - **`apt` / `dpkg` 还在跑时，别改源、别跑 `apt-get update`**。先用 `pgrep -x 'apt|apt-get|dpkg'` 确认。

## 进入条件

逐条核对，任何一条不满足就停下告诉用户，不要绕过：

- `work/progress.md` 里 B-1 是「完成」
- （只读命令）`pgrep -f 'verge-mihomo|clash-verge'` 有输出（Clash Verge 在跑）
- （只读命令）`ip link show Meta` 没有报错（TUN 网卡存在）
- （用户确认）订阅已导入，系统代理已关。订阅链接由用户自己在界面里粘，你不接触

## 本阶段做什么

目标：给所有订阅**前置**两条直连规则——`DOMAIN-SUFFIX,ubuntu.com,DIRECT` 和 `DOMAIN-SUFFIX,tuna.tsinghua.edu.cn,DIRECT`，让 apt 的流量在 TUN 模式下走直连。geo 文件引导段已经放好，这里不再有那一步。

**1.（你）记下现状**（只读）：`python3 scripts/clash-rules-check.py`。这时它多半报「最前面两条不是……」，正常，留作对照。

**2.（你）备份原文件，再写入全局扩展脚本**：

```bash
D=~/.local/share/io.github.clash-verge-rev.clash-verge-rev
[ -f "$D/profiles/Script.js" ] && cp -p "$D/profiles/Script.js" "$D/profiles/Script.js.before-handoff"
cp "$HOME/thinkbook-native-linux/payload/clash/Script.js" "$D/profiles/Script.js"
```

`payload/clash/Script.js` 就是参照机在用的那一份：把两条规则放到 `config.rules` 的最前面。只动这一个文件，不碰 `clash-verge.yaml`、`runtime/config.yaml`、订阅文件。

**3.（用户）** 在 Clash Verge 的「订阅」页点**「重新激活订阅」**。直接改文件不会生效，不点等于没做。

**4.（用户）** 在 Clash Verge 的「设置」里打开**开机启动**（开关叫「开机启动」或「开机自动启动」；参照机是开着的）。打开后应用会在 `~/.config/autostart/` 里写一个 `Clash Verge.desktop`。不开的话每次登录都要手动打开 Clash，B-6 第 1 项人工确认（登录后 Clash 自己起来）就过不了——2026-12-29 目标机上就是漏在这一步。

**5.（你）验证三条，再看一眼开机启动**，输出写进 `work/proxy-check.txt`：

```bash
python3 scripts/clash-rules-check.py          # /rules 的前两条是 DIRECT、最后一条还是 Match；不对比就以退出码 1 结束
python3 ~/Dev/env/ubuntu-dev-setup/clash-verge-config/apt-tun-direct-rule-tuna-mirror/materials/verify-chain.py   # 链路明细，只打印不判定，给人看
curl -s -o /dev/null -w '%{http_code}\n' -m 15 https://github.com          # 200
ls ~/.config/autostart/ | grep -i '^Clash Verge\.desktop$'                # 上一步的开关开了才有输出
```

前两个脚本都自己从 `config.yaml` 读 `secret`，不要把它抄进命令或报告。

**6.（你，可选）** 参照机的 `verge.yaml`、`dns_config.yaml`（在 `payload/clash/`）：**用户要求才做**。等用户退出应用之后，备份原文件再覆盖，然后让用户重新打开核对。未演练；出问题就恢复备份，只保证 TUN 和直连规则。

## 停下条件

| 情况 | 怎么办 |
| --- | --- |
| `clash-rules-check.py` 说前两条不是 DIRECT，或最后一条不是 Match | 确认用户点的是「订阅」页的「重新激活订阅」；看应用日志 `~/.local/share/io.github.clash-verge-rev.clash-verge-rev/logs/latest.log` 里有没有新的「验证成功」（脚本抛了异常会被吞掉）。还不行：用备份换回 `Script.js`，把情况告诉用户 |
| GitHub 不是 200 | 订阅节点的问题，交给用户在 Clash 里换节点，再验一次 |
| `apt` / `dpkg` 还在跑 | 等它结束。本阶段不改源，但要确认过 |

## 产出

- `work/proxy-check.txt`：四条验证命令的输出

## 完成后

1. 把 `work/progress.md` 里 B-2 改成「完成」，备注写 `/rules` 的条数、GitHub 的状态码、开机启动开了没。
2. 告诉用户：「B-2 完成。下一步对我说『做 B-3』；中途它如果列出和参照机不一样、没有覆盖的文件，会请你逐个确认。」然后停下。
