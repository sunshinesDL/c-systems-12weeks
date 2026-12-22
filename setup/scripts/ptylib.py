"""ptylib —— 用伪终端驱动交互式程序的小工具，只依赖标准库。

为什么要用伪终端：按键绑定、补全菜单、fzf 界面这些能力，只有程序认为自己是连在终端上时
才会启用；直接给它接管道，它走的是另一条路径。这里开一个真实的伪终端，往里写按键，读回屏幕输出。

给 WSL 的说明：这套机制在 WSL 里同样可用，不需要 Windows 侧配合。
"""

import codecs
import fcntl
import os
import pty
import re
import select
import signal
import struct
import termios
import time

# 程序会向终端发查询，等终端回答后才继续。伪终端只是一个管道，没人回答，
# fzf 就会停在「等光标位置」这一步，界面永远画不出来（2026-12-11 实测）。
# 所以下面这些查询由 Pty 代为应答，扮演真实终端的角色。
QUERIES = [
    (re.compile(r"\x1b\[6n"), "\x1b[10;1R"),  # 查光标位置：回答第 10 行第 1 列
    (re.compile(r"\x1b\[>c"), "\x1b[>0;0;0c"),  # 查终端型号（次级）：回答一个通用型号
    (re.compile(r"\x1b\[c"), "\x1b[?1;2c"),  # 查终端型号（初级）：回答 VT100 带高级视频
    (re.compile(r"\x1b\]11;\?(?:\x07|\x1b\\)"), "\x1b]11;rgb:0000/0000/0000\x1b\\"),  # 查背景色：回答黑色
]


class Pty:
    """一个跑在伪终端里的子进程。"""

    def __init__(self, argv, cwd=None, env=None, rows=40, cols=180):
        pid, fd = pty.fork()
        if pid == 0:  # 子进程
            try:
                if cwd:
                    os.chdir(cwd)
                os.execvpe(argv[0], argv, env if env is not None else os.environ.copy())
            except Exception:
                os._exit(127)
        self.pid = pid
        self.fd = fd
        fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))
        self._decoder = codecs.getincrementaldecoder("utf-8")("replace")
        self.buf = ""  # 自上次 mark() 以来读到的全部输出
        self._scanned = 0  # buf 里已经检查过终端查询的位置

    # ---- 读

    def _answer_queries(self):
        """在输出里找终端查询，并代替终端作答。末尾 8 个字符可能是不完整的序列，留到下次再查。"""
        end = max(self._scanned, len(self.buf) - 8)
        chunk = self.buf[self._scanned:end]
        if chunk:
            self._scanned = end
            for pattern, reply in QUERIES:
                for _ in pattern.finditer(chunk):
                    os.write(self.fd, reply.encode())

    def _read_some(self):
        """读一批输出。返回 False 表示对端已关闭。"""
        try:
            data = os.read(self.fd, 65536)
        except OSError:
            return False
        if not data:
            return False
        self.buf += self._decoder.decode(data)
        self._answer_queries()
        return True

    def mark(self):
        """清空已读内容，之后的 wait_for 只在新的输出里找。"""
        self.buf = ""
        self._scanned = 0

    def wait_for(self, patterns, timeout):
        """等到输出里出现 patterns 中任意一个。返回 (命中的 pattern, 当前全部输出)；超时返回 (None, 输出)。"""
        if isinstance(patterns, str):
            patterns = [patterns]
        deadline = time.monotonic() + timeout
        while True:
            for pattern in patterns:
                if pattern in self.buf:
                    return pattern, self.buf
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                return None, self.buf
            ready, _, _ = select.select([self.fd], [], [], min(remaining, 0.2))
            if ready and not self._read_some():
                return None, self.buf

    def drain(self, seconds):
        """持续读 seconds 秒，丢弃内容。用于等程序把界面画完。"""
        self.pump(seconds)
        self.buf = ""
        self._scanned = 0

    def pump(self, seconds):
        """持续读 seconds 秒并保留内容。等待期间要调用它：边读边应答终端查询。"""
        deadline = time.monotonic() + seconds
        while time.monotonic() < deadline:
            ready, _, _ = select.select([self.fd], [], [], 0.05)
            if ready and not self._read_some():
                break

    # ---- 写

    def send(self, data):
        os.write(self.fd, data if isinstance(data, bytes) else data.encode())

    def type_text(self, text, delay=0.03):
        """逐字符输入，模拟真人敲键盘。一次写进去的话有些程序会把后面的字符当成粘贴。"""
        for char in text:
            self.send(char)
            time.sleep(delay)

    # ---- 收尾

    def wait_exit(self, timeout):
        """等子进程退出，返回退出码；超时返回 None。"""
        deadline = time.monotonic() + timeout
        while True:
            pid, status = os.waitpid(self.pid, os.WNOHANG)
            if pid:
                if os.WIFEXITED(status):
                    return os.WEXITSTATUS(status)
                return -os.WTERMSIG(status)
            if time.monotonic() >= deadline:
                return None
            time.sleep(0.05)

    def close(self):
        """结束子进程并回收。已退出则什么都不做。"""
        try:
            os.close(self.fd)
        except OSError:
            pass
        try:
            os.kill(self.pid, signal.SIGTERM)
        except ProcessLookupError:
            return
        if self.wait_exit(3) is None:
            try:
                os.kill(self.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            self.wait_exit(3)


def descendant_named(pid, name):
    """pid 的后代进程里，名字（comm）等于 name 的有哪些。只适用于 Linux 的 /proc。"""
    parents = {}
    comms = {}
    try:
        entries = os.listdir("/proc")
    except OSError:
        return []
    for entry in entries:
        if not entry.isdigit():
            continue
        try:
            with open("/proc/%s/stat" % entry) as f:
                stat = f.read()
        except OSError:
            continue
        # 格式是「pid (comm) state ppid …」。comm 里可能有空格和括号，所以按最后一个右括号切。
        close = stat.rfind(")")
        comms[int(entry)] = stat[stat.find("(") + 1 : close]
        parents[int(entry)] = int(stat[close + 2 :].split()[1])
    found = []
    for cpid, comm in comms.items():
        if comm != name:
            continue
        cur = parents.get(cpid, 0)
        for _ in range(10):
            if cur == pid:
                found.append(cpid)
                break
            if cur <= 1:
                break
            cur = parents.get(cur, 0)
    return found


def has_utf8_locale(env):
    """环境里有没有一个 UTF-8 的区域设置。没有的话 fzf 会用 ASCII 画边框。"""
    for key in ("LC_ALL", "LC_CTYPE", "LANG"):
        value = env.get(key, "")
        if value and key == "LC_ALL" and "UTF-8" not in value.upper():
            return False
        if value and "UTF-8" in value.upper():
            return True
    return False


def visible(text):
    """把屏幕输出压成一行，方便写进报告：去掉 ANSI 转义序列和换行。"""
    out = []
    i = 0
    n = len(text)
    while i < n:
        ch = text[i]
        if ch == "\x1b":
            i += 1
            if i < n and text[i] == "[":
                i += 1
                while i < n and not ("@" <= text[i] <= "~"):
                    i += 1
                i += 1
            elif i < n and text[i] in "()]":
                i += 2
            else:
                i += 1
        elif ch in "\r\n":
            out.append(" ⏎ ")
            i += 1
        else:
            out.append(ch)
            i += 1
    return "".join(out)
