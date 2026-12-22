#!/usr/bin/env python3
"""用真实按键验证 bash 里的交互功能。每一项都在新的交互式 bash 里做，互相不影响。

验证的是行为，不是配置：按键按下去、界面弹出来、选中之后命令真的执行成功。
  ctrl-r    历史里有一条命令，按 Ctrl-R 输入关键字能把它调回来并再次执行
  ctrl-t    按 Ctrl-T 选一个文件，回车后 cat 出它的内容
  alt-c     按 Alt-C 选一个目录，回车后当前目录变成它
  trigger   输入 cat ** 再按 Tab，选文件，执行后 cat 出它的内容
  z         进过某个目录再离开，z 关键字能跳回去
  zi        按 zi 弹出选择界面，选一个目录后跳过去

用法：python3 bash-pty-checks.py
退出码：0 全部通过；1 有失败。只依赖标准库。草稿目录用完即删。
"""

import os
import shutil
import sys
import tempfile
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from ptylib import Pty, descendant_named, has_utf8_locale, visible  # noqa: E402

FZF_UI = ["╭", "╶", "─"]  # fzf 带边框的界面；不同版本边框字符略有差异
results = []


def record(status, name, detail):
    results.append((status, name, detail))
    print("%-4s %-10s %s" % (status, name, detail))
    sys.stdout.flush()


ZO_DIR = None  # zoxide 的数据库放到这里（main 里建、用完删），测试进过的目录不写进用户自己的数据库


def terminal_env():
    """子进程的环境：像真实终端那样设好 TERM 和 UTF-8 区域设置。"""
    env = dict(os.environ)
    env["TERM"] = "xterm-256color"
    env.pop("PS1", None)
    if not has_utf8_locale(env):
        env["LC_ALL"] = "C.UTF-8"
    # verify.sh 是只读的，测试命令不能落到用户的东西里（2026-12-21 演练后核对参照机才发现）：
    # shell 历史指到 /dev/null，历史还在这次会话的内存里，Ctrl-R 照样搜得到；
    # zoxide 用临时目录里的一份空数据库，只记这次测试进过的目录，也不受用户数据库里同名目录的干扰
    env["HISTFILE"] = os.devnull
    if ZO_DIR:
        env["_ZO_DATA_DIR"] = ZO_DIR
    return env


def new_bash(cwd):
    """开一个交互式 bash（读 ~/.bashrc），等到第一条提示符出现。"""
    pty = Pty(["bash", "--noprofile", "-i"], cwd=cwd, env=terminal_env())
    # 先执行一条带算术展开的命令，看到计算结果才说明 shell 就绪，而且输出和输入不会混淆
    pty.send("echo ALIGN_READY_$((29+29))\r")
    hit, out = pty.wait_for(["ALIGN_READY_58\r\n"], 20)
    if hit is None:
        pty.close()
        raise RuntimeError("交互式 bash 20 秒内没有就绪；输出：" + visible(out)[-300:])
    pty.drain(0.2)
    return pty


def wait_fzf(pty, timeout):
    """等 fzf 界面出现。两个判据任选其一：屏幕上出现边框字符，或者 bash 的后代里出现了 fzf 进程。
    等待期间持续读输出，这样 fzf 查询光标位置时才能及时得到应答。返回说明文字，超时返回 None。"""
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        for pattern in FZF_UI:
            if pattern in pty.buf:
                return "屏幕上出现了 fzf 边框"
        if descendant_named(pty.pid, "fzf"):
            return "bash 的后代里出现了 fzf 进程"
        pty.pump(0.1)
    return None


def pick(pty, query):
    """在已弹出的 fzf 界面里输入关键字并回车。"""
    pty.type_text(query)
    pty.drain(0.6)
    pty.send("\r")


def test_ctrl_r(root):
    pty = new_bash(root)
    try:
        pty.send("echo ALIGN_HISTORY_$((6*7))\r")
        hit, out = pty.wait_for(["ALIGN_HISTORY_42\r\n"], 10)
        if hit is None:
            return "FAIL", "第一条命令没有执行成功：" + visible(out)[-200:]
        pty.drain(0.3)
        pty.mark()
        pty.send("\x12")  # Ctrl-R
        how = wait_fzf(pty, 15)
        if how is None:
            return "FAIL", "按 Ctrl-R 后 15 秒内没有出现 fzf 界面：" + visible(pty.buf)[-200:]
        pick(pty, "ALIGN_HISTORY")
        pty.drain(0.8)
        pty.send("\r")  # 执行调回来的命令
        hit, out = pty.wait_for(["ALIGN_HISTORY_42\r\n"], 10)
        if hit is None:
            return "FAIL", "调回历史命令后没有再次执行：" + visible(out)[-200:]
        return "PASS", "Ctrl-R 弹出历史搜索（" + how + "），调回 echo 命令并再次执行"
    finally:
        pty.close()


def test_ctrl_t(root):
    pty = new_bash(root)
    try:
        pty.send("cat ")
        pty.drain(0.3)
        pty.mark()
        pty.send("\x14")  # Ctrl-T
        how = wait_fzf(pty, 15)
        if how is None:
            return "FAIL", "按 Ctrl-T 后 15 秒内没有出现 fzf 界面：" + visible(pty.buf)[-200:]
        pick(pty, "alpha")
        pty.drain(1.0)
        pty.send("\r")
        hit, out = pty.wait_for(["ALPHA_CONTENT_77"], 10)
        if hit is None:
            return "FAIL", "选中 alpha 文件后 cat 没有输出它的内容：" + visible(out)[-200:]
        return "PASS", "Ctrl-T 弹出文件选择（" + how + "），选中后 cat 出了文件内容"
    finally:
        pty.close()


def test_alt_c(root):
    pty = new_bash(root)
    try:
        pty.mark()
        pty.send("\x1bc")  # Alt-C
        how = wait_fzf(pty, 15)
        if how is None:
            return "FAIL", "按 Alt-C 后 15 秒内没有出现 fzf 界面：" + visible(pty.buf)[-200:]
        pick(pty, "gamma")
        pty.drain(1.5)
        pty.mark()
        pty.send("pwd\r")
        want = os.path.join(root, "dir_gamma_align") + "\r\n"
        hit, out = pty.wait_for([want], 10)
        if hit is None:
            return "FAIL", "Alt-C 选中目录后当前目录没有变过去：" + visible(out)[-200:]
        return "PASS", "Alt-C 弹出目录选择（" + how + "），选中后当前目录随之切换"
    finally:
        pty.close()


def test_trigger(root):
    pty = new_bash(root)
    try:
        pty.send("cat **\t")
        how = wait_fzf(pty, 15)
        if how is None:
            return "FAIL", "输入 cat ** 加 Tab 后 15 秒内没有出现 fzf 界面：" + visible(pty.buf)[-200:]
        pick(pty, "beta")
        pty.drain(1.0)
        pty.send("\r")
        hit, out = pty.wait_for(["BETA_CONTENT_88"], 10)
        if hit is None:
            return "FAIL", "触发式补全选中文件后 cat 没有输出它的内容：" + visible(out)[-200:]
        return "PASS", "** 加 Tab 的触发式补全弹出界面（" + how + "），选中后 cat 出了文件内容"
    finally:
        pty.close()


def cd_with(pty, command, dirname, root):
    """执行一条跳目录的命令，再用 pwd 核实当前目录。返回 (是否成功, 说明)。"""
    pty.mark()
    pty.send(command + "\r")
    pty.drain(1.2)
    pty.mark()
    pty.send("pwd\r")
    want = os.path.join(root, dirname) + "\r\n"
    hit, out = pty.wait_for([want], 10)
    if hit is None:
        return False, visible(out)[-200:]
    return True, ""


def test_z(root):
    pty = new_bash(root)
    try:
        ok, detail = cd_with(pty, "cd dir_gamma_align", "dir_gamma_align", root)
        if not ok:
            return "FAIL", "准备步骤失败：cd 进目录后 pwd 不对：" + detail
        pty.send("cd ..\r")
        pty.drain(1.0)
        ok, detail = cd_with(pty, "z gamma", "dir_gamma_align", root)
        if not ok:
            return "FAIL", "z gamma 之后 pwd 不在目标目录：" + detail
        return "PASS", "z 加关键字跳到了进过的目录"
    finally:
        pty.close()


def test_zi(root):
    pty = new_bash(root)
    try:
        # zoxide 在每次出现提示符时记录「当时所在的目录」。所以进目录、退出来必须分成两条命令；
        # 写成 cd X && cd .. 的话，出现提示符时已经在上级目录了，X 不会入库。
        for name in ("dir_gamma_align", "dir_delta_align"):
            pty.send("cd %s\r" % name)
            pty.drain(0.8)
            pty.send("cd ..\r")
            pty.drain(0.8)
        pty.mark()
        pty.send("zi\r")
        how = wait_fzf(pty, 15)
        if how is None:
            return "FAIL", "按 zi 后 15 秒内没有出现 fzf 界面：" + visible(pty.buf)[-200:]
        pick(pty, "delta")
        pty.drain(1.5)
        ok, detail = cd_with(pty, "true", "dir_delta_align", root)
        if not ok:
            return "FAIL", "zi 选中目录后 pwd 不在目标目录：" + detail
        return "PASS", "zi 弹出选择界面（" + how + "），选中后跳了过去"
    finally:
        pty.close()


def main():
    global ZO_DIR
    root = tempfile.mkdtemp(prefix="bash-pty-checks-")
    ZO_DIR = tempfile.mkdtemp(prefix="bash-pty-checks-zoxide-")
    try:
        for name, content in (("alpha_align.txt", "ALPHA_CONTENT_77\n"), ("beta_align.txt", "BETA_CONTENT_88\n")):
            with open(os.path.join(root, name), "w") as f:
                f.write(content)
        for name in ("dir_gamma_align", "dir_delta_align"):
            os.mkdir(os.path.join(root, name))

        tests = [
            ("ctrl-r", test_ctrl_r),
            ("ctrl-t", test_ctrl_t),
            ("alt-c", test_alt_c),
            ("trigger", test_trigger),
            ("z", test_z),
            ("zi", test_zi),
        ]
        for name, fn in tests:
            try:
                status, detail = fn(root)
            except Exception as exc:  # 单项出错不影响其余项
                status, detail = "FAIL", "抛错：%s" % exc
            record(status, name, detail)
    finally:
        shutil.rmtree(root, ignore_errors=True)
        shutil.rmtree(ZO_DIR, ignore_errors=True)

    failed = sum(1 for status, _, _ in results if status == "FAIL")
    print("SUMMARY passed=%d failed=%d" % (len(results) - failed, failed))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
