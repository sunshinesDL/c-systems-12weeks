#!/usr/bin/env python3
"""检查 Clash Verge（服务模式）里生效的规则：前两条必须是交接包前置的 DIRECT，最后一条必须还是 Match。

用法：
    python3 scripts/clash-rules-check.py            # 查完打印一行结论；全对退出码 0，否则 1
    python3 scripts/clash-rules-check.py --assert-none   # 给演练用：期望规则里没有这两条（证明这个检查抓得住「没生效」）

只读：只向控制接口发一个 GET /rules，不改任何配置。控制接口的 secret 运行时从数据目录的 config.yaml 读，
不打印、不写进任何输出。

为什么要单独一个脚本（2026-12-21 第 6 步写 B-2 文档时发现）：verify.sh 的 proxy:rules 原来靠 verify-chain.py 的退出码判，
而它只把规则命中的日志打印出来，永远以 0 退出——忘了点「重新激活订阅」、规则根本没生效时，关卡四照样通过。
Clash 域的红线说的正是这种「异常被吞掉，看起来像成功了」。
"""

import http.client
import json
import os
import re
import socket
import sys

HOME = os.path.expanduser("~/.local/share/io.github.clash-verge-rev.clash-verge-rev")
CONFIG = os.path.join(HOME, "config.yaml")
SOCK = "/run/clash-verge-service/users/%d/verge-mihomo.sock" % os.getuid()
WANT = [("DomainSuffix", "ubuntu.com"), ("DomainSuffix", "tuna.tsinghua.edu.cn")]


def load_secret():
    if not os.path.isfile(CONFIG):
        raise SystemExit("找不到 %s：Clash Verge 在这个用户下还没启动过" % CONFIG)
    with open(CONFIG, encoding="utf-8") as f:
        match = re.search(r"^secret:\s*(.*?)\s*$", f.read(), re.MULTILINE)
    if not match:
        raise SystemExit("在 %s 里找不到 secret" % CONFIG)
    return match.group(1).strip("'\"")


class UnixHTTP(http.client.HTTPConnection):
    def __init__(self, path, timeout=10):
        super().__init__("localhost", timeout=timeout)
        self.unix_path = path

    def connect(self):
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        s.settimeout(self.timeout)
        s.connect(self.unix_path)
        self.sock = s


def get_rules():
    if not os.path.exists(SOCK):
        raise SystemExit("控制接口的 socket 不存在：%s（服务模式没装，或 Clash Verge 没在跑）" % SOCK)
    conn = UnixHTTP(SOCK)
    conn.request("GET", "/rules", headers={"Authorization": "Bearer " + load_secret()})
    resp = conn.getresponse()
    body = resp.read()
    conn.close()
    if resp.status != 200:
        raise SystemExit("控制接口返回 HTTP %d" % resp.status)
    return json.loads(body.decode("utf-8"))["rules"]


def rule_text(r):
    return "%s,%s,%s" % (r.get("type", "?"), r.get("payload", ""), r.get("proxy", ""))


def main():
    expect_none = "--assert-none" in sys.argv[1:]
    rules = get_rules()
    if not rules:
        print("规则表是空的")
        return 1
    head = [(r.get("type"), r.get("payload")) for r in rules[:len(WANT)]]
    head_ok = head == WANT and all(r.get("proxy") == "DIRECT" for r in rules[:len(WANT)])
    last_ok = rules[-1].get("type") == "Match"
    summary = "规则共 %d 条；最前面两条：%s；最后一条：%s" % (
        len(rules), "  ".join(rule_text(r) for r in rules[:len(WANT)]), rule_text(rules[-1]))
    if expect_none:
        # 演练用：这两条不在最前面才算对（证明规则没生效时这个检查不会放行）
        if head_ok:
            print("（--assert-none）规则却已经生效：%s" % summary)
            return 1
        print("（--assert-none）规则没有生效，符合这个模式下的预期：%s" % summary)
        return 0
    if head_ok and last_ok:
        print("%s —— 前两条是前置的 DIRECT，最后一条还是 Match" % summary)
        return 0
    problems = []
    if not head_ok:
        problems.append("最前面两条不是 %s（DIRECT）" % "、".join("%s,%s" % w for w in WANT))
    if not last_ok:
        problems.append("最后一条不是 Match")
    print("%s —— %s。多半是改完 profiles/ 下的文件没有点「重新激活订阅」，或者脚本抛了异常被吞掉（看应用日志 logs/latest.log）"
          % (summary, "；".join(problems)))
    return 1


if __name__ == "__main__":
    sys.exit(main())
