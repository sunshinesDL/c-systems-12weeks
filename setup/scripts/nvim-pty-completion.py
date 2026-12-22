#!/usr/bin/env python3
"""在真实终端里验证 C 代码的补全菜单。

nvim-checks.lua 验证的是语言服务器这一层：发请求、看应答。这里验证的是打字这一层：
在插入模式里真的输入 hel，看补全菜单（blink.cmp）是否弹出，按回车后这一行变成 helper()。

做法：Neovim 在伪终端里启动，带着一段探针脚本。探针每 200 毫秒看一次菜单是否可见，
结果写进一个状态文件；本脚本按时间往终端里写按键，最后读状态文件判定。

用法：python3 nvim-pty-completion.py
退出码：0 通过；1 失败。草稿目录用完即删。
"""

import os
import shutil
import sys
import tempfile
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from ptylib import Pty, has_utf8_locale, visible  # noqa: E402


def terminal_env():
    """子进程的环境：像真实终端那样设好 TERM 和 UTF-8 区域设置。"""
    env = dict(os.environ)
    env["TERM"] = "xterm-256color"
    if not has_utf8_locale(env):
        env["LC_ALL"] = "C.UTF-8"
    return env

SAMPLE = [
    "static int helper(int a) { return a + 1; }",
    "",
    "int main(void) {",
    "  ",
    "}",
]

# 探针：由 Neovim 自己执行。不能用同步等待，要让它的事件循环一直转。
DRIVER = r"""
local status = os.getenv("ALIGN_COMPLETION_STATUS")
local started = vim.uv.hrtime()
local menu_seen = false
local started_written = false

local function elapsed()
  return (vim.uv.hrtime() - started) / 1e9
end

local function poll()
  if not started_written then
    started_written = true
    vim.fn.writefile({ "started=1" }, status)
  end
  local ok, blink = pcall(require, "blink.cmp")
  local visible = ok and type(blink.is_menu_visible) == "function" and blink.is_menu_visible() or false
  if visible and not menu_seen then
    menu_seen = true
    vim.fn.writefile({ "started=1", "menu=1" }, status)
  end
  if menu_seen and not visible then
    -- 菜单被确认或关掉了。等片段展开完，记下这一行的内容再退出。
    vim.defer_fn(function()
      local line = vim.api.nvim_get_current_line()
      local mode = vim.api.nvim_get_mode().mode
      vim.fn.writefile({ "started=1", "menu=1", "line=" .. line, "mode=" .. mode }, status)
      vim.cmd("qa!")
    end, 700)
    return
  end
  if elapsed() > 45 then
    vim.fn.writefile({ "started=1", "menu=" .. (menu_seen and 1 or 0), "line=" .. vim.api.nvim_get_current_line() }, status)
    vim.cmd("cquit 1")
    return
  end
  vim.defer_fn(poll, 200)
end

vim.defer_fn(poll, 500)
"""


def read_status(path):
    try:
        with open(path) as f:
            return dict(line.split("=", 1) for line in f.read().splitlines() if "=" in line)
    except OSError:
        return {}


def wait_status(path, key, timeout, pty=None):
    """等状态文件里出现某个键。给了 pty 就在等待时持续读它的输出：Neovim 启动时会查询终端型号和背景色，
    边读边应答它才能马上继续；读得晚了，应答会留在输入缓冲里被当成按键。"""
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        status = read_status(path)
        if key in status:
            return status
        if pty is not None:
            pty.pump(0.1)
        else:
            time.sleep(0.1)
    return read_status(path)


def main():
    root = tempfile.mkdtemp(prefix="nvim-pty-completion-")
    pty = None
    try:
        with open(os.path.join(root, "sample.c"), "w") as f:
            f.write("\n".join(SAMPLE) + "\n")
        with open(os.path.join(root, "driver.lua"), "w") as f:
            f.write(DRIVER)
        status_file = os.path.join(root, "status")

        env = terminal_env()
        env["ALIGN_COMPLETION_STATUS"] = status_file
        # +N 把光标放到第 N 行（行号从 1 起算）：sample.c 里那一行只有两个空格的空行
        body_line = SAMPLE.index("  ") + 1
        pty = Pty(
            ["nvim", "-i", "NONE", "-c", "luafile " + os.path.join(root, "driver.lua"), "+%d" % body_line, "sample.c"],
            cwd=root,
            env=env,
        )

        status = wait_status(status_file, "started", 40, pty)
        if "started" not in status:
            raise RuntimeError("Neovim 40 秒内没有启动完成：" + visible(pty.buf)[-300:])
        time.sleep(1.0)
        pty.drain(0.2)

        # A = 在行尾进入插入模式；然后真的逐个字符输入
        pty.send("A")
        time.sleep(0.5)
        pty.type_text("hel")

        status = wait_status(status_file, "menu", 30, pty)
        if status.get("menu") != "1":
            return fail("输入 hel 之后 30 秒内补全菜单没有弹出；这一行是：%r" % status.get("line"))

        pty.drain(0.4)
        pty.send("\r")  # 确认第一个候选

        deadline = time.monotonic() + 20
        while time.monotonic() < deadline:
            status = read_status(status_file)
            if "line" in status:
                break
            pty.pump(0.1)

        line = status.get("line")
        if line == "  helper()":
            print("PASS  completion  插入模式输入 hel，菜单弹出；回车后这一行是 %r，模式 %s" % (line, status.get("mode")))
            return 0
        return fail("回车后这一行是 %r（期望 '  helper()'），模式 %s" % (line, status.get("mode")))
    except Exception as exc:
        return fail("抛错：%s" % exc)
    finally:
        if pty is not None:
            pty.close()
        shutil.rmtree(root, ignore_errors=True)


def fail(detail):
    print("FAIL  completion  " + detail)
    return 1


if __name__ == "__main__":
    sys.exit(main())
