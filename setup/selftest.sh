#!/usr/bin/env bash
# 沙箱演练。在参照机上把交接包的脚本按目标机上的顺序完整走一遍：S0～S6 全在沙箱家目录里，S7 对参照机只读。
#
# 用法：bash selftest.sh                     全部。2026-12-21 在参照机上实测 6 分钟（S3 联网安装 1 到 2 分钟，看网络；
#                                           网络差时 install-user.sh 自己会重试，最长可能一个多小时）
#       bash selftest.sh --skip-install      不联网：跳过 S3、S4，S5 和 S7 的 verify.sh 只跑 --quick。几分钟，先把脚本自身的毛病验出来
#       bash selftest.sh --from S3           沿用上一轮留下的沙箱，从 S3 接着做（上一轮中途失败时用）；S0 不重新打包
#       bash selftest.sh --from S3 --refresh 同上，但先重新打包、把沙箱里的交接包副本换成新的（改了脚本之后用）
#       bash selftest.sh --docs            只做 S0、S1、S8：在沙箱里起 opencode 会话，验执行文档（AGENTS.md 被加载、压缩后仍在；
#                                           阶段能续做）。要把参照机的模型 API Key 临时复制进沙箱，联网，有少量费用，所以不进默认流程。
#       bash selftest.sh --with-docs      全部节都做，含 S8（最终验证用这个：一份记录里从 S0 到 S8 都有）
#                                           改了 AGENTS.md 或 stages/ 之后用 --docs 重跑一次；--docs --from S8 沿用上一轮的沙箱。家目录不重新预置
#
#   S0  pack.sh 重新打包：MANIFEST.sha256 是当前脚本的
#   S1  bootstrap.sh --skip-sudo：交接包复制进沙箱家目录，Node、opencode 从离线包解压，配置和技能落地。跑两遍，核对第二遍不重复做事。
#       源是按移动硬盘模拟的副本（thinkbook-bundle/handoff/<包名>/，所有文件 644），顺带验可执行位按 exec-bits.txt 补回
#   S2  apply-config.sh：先 --backup-only，再跑几遍。核对备份内容、幂等、和参照机不同的用户文件不被覆盖、GNOME 设置落地
#   S3  install-user.sh（联网）：每个工具装进沙箱家目录，核对版本和给回滚留的记录
#   S4  bootstrap-nvim.sh（联网）：插件、解析器；再跑端到端检查和补全的伪终端测试；重跑一遍核对状态不变
#   S5  verify.sh 全量，在沙箱里跑：每一项的状态都要和预期的对得上（见下面「verify.sh 的结果怎么判」）
#   S6  rollback.sh：试运行，再 --apply。核对回到「备份那一刻」的家目录（逐字节），引导段放的东西原样保留
#   S7  参照机上只读地跑 inventory-linux.sh、live-hw-check.sh、verify-toolchain.sh、verify.sh
#   S8  （--docs）在沙箱里起 opencode 会话（--standalone 私有服务）：AGENTS.md 被加载、手动压缩后仍在；阶段能续做
#
# 结果写进 work/selftest-result.md（不打包）。全部通过时沙箱删掉；有失败时沙箱留在 $SB_ROOT，日志在它的 logs/ 里。
#
# ---------------------------------------------------------------- 为什么要有这个脚本
# 交接包是要交给另一台机器上的 opencode 执行的，那边出了问题只能靠文档。所以交出去之前，在参照机上把同样的流程走一遍。
#
# ---------------------------------------------------------------- 沙箱环境（重要）
# 只把 HOME 指向沙箱是不够的。uv、go、npm、Neovim、opencode 都认 XDG_* 变量，带着它们的真实值跑，这些工具读写的是
# 真实的家目录（旧交接包 2026-12-15 演练时因此改动过真实的两个文件）。所以沙箱里的每一条命令都通过下面的 sb() 运行：
#   HOME 和五个 XDG 变量（含 XDG_RUNTIME_DIR）都指向沙箱；PATH 里只有沙箱的 ~/.local/bin 等和系统目录；
#   GSETTINGS_BACKEND=keyfile：GNOME 设置写进沙箱里的一个文件，不碰真实的 dconf。值跨进程读得到，
#     所以「落地了」「回滚回去了」都能用另一个进程核对；
#   TMPDIR 指向沙箱，临时文件落在内存盘上。
# 两道护栏：
#   1. 参照机上会被这些脚本碰到的文件（GUARD_PATHS），沙箱各节做完前后各拍一次快照（带内容的 sha256），内容变了就是演练失败；
#      只是被重写、内容没变的记一条说明（你自己在用这台机器的时候，输入法之类会写回配置）；
#   2. opencode 后台服务的端口是写死的默认值 49374。沙箱里的 opencode auth list 会尝试拉起服务：真实服务在跑时它只是
#      报错退出；真实服务不在时它会把沙箱的服务真的起来并占住端口，之后用户打开 opencode 反而被挡。所以收尾时停掉沙箱自己的服务。
#
# ---------------------------------------------------------------- 沙箱覆盖不到的（要写进 HANDOFF.md 的「验证到了什么程度」）
#   要 sudo 的部分：换源、装系统包、装 Clash 的 deb（bootstrap.sh --skip-sudo 跳过了；install-system.sh 不演练）
#   真实的 dconf：沙箱用的是 keyfile 后端，落地和回滚的机制验到了，「值真的写进了 dconf」要到目标机上看
#   opencode 的后台服务、凭据、MCP：沙箱里没有 API Key，不起服务。这三项在 S5 里是预期失败
#   Clash 的运行时配置（B-2 的产物）、GitHub 的学习仓库（B-5）、图形会话里的输入法：沙箱里没有，S5 里是预期失败或跳过
#   参照机和目标机硬件不同：显卡、主机名在 S5、S7 里是预期失败；参照机的时区（S5、S7）也是，见 SANDBOX_ALLOW_FAIL 和 REFERENCE_ALLOW_FAIL

set -uo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
REAL_HOME="$HOME"
SB_ROOT="${THINKBOOK_SELFTEST_DIR:-/tmp/opencode/thinkbook-selftest}"
SB="$SB_ROOT/sandbox"
HOME_DIR="$SB/home"
LOGS="$SB_ROOT/logs"
SPKG="$HOME_DIR/thinkbook-native-linux"      # bootstrap.sh 在沙箱家目录里放的那份，S2 起都从它跑
RESULT="$HERE/work/selftest-result.md"
BK="$HOME_DIR/.setup-backup"
# 目标机的用户名由 THINKBOOK_TARGET_USER 指定（inventory-linux.sh、verify.sh 读它，不设就是 reborn）。
# 沙箱和参照机上的用户都是 seven，所以整场演练都覆盖成 seven，system:user 才是一条真正验过的检查
export THINKBOOK_TARGET_USER=seven

SKIP_INSTALL=0; FROM=""; REFRESH=0; DOCS=0; DOCS_ONLY=0
while [ $# -gt 0 ]; do
  case "$1" in
    --skip-install) SKIP_INSTALL=1 ;;
    --refresh)      REFRESH=1 ;;
    --docs)         DOCS=1; DOCS_ONLY=1 ;;
    --with-docs)    DOCS=1 ;;
    --from)         shift || { echo "--from 后面要跟节号，如 --from S3" >&2; exit 2; }; FROM="${1:-}" ;;
    *) echo "不认识的参数：$1" >&2; exit 2 ;;
  esac
  shift
done
case "$FROM" in ""|S[0-8]) ;; *) echo "--from 后面要跟节号，如 --from S3" >&2; exit 2 ;; esac

. "$HERE/payload/versions.env"
# 脚本里引用的每个 *_VERSION 都要在版本表里。缺了的话后面用到它的检查会以「未绑定的变量」崩掉，所以先查、再给缺的放个占位
# （2026-12-21 演练抓到：ruff、stylua、shfmt、marksman、taplo 的版本号没生成，install-user.sh 一启动就失败）
VERSIONS_MISSING=""
check_versions_env() {
  local names v
  names="$(grep -ohE '\$\{?[A-Z][A-Z0-9_]*_VERSION\b' "$HERE"/scripts/*.sh "$HERE/payload/gsettings.sh" 2>/dev/null | sed -E 's/^\$\{?//' | sort -u)"
  for v in $names; do [ -n "${!v:-}" ] || VERSIONS_MISSING="$VERSIONS_MISSING $v"; done
  if [ -z "$VERSIONS_MISSING" ]; then ok "版本表完整性：脚本引用的 $(wc -w <<<"$names") 个 *_VERSION 在 payload/versions.env 里都有"
  else bad "payload/versions.env 缺这些版本号（脚本里引用了，但没有生成）：$VERSIONS_MISSING"; fi
  for v in $VERSIONS_MISSING; do eval "$v='（版本表里没有）'"; done
}
FAILED=(); ROWS=(); CUR="S0"; T0="$SECONDS"
log()  { printf '\n========== %s （%s，已用 %s）==========\n' "$*" "$(date '+%H:%M:%S')" "$(secs $((SECONDS - T0)))"; }
ok()   { printf '  [通过] %s\n' "$*"; ROWS+=("$CUR|$*|通过|"); }
bad()  { printf '  [失败] %s\n' "$*"; FAILED+=("$CUR：$*"); ROWS+=("$CUR|$*|失败|"); }
note() { printf '  [说明] %s\n' "$*"; ROWS+=("$CUR|$*|说明|"); }
die()  { echo "错误：$*" >&2; exit 2; }
secs() { printf '%d 分 %02d 秒' "$(($1 / 60))" "$(($1 % 60))"; }

# 节是否要做：没有 --from 时全做；--from Sx 时做 Sx 及之后的（--refresh 时 S0、S1 也做）
active() {
  local n="$(( ${1#S} ))" start=0
  [ -z "$FROM" ] || start="$(( ${FROM#S} ))"
  # --docs（S8，文档层的两项验证）只要 S0、S1、S8：S2～S7 和它无关。--with-docs 是全部都做、含 S8
  [ "$DOCS_ONLY" = 1 ] && [ "$n" -ge 2 ] && [ "$n" -le 7 ] && return 1
  { [ "$REFRESH" = 1 ] && { [ "$n" = 0 ] || [ "$n" = 1 ]; }; } && return 0
  [ "$n" -ge "$start" ]
}

# ---------------------------------------------------------------- 沙箱里运行
PROXY_ENV=()
for v in http_proxy https_proxy all_proxy no_proxy; do [ -n "${!v:-}" ] && PROXY_ENV+=("$v=${!v}"); done
# 家目录快照里不看的东西：演练自己的日志、改名存档的备份目录、沙箱专用的 GNOME 设置文件、opencode 每次运行都会写的日志和缓存，
# 以及两个系统缓存（~/.cache/fontconfig/ 是目录，~/.cache/xdg-terminal-exec 是文件）：verify.sh 跑 fc-list、xdg-terminal-exec 时
# 它们自己建的，真实的桌面上登录后就有，回滚也不删它们，只是沙箱预置的环境里没有
VOLATILE=(
  -not -path './.setup-backup*' -not -path './thinkbook-native-linux/work/*' -not -path './.config/glib-2.0/*'
  -not -path './.local/share/opencode/*' -not -path './.cache/opencode/*' -not -path './.local/state/opencode/*'
  -not -path './.cache/fontconfig' -not -path './.cache/fontconfig/*'
  -not -path './.cache/xdg-terminal-exec' -not -path './.cache/xdg-terminal-exec/*'
  -not -path '*/__pycache__/*'
)
# 回滚之后允许和备份那一刻不一样的「用户数据」：伪终端测试里 shell 被正常使用，这些文件被改写。回滚不恢复用户数据
# （zoxide 的库在 Ubuntu 26.04 的 apt 版里是 ~/.local/share/zoxide/db.zo；别的版本可能放在 ~/.local/state/zoxide/）
USER_DATA_RESIDUE='(\./\.bash_history|\./\.local/(share|state)/zoxide/db\.zo)'

sb() {
  # env -i 会清掉环境，目标机用户名的覆盖要在这里显式传进去（上面 export 的那个），不然沙箱里的 verify.sh 会按默认的 reborn 判
  env -i HOME="$HOME_DIR" USER="$USER" LOGNAME="$USER" SHELL=/bin/bash TERM="${TERM:-xterm-256color}" \
    LANG=zh_CN.UTF-8 TMPDIR="$SB/tmp" \
    PATH="$HOME_DIR/.local/bin:$HOME_DIR/.local/go/bin:$HOME_DIR/go/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/snap/bin" \
    XDG_CONFIG_HOME="$HOME_DIR/.config" XDG_DATA_HOME="$HOME_DIR/.local/share" \
    XDG_STATE_HOME="$HOME_DIR/.local/state" XDG_CACHE_HOME="$HOME_DIR/.cache" XDG_RUNTIME_DIR="$SB/run" \
    GSETTINGS_BACKEND=keyfile THINKBOOK_TARGET_USER="$THINKBOOK_TARGET_USER" "${PROXY_ENV[@]}" "$@"
}

# 以某个家目录为 HOME 的 opencode 后台服务进程
service_pids_of() { # service_pids_of <家目录>
  local p
  for p in $(pgrep -f '[o]pencode.exe serve --service' 2>/dev/null); do
    [ "$(tr '\0' '\n' < "/proc/$p/environ" 2>/dev/null | sed -n 's/^HOME=//p')" = "$1" ] && echo "$p"
  done
}
stop_sandbox_service() {
  [ -n "$(service_pids_of "$HOME_DIR")" ] || return 0
  [ -x "$HOME_DIR/.local/bin/opencode" ] && sb timeout 60 opencode service stop >/dev/null 2>&1 || true
  sleep 2
  local p; for p in $(service_pids_of "$HOME_DIR"); do kill "$p" 2>/dev/null || true; done
  sleep 1
}
# 沙箱里以 opencode 起的所有进程（--standalone 的私有服务不带 --service，service_pids_of 抓不到它）
sandbox_oc_pids() {
  local p h
  # 只认 opencode 自己的可执行程序（opencode / opencode.exe 后面跟着空格或行尾），不认命令行里碰巧带这个词的别的进程。
  # 读别的进程的 /proc/<pid>/environ 偶尔会卡住（2026-12-21 有一轮收尾莫名多花了 22 分钟，怀疑是它），所以每次限时 5 秒
  for p in $(pgrep -f '(^|[ /])(opencode|opencode\.exe)([ ]|$)' 2>/dev/null); do
    h="$(timeout 5 tr '\0' '\n' < "/proc/$p/environ" 2>/dev/null | sed -n 's/^HOME=//p')"
    [ $? -ne 124 ] || { echo "selftest.sh：读进程 $p 的环境变量超时，跳过它" >&2; continue; }
    [ "$h" = "$HOME_DIR" ] && echo "$p"
  done
}
KEY_SRC="$REAL_HOME/.config/opencode/secrets/zhipuai-api-key"   # S8（--docs）要用的模型 API Key：临时复制进沙箱，见 S8
KEY_DST="$HOME_DIR/.config/opencode/secrets/zhipuai-api-key"
trap 'stop_sandbox_service; for p in $(sandbox_oc_pids); do kill "$p" 2>/dev/null; done; rm -f "$KEY_DST"' EXIT
REAL_SERVICE_PIDS="$(service_pids_of "$REAL_HOME" | tr '\n' ' ')"

# 家目录快照：文件的校验和、链接的目标
manifest_ex() {
  (cd "$1" && {
    find . -type f "${VOLATILE[@]}" -print0 2>/dev/null | LC_ALL=C sort -z | xargs -0 -r sha256sum 2>/dev/null | awk '{ print "f " $1 " " $2 }' | LC_ALL=C sort
    find . -type l "${VOLATILE[@]}" -printf 'l %p -> %l\n' 2>/dev/null | LC_ALL=C sort
  })
}
# 参照机护栏用的快照：路径、修改时间、大小、类型、内容（普通文件是 sha256）。~/Dev/env/ubuntu-dev-setup/temp/ 是别的会话的活工作区
# （2026-12-21 演练时有个监控任务每 5 分钟往里写一次），也不进交接包，不算在内。
# ime-voice/input-method-panel-caret-status-indicator/ 同理：进行中的工作，别的会话在写，不进交接包（2026-12-22 用户定），不算在内。
# 判定看内容：内容变了才是演练失败；只是被重写、内容没变的记一条说明。2026-12-21 有一轮，用户自己在用这台机器，
# fcitx5 把 ~/.config/fcitx5 下的配置原样写了一遍，只看修改时间的护栏把它报成了失败
guard_snapshot() {
  [ -f "$SB_ROOT/guardtool.py" ] || cat > "$SB_ROOT/guardtool.py" <<'PY'
#!/usr/bin/env python3
"""selftest.sh 的护栏：参照机快照和比对。
snap <家目录> <相对路径>...        每行：路径|修改时间|大小|类型|内容（普通文件是 sha256，链接是目标，目录是 -）
judge <之前> <之后> [不放行的正则]  输出两类行：CONTENT<TAB>路径<TAB>怎么了（内容变了、类型变了、多了、少了）；MTIME<TAB>路径（被重写过，内容没变）"""
import hashlib, os, re, stat, sys

def digest(p):
    h = hashlib.sha256()
    with open(p, "rb") as f:
        for b in iter(lambda: f.read(1 << 20), b""):
            h.update(b)
    return h.hexdigest()

def snap(home, rels):
    skips = {os.path.join(home, r) for r in ("Dev/env/ubuntu-dev-setup/temp",
               "Dev/env/ubuntu-dev-setup/ime-voice/input-method-panel-caret-status-indicator")}
    rows = []
    def visit(p):
        try:
            st = os.lstat(p)
        except OSError:
            return
        if stat.S_ISDIR(st.st_mode):
            if p in skips:
                return
            rows.append((p, st.st_mtime_ns, st.st_size, "d", "-"))
            try:
                names = sorted(os.listdir(p))
            except OSError:
                names = []
            for n in names:
                visit(os.path.join(p, n))
        elif stat.S_ISLNK(st.st_mode):
            try:
                body = os.readlink(p)
            except OSError:
                body = "?"
            rows.append((p, st.st_mtime_ns, st.st_size, "l", body))
        elif stat.S_ISREG(st.st_mode):
            try:
                body = digest(p)
            except OSError:
                body = "?"
            rows.append((p, st.st_mtime_ns, st.st_size, "f", body))
        else:
            rows.append((p, st.st_mtime_ns, st.st_size, "o", "-"))
    for rel in rels:
        visit(os.path.join(home, rel))
    for p, mt, sz, kind, body in sorted(rows):
        print("%s|%d|%d|%s|%s" % (p, mt, sz, kind, body))

def load(path):
    d = {}
    for line in open(path, encoding="utf-8", errors="replace"):
        parts = line.rstrip("\n").split("|", 4)
        if len(parts) == 5:
            d[parts[0]] = parts[1:]
    return d

def judge(a, b, exclude):
    rx = re.compile(exclude) if exclude else None
    for p in sorted(set(a) | set(b)):
        if rx and rx.search(p):
            continue
        if p not in a:
            print("CONTENT\t%s\t多了" % p)
        elif p not in b:
            print("CONTENT\t%s\t少了" % p)
        elif a[p][2:] != b[p][2:]:
            print("CONTENT\t%s\t%s" % (p, "类型变了" if a[p][2] != b[p][2] else "内容变了"))
        elif a[p][0] != b[p][0]:
            print("MTIME\t%s" % p)

if sys.argv[1] == "snap":
    snap(sys.argv[2], sys.argv[3:])
else:
    judge(load(sys.argv[2]), load(sys.argv[3]), sys.argv[4] if len(sys.argv) > 4 else "")
PY
  python3 "$SB_ROOT/guardtool.py" snap "$REAL_HOME" "${GUARD_PATHS[@]}"
}
GUARD_PATHS=(
  .bashrc .profile .bash_profile .bash_login .tmux.conf .bash_history .npmrc
  .config/nvim .config/ghostty/config .config/ubuntu-xdg-terminals.list .config/fontconfig/fonts.conf .config/fcitx5
  .config/opencode/AGENTS.md .config/opencode/cli.json .config/opencode/opencode.json .config/opencode/plugins .config/opencode/scripts
  .agents/skills Dev/env/ubuntu-dev-setup
  .local/bin .local/lib/nodejs .local/lib/node_modules/@opencode
  .local/share/nvim .local/state/nvim .cache/nvim .local/share/zoxide .local/state/zoxide
  .local/share/io.github.clash-verge-rev.clash-verge-rev/geoip.dat
  .local/share/io.github.clash-verge-rev.clash-verge-rev/geosite.dat
  .local/share/io.github.clash-verge-rev.clash-verge-rev/ASN.mmdb
  .local/share/io.github.clash-verge-rev.clash-verge-rev/Country.mmdb
)

expected_parsers() {   # 配置要求的解析器个数（只数列表项形式的行）
  python3 -c '
import re, sys
text = open(sys.argv[1]).read()
block = re.search(r"ensure_installed\s*=\s*\{(.*?)\n\s*\}", text, re.S).group(1)
print(len(re.findall(r"^\s*\"([a-z_]+)\"\s*,?\s*$", block, re.M)))
' "$HERE/payload/nvim/lua/plugins/treesitter.lua"
}
lazy_commit() { python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["lazy.nvim"]["commit"])' "$HERE/payload/nvim/lazy-lock.json"; }
have_parsers() { ls "$HOME_DIR/.local/share/nvim/lazy/nvim-treesitter/parser" 2>/dev/null | grep -c '\.so$'; }
have() { command -v "$1" >/dev/null 2>&1; }
in_list() { local e; for e in $1; do [ "$e" = "$2" ] && return 0; done; return 1; }
load_mcp_judge() { # 把 verify.sh 里 opencode:mcp 的判定函数（mcp_judge）取进来单独验；取不到返回非 0
  eval "$(sed -n '/^mcp_judge() {/,/^}/p' "$HERE/scripts/verify.sh")"; declare -F mcp_judge >/dev/null
}

# 交接包里的 Neovim 配置和某个家目录里的逐文件比对；不一致的文件名放进 differ
compare_nvim_config() {
  same=0; differ=""
  local rel
  while IFS= read -r rel; do
    if cmp -s "$HERE/payload/nvim/$rel" "$1/.config/nvim/$rel"; then same=$((same + 1)); else differ="$differ $rel"; fi
  done < <(cd "$HERE/payload/nvim" && find . -type f | sed 's|^\./||')
}

# 沙箱里的 GNOME 设置和参照机登记的值（payload/gsettings.txt）逐键比。用新进程读：值必须落到了持久的地方
gnome_matches() { # 返回 0 表示全部一致；G_BAD 是不一致的键
  local schema key value
  G_BAD=""
  while IFS='|' read -r schema key value; do
    case "$schema" in '#'*) continue ;; esac
    [ -n "${key:-}" ] || continue
    [ "$(sb gsettings get "$schema" "$key")" = "$value" ] || G_BAD="$G_BAD $key"
  done < "$HERE/payload/gsettings.txt"
  [ -z "$G_BAD" ]
}
gnome_keys_n() { grep -vc '^#' "$HERE/payload/gsettings.txt"; }

# 预置「旧环境」：一台装好系统、跑过系统层安装、被用户用过一阵子的机器。用户自己的文件故意和参照机的不一样
seed() {
  stop_sandbox_service
  chmod -R u+w "$SB" 2>/dev/null || true
  rm -rf "$SB"
  mkdir -p "$SB/run" "$SB/tmp" "$HOME_DIR/.config/nvim/lua" "$HOME_DIR/.local/bin" "$HOME_DIR/.local/share/zoxide"
  chmod 700 "$SB/run"
  cp /etc/skel/.bashrc "$HOME_DIR/.bashrc"
  cp /etc/skel/.profile "$HOME_DIR/.profile"
  printf '# 我自己的 tmux 配置\nset -g mouse off\nset -g prefix C-a\n' > "$HOME_DIR/.tmux.conf"
  printf 'vim.cmd([[set nocompatible]])\nvim.opt.number = true\n' > "$HOME_DIR/.config/nvim/init.lua"
  printf 'local M = {}\nreturn M\n' > "$HOME_DIR/.config/nvim/lua/old.lua"
  echo "keep me" > "$HOME_DIR/.local/share/zoxide/note.txt"
  printf '#!/bin/sh\necho my-own-tool\n' > "$HOME_DIR/.local/bin/my-own-tool"
  printf '#!/bin/sh\necho old uv 0.1\n' > "$HOME_DIR/.local/bin/uv"
  chmod 755 "$HOME_DIR/.local/bin/my-own-tool" "$HOME_DIR/.local/bin/uv"
  # 以前自己装的 node：指向别处的链接。引导段应当直接把它换成自己管理的那一个
  ln -s /usr/bin/node "$HOME_DIR/.local/bin/node"
}

# ---------------------------------------------------------------- verify.sh 的结果怎么判
# 把 verify.sh 的输出解析成「状态 组:项」，一行一条，放进 VSTAT。解析不了的状态行记进 VBAD：
# 畸形行不能悄悄丢掉，否则那一项在预期清单里就成了隐形的（2026-12-21 演练抓到：toolchain 组的条目名一度全为空）
parse_verify() {
  VSTAT=(); VBAD=0
  local line n_all=0
  while IFS= read -r line; do
    case "$line" in
      "[PASS] "*|"[FAIL] "*|"[SKIP] "*) n_all=$((n_all + 1)) ;;
      *) continue ;;
    esac
    if [[ "$line" =~ ^\[(PASS|FAIL|SKIP)\]\ ([a-z]+):([^[:space:]]+) ]]; then VSTAT+=("${BASH_REMATCH[1]} ${BASH_REMATCH[2]}:${BASH_REMATCH[3]}")
    else VBAD=$((VBAD + 1)); fi
  done < "$1"
}
vstat_of() { local e; for e in "${VSTAT[@]}"; do [ "${e#* }" = "$1" ] && { echo "${e%% *}"; return 0; }; done; echo MISSING; }
SENSITIVE="opencode:mcp opencode:auth"     # 说明文字里可能带出日志内容的项，演练的输出里不显示它们的原因

# judge <场景> <必须通过的项> <允许失败的项> <允许跳过的项>。三个清单都是空格分隔的「组:项」。
# 清单之外：通过可以，失败和跳过都算演练失败——这样「某一项悄悄跳过了」也抓得到
judge() {
  local scene="$1" must="$2" allow_fail="$3" allow_skip="$4" it st reason n_pass=0 n_fail=0 n_skip=0 e
  for e in "${VSTAT[@]}"; do
    st="${e%% *}"; it="${e#* }"
    case "$st" in
      PASS) n_pass=$((n_pass + 1)) ;;
      SKIP) n_skip=$((n_skip + 1))
            if in_list "$allow_skip" "$it"; then note "$scene verify：$it 跳过，属预期"; else bad "$scene verify：$it 不该跳过"; fi ;;
      FAIL) n_fail=$((n_fail + 1))
            if in_list "$allow_fail" "$it"; then note "$scene verify：$it 失败，属预期"
            else
              reason="$(grep -m1 -F "[FAIL] $it " "$scene_log" | cut -c1-220)"
              in_list "$SENSITIVE" "$it" && reason="[FAIL] $it（说明不显示，看 work/verify/ 下对应的日志）"
              bad "$scene verify：$it 不该失败 —— $reason"
            fi ;;
    esac
  done
  for it in $must; do
    st="$(vstat_of "$it")"
    [ "$st" = PASS ] || bad "$scene verify：$it 应当通过，实际是 $st"
  done
  note "$scene verify：共 ${#VSTAT[@]} 项，通过 $n_pass，失败 $n_fail，跳过 $n_skip；其中必须通过的 $(wc -w <<<"$must") 项逐一核对过（没通过的话上面另有失败项）"
}

# 冒烟测试的条目名是 smoke:<名>，不带 toolchain: 前缀；工具的条目名是 toolchain:<名>
# 2026-12-22 起参照机上 ltrace、ninja、pkg-config、apache2-utils 装齐了（附录 E 第 8 条），版本也登记进了 versions.env，
# 所以这四项和依赖它们的两个冒烟测试在沙箱和参照机上都必须通过，不再列进「允许失败」
# 必须通过的工具链项：这一组曾经因为 verify.sh 的一个下标错误整组隐形，所以点名盯着。
# 联网安装之后才有的三个单列，--skip-install 时不算
TOOLCHAIN_MUST_SYSTEM="toolchain:GCC toolchain:GXX toolchain:MAKE toolchain:GDB toolchain:VALGRIND toolchain:STRACE toolchain:CLANGD \
  toolchain:NVIM toolchain:NODE toolchain:NPM toolchain:OPENCODE \
  toolchain:LTRACE toolchain:NINJA toolchain:PKG_CONFIG toolchain:APACHE_BENCH"
TOOLCHAIN_MUST_USER="toolchain:UV toolchain:GO toolchain:GOPLS"
TOOLCHAIN_MUST_SMOKE="smoke:make smoke:asan-run smoke:asan-catch smoke:tsan smoke:valgrind smoke:gdb smoke:strace smoke:cmake-ninja smoke:ab"
# system:timezone 不在必须通过里：参照机 12-28 起有意用 Asia/Kuala_Lumpur，沙箱跑在参照机上读到的也是它，两个场景都列为允许失败。
# 目标机上 B-6 跑的 verify.sh 不受这里影响，照样验 Asia/Shanghai
COMMON_MUST="package:manifest system:os system:kernel system:luks system:session system:user system:lang \
  apt:mirrors apt:audit shell:login-shell shell:starship shell:fzf shell:zoxide shell:bashrc-syntax shell:man \
  terminal:paste-keybind terminal:font-fallback terminal:split-focus gnome:settings fonts:noto-cjk \
  opencode:version opencode:config:AGENTS.md opencode:config:cli.json opencode:config:json opencode:skills opencode:plugins \
  proxy:running proxy:tun proxy:github nvim:version nvim:vim-is-nvim nvim:config-identical"
FULL_MUST="pty:bash-keys nvim:lazy-commit nvim:parsers nvim:checks nvim:pty-completion"
# 沙箱里允许失败的：每一项都有沙箱自己的原因，和目标机上的原因不一定相同
#   proxy:rules   沙箱里没有 Clash 的运行时配置（config.yaml 是 B-2 的产物），verify-chain.py 读不到控制接口
#   system:timezone   沙箱跑在参照机上，timedatectl 读到的是参照机的时区（12-28 起 Asia/Kuala_Lumpur，见 REFERENCE_ALLOW_FAIL）
SANDBOX_ALLOW_FAIL="system:gpu system:hostname system:timezone opencode:service opencode:auth opencode:mcp terminal:ghostty proxy:rules"
SANDBOX_ALLOW_SKIP="apt:update-warnings github:ssh github:repo ime:check ime:test"
# 参照机上允许失败的：都是参照机自己的出入（见 HANDOFF.md 和向用户的汇报）。
# shell:bashrc:thinkbook:bashrc-extras 不在这里：2026-12-22 参照机的 ~/.bashrc 里那两段打上了标记，这一项在参照机上必须通过（见 S7 的 judge）
# toolchain:LTRACE 等四项和 smoke:ab、smoke:cmake-ninja 也不在这里：同日参照机上装齐了，归 TOOLCHAIN_MUST_*
# github:repo 也不在这里：同日学习仓库建好、推上去了，这一项在参照机上必须通过（见 S7 的 judge）。
# github:ssh 留着：参照机按用户的选择只给这一个仓库配了 core.sshCommand（走 443、Deploy key），没配 Host github.com，
#   而 verify.sh 判的是字面的 ssh -T git@github.com → 参照机上这一项按设计就是失败；目标机上由 B-5 配好，必须通过
# system:timezone（2026-12-28 起）：参照机的时区用户有意改成了 Asia/Kuala_Lumpur，目标机仍按约定是 Asia/Shanghai
#   （安装器里设的，见 stages/user/installer.md 和 reference/sync-and-diffs.md）。时区不进包，只是两台机器的一处已知差异
REFERENCE_ALLOW_FAIL="system:gpu system:hostname system:timezone github:ssh terminal:ghostty"
REFERENCE_ALLOW_SKIP="apt:update-warnings"
if [ "$SKIP_INSTALL" = 1 ]; then
  FULL_MUST=""
  SANDBOX_ALLOW_FAIL="$SANDBOX_ALLOW_FAIL nvim:lazy-commit nvim:parsers toolchain:RUFF toolchain:STYLUA toolchain:SHFMT toolchain:MARKSMAN toolchain:TAPLO toolchain:UV toolchain:GO toolchain:GOPLS"
  SANDBOX_ALLOW_SKIP="$SANDBOX_ALLOW_SKIP pty:bash-keys nvim:checks nvim:pty-completion"
  REFERENCE_ALLOW_SKIP="$REFERENCE_ALLOW_SKIP pty:bash-keys nvim:checks nvim:pty-completion"
  COMMON_MUST="$COMMON_MUST $TOOLCHAIN_MUST_SYSTEM $TOOLCHAIN_MUST_SMOKE"
else
  REFERENCE_MUST_EXTRA="nvim:lazy-commit nvim:parsers"
  COMMON_MUST="$COMMON_MUST $TOOLCHAIN_MUST_SYSTEM $TOOLCHAIN_MUST_USER $TOOLCHAIN_MUST_SMOKE"
fi

# 沙箱里的 git：GIT_OPTIONAL_LOCKS=0 不让 git status 顺手改写 .git/index（下面要比「重跑前后家目录逐字节不变」）
sbgit() { sb env GIT_OPTIONAL_LOCKS=0 git "$@"; }
# ~/.config/opencode 的 Git 仓库对不对（2026-12-30 起 bootstrap.sh 建；snapshot.sh 只往这个仓库提交 AGENTS.md）。
# 第一处不对的就打印原因并以 1 退出；全对则无输出、退出 0
oc_git_check() {
  local oc="$1" want p
  cmp -s "$HERE/payload/opencode/.gitignore" "$oc/.gitignore" || { echo ".gitignore 和交接包不一致"; return 1; }
  [ "$(sbgit -C "$oc" rev-parse --is-inside-work-tree 2>/dev/null)" = true ] || { echo "不是 Git 仓库"; return 1; }
  [ "$(sbgit -C "$oc" rev-list --count HEAD 2>/dev/null)" = 1 ] || { echo "提交数是 $(sbgit -C "$oc" rev-list --count HEAD 2>/dev/null)，应为 1"; return 1; }
  [ -z "$(sbgit -C "$oc" status --porcelain --untracked-files=no 2>/dev/null)" ] || { echo "已跟踪的文件有改动：$(sbgit -C "$oc" status --porcelain --untracked-files=no 2>/dev/null | head -n 3 | tr '\n' ';')"; return 1; }
  # 该跟踪的：.gitignore、AGENTS.md、README.md、cli.json，加包里 plugins/、scripts/ 下的文件（bootstrap.sh 放进家的就这几样）
  want="$(cd "$HERE/payload/opencode" && { printf '%s\n' .gitignore AGENTS.md README.md cli.json; find plugins scripts -type f; } | LC_ALL=C sort)"
  [ "$(sbgit -C "$oc" ls-files 2>/dev/null | LC_ALL=C sort)" = "$want" ] || { echo "跟踪的文件不对：$(sbgit -C "$oc" ls-files 2>/dev/null | tr '\n' ' ')"; return 1; }
  for p in secrets/probe service.json opencode.json; do
    sbgit -C "$oc" check-ignore -q "$p" 2>/dev/null || { echo "$p 没有被 .gitignore 排除"; return 1; }
  done
}

# 沙箱里的 opencode：精简过的离线子树解压之后要能独立运行；配置里不能带任何凭据
check_opencode_landed() {
  local oc="$HOME_DIR/.config/opencode" f n differ=0
  if [ "$(sb opencode --version 2>/dev/null)" = "opencode v$OPENCODE_VERSION" ]; then
    ok "沙箱里的 opencode 能运行：opencode v$OPENCODE_VERSION（离线包里只有 @opencode/cli 的 package.json 和 bin/opencode.exe）"
  else
    bad "沙箱里的 opencode 跑不起来或版本不对：期望 opencode v$OPENCODE_VERSION，实际「$(sb opencode --version 2>&1 | head -n 1)」"
  fi
  if [ ! -d "$HOME_DIR/.local/lib/node_modules/@opencode/cli-linux-x64" ] && [ "$(ls -1 "$HOME_DIR/.local/lib/node_modules/@opencode" 2>/dev/null | tr '\n' ' ')" = "cli " ]; then
    ok "没有退回在线安装：~/.local/lib/node_modules/@opencode 里只有 cli"
  else
    bad "~/.local/lib/node_modules/@opencode 里不止 cli（离线包解压后版本不对，退回在线装了？）"
  fi
  [ "$(readlink "$HOME_DIR/.local/bin/opencode")" = "../lib/node_modules/@opencode/cli/bin/opencode.exe" ] \
    && ok "~/.local/bin/opencode 是相对链接，和参照机同一个布局" || bad "~/.local/bin/opencode 的链接不对：$(readlink "$HOME_DIR/.local/bin/opencode" 2>&1)"
  # 期望的 opencode.json：模板去掉 mcp.vmark；MiniMax 没写 disabled 才补 true（和 bootstrap.sh 同一个规则：模板里明写了的以模板为准）
  if [ "$(stat -c %a "$oc/opencode.json" 2>/dev/null)" = 600 ] && ! grep -q '"vmark"' "$oc/opencode.json" 2>/dev/null \
     && python3 - "$HERE/payload/opencode/opencode.example.json" "$oc/opencode.json" <<'PY'
import json, sys
want = json.load(open(sys.argv[1], encoding="utf-8")); want.get("mcp", {}).pop("vmark", None)
servers = want.get("mcp", {}).get("servers") or {}
if "MiniMax" in servers and "disabled" not in servers["MiniMax"]:
    servers["MiniMax"]["disabled"] = True
sys.exit(0 if json.load(open(sys.argv[2], encoding="utf-8")) == want else 1)
PY
  then ok "opencode.json：权限 600，内容是模板去掉 mcp.vmark、MiniMax 标成停用（disabled: true）"
  else bad "opencode.json 不对：权限 $(stat -c %a "$oc/opencode.json" 2>/dev/null || echo 无)；$(grep -q '"vmark"' "$oc/opencode.json" 2>/dev/null && echo '还带着 mcp.vmark' || echo '不含 vmark')；MiniMax 的 disabled 是 $(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("mcp",{}).get("servers",{}).get("MiniMax",{}).get("disabled","没写"))' "$oc/opencode.json" 2>/dev/null)；内容是否等于「模板去掉 vmark、MiniMax 停用」见上一步的判定"; fi
  # MiniMax 停用要真的停用：配置里写的是布尔 true（写成字符串 "true" 或 1 opencode 不认）
  if [ "$(python3 -c 'import json,sys; c=json.load(open(sys.argv[1])); s=(c.get("mcp") or {}).get("servers") or {}; v=s.get("MiniMax",{}).get("disabled"); print("是" if v is True else "否" if "MiniMax" in s else "无此项")' "$oc/opencode.json" 2>/dev/null)" = 是 ]; then
    ok "opencode.json 里 mcp.servers.MiniMax.disabled 是布尔 true：目标机上不放 minimax-api-key，opencode 也不会去起它"
  else
    bad "opencode.json 里 MiniMax 不是停用状态（模板里明写了 disabled: false？）：那样的话目标机上不放 minimax-api-key 就会每个会话都试着起它，6.3 的「可以不放」、verify.sh 的例外和 B-5 的说明也都不再成立，要一起改"
  fi
  if [ "$(stat -c %a "$oc/secrets" 2>/dev/null)" = 700 ] && [ -z "$(ls -A "$oc/secrets" 2>/dev/null)" ]; then
    ok "secrets/ 目录权限 700，里面是空的"
  else
    bad "secrets/ 应为 700 且为空：实际权限 $(stat -c %a "$oc/secrets" 2>/dev/null || echo 无)，$(ls -A "$oc/secrets" 2>/dev/null | wc -l) 个条目"
  fi
  for f in AGENTS.md cli.json README.md; do cmp -s "$HERE/payload/opencode/$f" "$oc/$f" || { differ=1; bad "~/.config/opencode/$f 和交接包不一致"; }; done
  diff -rq "$HERE/payload/opencode/plugins" "$oc/plugins" >/dev/null 2>&1 || { differ=1; bad "~/.config/opencode/plugins 和交接包不一致"; }
  if [ -d "$HERE/payload/opencode/scripts" ]; then diff -rq "$HERE/payload/opencode/scripts" "$oc/scripts" >/dev/null 2>&1 || { differ=1; bad "~/.config/opencode/scripts 和交接包不一致"; }; fi
  [ "$differ" = 0 ] && ok "~/.config/opencode 的 AGENTS.md、cli.json、README.md、plugins/、scripts/ 与交接包逐字节一致"
  if why="$(oc_git_check "$oc")"; then
    ok "~/.config/opencode 是 Git 仓库：一次初始提交、已跟踪的文件没有改动、只跟踪 .gitignore、AGENTS.md、README.md、cli.json、plugins/、scripts/；secrets/、service.json、opencode.json 被 .gitignore 排除"
  else
    bad "~/.config/opencode 的 Git 仓库不对（snapshot.sh 要它）：$why"
  fi
  n="$(ls -1 "$HERE/payload/skills" | wc -l)"
  if [ "$(ls -1 "$HOME_DIR/.agents/skills" 2>/dev/null | wc -l)" = "$n" ] && [ "$n" = "$SKILLS_COUNT" ] && diff -rq "$HERE/payload/skills" "$HOME_DIR/.agents/skills" >/dev/null 2>&1; then
    ok "~/.agents/skills：$n 个技能目录，与交接包逐字节一致，数量等于 versions.env 的 SKILLS_COUNT"
  else
    bad "技能目录不对：沙箱 $(ls -1 "$HOME_DIR/.agents/skills" 2>/dev/null | wc -l) 个，交接包 $n 个，SKILLS_COUNT=$SKILLS_COUNT；$(diff -rq "$HERE/payload/skills" "$HOME_DIR/.agents/skills" >/dev/null 2>&1 && echo 内容一致 || echo 内容不一致)"
  fi
  diff -rq "$HERE/payload/ubuntu-dev-setup" "$HOME_DIR/Dev/env/ubuntu-dev-setup" >/dev/null 2>&1 \
    && ok "~/Dev/env/ubuntu-dev-setup 与交接包逐字节一致" || bad "~/Dev/env/ubuntu-dev-setup 和交接包不一致"
  geo_bad=0; n=0
  for f in "$HERE"/payload/offline/geo/*; do
    [ -f "$f" ] || continue
    n=$((n + 1))
    cmp -s "$f" "$HOME_DIR/.local/share/io.github.clash-verge-rev.clash-verge-rev/$(basename "$f")" || { geo_bad=1; bad "geo/$(basename "$f") 没有放进 Clash 的数据目录"; }
  done
  if [ "$n" -gt 0 ] && [ "$geo_bad" = 0 ]; then ok "Clash 的 $n 个 geo 文件已放进数据目录（应用首次启动之前）"; fi
  for f in opencode.json service.json secrets; do [ -e "$SPKG/payload/opencode/$f" ] && bad "交接包里混进了 payload/opencode/$f"; done
  return 0
}

# ------------------------------------------------------------------ 汇总（S0 失败时就要用，所以定义在各节之前）
finish() {
  local mode="全部" r sc f st it d
  local n_fail="${#FAILED[@]}"
  [ "$SKIP_INSTALL" = 1 ] && mode="--skip-install"
  [ -n "$FROM" ] && mode="$mode，从 $FROM 接着做"
  [ "$REFRESH" = 1 ] && mode="$mode，换过交接包副本"
  [ "$DOCS" = 1 ] && mode="$mode，文档层（$( [ "$DOCS_ONLY" = 1 ] && echo --docs || echo --with-docs )）"
  {
    echo "# 沙箱演练结果"
    echo
    echo "时间：$(date '+%Y-%m-%d %H:%M')。模式：$mode。参照机：$(hostname)，$(lsb_release -ds 2>/dev/null)，内核 $(uname -r)，opencode v$OPENCODE_VERSION。"
    echo
    echo "S0～S6 在沙箱家目录里做（\`GSETTINGS_BACKEND=keyfile\`，\`bootstrap.sh --skip-sudo\`）；S7 对参照机只读。"
    echo "沙箱覆盖不到的见 selftest.sh 的头注释。"
    echo
    echo "失败 $n_fail 项。"
    echo
    echo "| 节 | 检查 | 结果 |"; echo "| --- | --- | --- |"
    for r in "${ROWS[@]}"; do IFS='|' read -r s n st _ <<<"$r"; printf '| %s | %s | %s |\n' "$s" "${n//|/\\|}" "$st"; done
    echo
    for sc in sandbox reference; do
      f="$LOGS/verify-$sc.log"; [ -f "$f" ] || continue
      echo "## verify.sh 的逐项状态（$( [ "$sc" = sandbox ] && echo 沙箱里 || echo 参照机上 )）"
      echo
      echo '| 状态 | 组:项 | 说明 |'; echo '| --- | --- | --- |'
      sed -nE 's/^\[(PASS|FAIL|SKIP)\] ([a-z]+):([^ ]+)( —— (.*))?$/\1|\2:\3|\5/p' "$f" | while IFS='|' read -r st it d; do
        in_list "$SENSITIVE" "$it" && d="（说明从略）"
        printf '| %s | `%s` | %s |\n' "$st" "$it" "$(printf '%s' "${d:-}" | cut -c1-150 | sed 's/|/\\|/g')"
      done
      echo
    done
  } > "$RESULT"
  echo
  log "演练结果（共 $(secs $((SECONDS - T0)))）"
  if [ "$n_fail" -eq 0 ]; then
    echo "  全部通过。明细：$RESULT"
    stop_sandbox_service
    rm -rf "$SB_ROOT"
    echo "  沙箱已删。"
  else
    printf '  失败 %d 项：\n' "$n_fail"; printf '    - %s\n' "${FAILED[@]}"
    echo "  沙箱保留在 $SB_ROOT，日志在 $SB_ROOT/logs/。明细：$RESULT"
    exit 1
  fi
}

# ===========================================================================
NO_COPY=0      # 引导失败、沙箱里没有交接包副本时置 1：S2～S6 没法做
log "S0  重新打包"; CUR=S0
mkdir -p "$SB_ROOT" "$LOGS" "$HERE/work"
if active S0; then
  if bash "$HERE/pack.sh" > "$LOGS/pack.log" 2>&1; then
    ok "pack.sh：$(grep -E '^清单里' "$LOGS/pack.log" | tr -d '\n')；$(grep -E '^压缩包' "$LOGS/pack.log" | sed 's/压缩包：.*(（/zip /')"
    . "$HERE/payload/versions.env"      # 版本表刚重新生成，读新的
    # 打出来的 zip 解压实测：执行者 A 在目标机上做的第一件事就是它。2026-12-21 之前只从目录复制过，没走过 zip
    zipf="$(sed -nE 's/^压缩包：(.*\.zip)（.*/\1/p' "$LOGS/pack.log" | head -n 1)"
    rm -rf "$SB_ROOT/zip-test"; mkdir -p "$SB_ROOT/zip-test"
    if [ -n "$zipf" ] && unzip -q "$zipf" -d "$SB_ROOT/zip-test" 2>/dev/null \
       && (cd "$SB_ROOT/zip-test/$(basename "$HERE")" && sha256sum -c MANIFEST.sha256 --quiet >/dev/null 2>&1) \
       && [ ! -e "$SB_ROOT/zip-test/$(basename "$HERE")/work" ]; then
      ok "zip 解压实测：解压出 $(find "$SB_ROOT/zip-test" -type f | wc -l) 个文件，MANIFEST.sha256 校验通过，没带 work/"
    else bad "zip 解压后 MANIFEST.sha256 校验不过，或者解压失败（${zipf:-没找到 zip}）"; fi
    rm -rf "$SB_ROOT/zip-test"
  else
    sed 's/^/    /' "$LOGS/pack.log" | tail -n 25; bad "pack.sh 失败"
    finish; exit 1
  fi
else
  note "沿用上一轮的打包结果（--from）"
fi
check_versions_env

if [ -z "$FROM" ]; then
  note "沙箱：$SB_ROOT（内存盘）"
else
  [ -d "$SPKG/payload" ] || die "--from 需要上一轮留下的沙箱，但 $SPKG 里没有交接包副本。不带 --from 重新开始"
  note "沿用沙箱 $SB_ROOT，从 $FROM 接着做"
fi
GUARD_BEFORE="$LOGS/guard-before.txt"; guard_snapshot > "$GUARD_BEFORE"

# ------------------------------------------------------------------ S1
if active S1; then
  log "S1  引导（bootstrap.sh --skip-sudo）：离线包装进沙箱，配置与技能落地"; CUR=S1
  if [ -z "$FROM" ]; then seed; else [ "$REFRESH" = 1 ] && rm -rf "$SPKG"; fi
  # 源模拟成移动硬盘上的样子：按设计文档 3.5 摆在 thinkbook-bundle/handoff/<包名>/ 下，并且像 NTFS/exFAT 那样不带可执行位
  # （所有文件 644、目录 755）。2026-12-21 之前源一直是参照机的目录（ext4，权限位是真的），bootstrap.sh 会把
  # ime-voice/install.sh 这类脚本的可执行位弄丢这件事就一直没暴露（第 6 步对着脚本核出来，现在它按 exec-bits.txt 补回）
  NAME="$(basename "$HERE")"
  DISK="$SB_ROOT/disk/thinkbook-bundle"
  rm -rf "$SB_ROOT/disk"; mkdir -p "$DISK/handoff"
  (cd "$(dirname "$HERE")" && tar --exclude="$NAME/work" --exclude="$NAME/work/*" -cf - "$NAME") | tar -xf - -C "$DISK/handoff"
  rm -rf "$DISK/handoff/$NAME/work"
  find "$DISK" -type d -exec chmod 755 {} +; find "$DISK" -type f -exec chmod 644 {} +
  note "源按移动硬盘模拟：$DISK/handoff/$NAME（$(du -sh "$DISK" | cut -f1)，带执行位的文件 $(find "$DISK" -type f -perm -u+x | wc -l) 个）"
  t="$SECONDS"
  if sb bash "$DISK/handoff/$NAME/scripts/bootstrap.sh" --skip-sudo > "$LOGS/bootstrap-1.log" 2>&1; then
    ok "bootstrap.sh --skip-sudo 第一遍（$(secs $((SECONDS - t)))）"
  else
    bad "bootstrap.sh --skip-sudo 第一遍失败（退出码 $?）"; grep -vE '^\s*$' "$LOGS/bootstrap-1.log" | tail -n 15 | cut -c1-200 | sed 's/^/    /'
    NO_COPY=1
  fi
  if [ "$NO_COPY" = 1 ]; then
    note "引导失败，沙箱里没有可用的交接包副本：S1 其余检查和 S2～S6 没做"
  else
  if [ -f "$SPKG/MANIFEST.sha256" ] && (cd "$SPKG" && sha256sum -c MANIFEST.sha256 --quiet >/dev/null 2>&1); then
    ok "交接包已复制到沙箱家目录，副本的 MANIFEST.sha256 校验通过"
  else
    bad "沙箱里的交接包副本缺失或校验不过"
  fi
  [ ! -e "$SPKG/work/build-notes.md" ] && ok "副本里没有带上 work/（上一台机器的工作目录）" || bad "副本里带上了 work/"
  [ "$(sb node --version 2>/dev/null)" = "v$NODE_VERSION" ] && ok "Node v$NODE_VERSION 从离线包解压后能运行" || bad "沙箱里的 node 跑不起来或版本不对（期望 v$NODE_VERSION）"
  if [ "$(readlink "$HOME_DIR/.local/bin/node")" = "../lib/nodejs/node-v${NODE_VERSION}-linux-x64/bin/node" ]; then
    ok "原有的 node 链接（指向 /usr/bin/node）被换成本脚本管理的相对链接"
  else
    bad "~/.local/bin/node 的链接不对：$(readlink "$HOME_DIR/.local/bin/node" 2>&1)"
  fi
  check_opencode_landed
  # npm 的源：bootstrap.sh 只在没有 ~/.npmrc 时写一行（600，和参照机的一样）。参照机走 npmmirror 靠的就是这个文件，它不随包走
  if [ "$(stat -c %a "$HOME_DIR/.npmrc" 2>/dev/null)" = 600 ] && [ "$(cat "$HOME_DIR/.npmrc" 2>/dev/null)" = "registry=https://registry.npmmirror.com" ] \
     && [ "$(grep -c '' "$HOME_DIR/.npmrc")" = 1 ]; then
    ok "~/.npmrc：新写的，权限 600，只有一行 registry=https://registry.npmmirror.com（沙箱原来没有这个文件）"
  else
    bad "~/.npmrc 不对：权限 $(stat -c %a "$HOME_DIR/.npmrc" 2>/dev/null || echo 无)，$(grep -c '' "$HOME_DIR/.npmrc" 2>/dev/null || echo 0) 行，内容是「$(head -c 80 "$HOME_DIR/.npmrc" 2>/dev/null)」"
  fi
  [ -e "$SPKG/work/bootstrap.done" ] && bad "--skip-sudo 模式下不该写 work/bootstrap.done" || ok "--skip-sudo 模式下没有写 bootstrap.done（引导在目标机上还没做完的部分留了凭据）"
  # 可执行位：源上（模拟的移动硬盘）一个都没有，落地后带执行位的文件必须和参照机的清单（payload/exec-bits.txt）逐个相同。
  # 少了，./install.sh、pkexec 的 root-helper.sh、snapshot.sh 在目标机上就跑不起来；多了，说明是笼统地 chmod 过
  exec_list="$(sed -e 's|^ubuntu-dev-setup/|Dev/env/ubuntu-dev-setup/|' -e 's|^skills/|.agents/skills/|' -e 's|^opencode/|.config/opencode/|' "$SPKG/payload/exec-bits.txt" | LC_ALL=C sort)"
  exec_have="$(cd "$HOME_DIR" && find .config/opencode .agents/skills Dev/env/ubuntu-dev-setup -type f -perm -u+x 2>/dev/null | sed 's|^\./||' | LC_ALL=C sort)"
  if [ -f "$SPKG/payload/exec-bits.txt" ] && [ -n "$exec_list" ] && [ -z "$(diff <(printf '%s\n' "$exec_list") <(printf '%s\n' "$exec_have"))" ]; then
    ok "可执行位：落地后带执行位的文件和清单逐个相同（$(printf '%s\n' "$exec_list" | wc -l) 个；源上一个都没有，是 bootstrap.sh 按 exec-bits.txt 补回的）"
  else
    bad "可执行位和清单对不上。只在清单里：$(comm -23 <(printf '%s\n' "$exec_list") <(printf '%s\n' "$exec_have") | head -n 4 | tr '\n' ' ')；只在落地结果里：$(comm -13 <(printf '%s\n' "$exec_list") <(printf '%s\n' "$exec_have") | head -n 4 | tr '\n' ' ')"
  fi
  # 目录只查「其他用户可写」：组可写的目录（775）是参照机上 umask 002 的常态，mkdir 出来就是那样，不是从移动硬盘带回来的
  writable="$(cd "$HOME_DIR" && find .config/opencode .agents/skills Dev/env/ubuntu-dev-setup \( -type f \( -perm -g+w -o -perm -o+w \) -o -type d -perm -o+w \) 2>/dev/null | head -n 5 | tr '\n' ' ')"
  [ -z "$writable" ] && ok "落地的东西里没有人人可写的，文件也没有组可写的（按移动硬盘模拟的源可能带着人人可写的权限位）" || bad "落地的东西里有组可写的文件，或人人可写的文件、目录：$writable"
  # 交接包副本自己：文件一律不带执行位（脚本都用 bash 调），也没有人人可写的
  pkg_bad="$(find "$SPKG" \( -type f \( -perm -u+x -o -perm -o+w \) -o -type d -perm -o+w \) 2>/dev/null | sed "s#^$SPKG/##" | head -n 5 | tr '\n' ' ')"
  [ -z "$pkg_bad" ] && ok "交接包副本里的文件都不带执行位、没有人人可写的（不依赖硬盘上的权限位和 umask）" || bad "交接包副本里有带执行位或人人可写的：$pkg_bad"

  # 幂等：再跑一遍。交接包不重新复制，已放好的东西不重复放，也不报「已有内容不同的文件」。
  # 重跑前把 ~/.npmrc 换成「用户自己的」：源不是 npmmirror、多一行注释、权限 644。bootstrap.sh 对已有的这个文件必须一个字不动、不重写，
  # 也不能把它的内容打进日志（npm 允许往这个文件里写鉴权令牌）
  printf 'registry=https://registry.npmjs.org/\n# 我自己的设置\n' > "$HOME_DIR/.npmrc"; chmod 644 "$HOME_DIR/.npmrc"
  npmrc_stat0="$(stat -c '%a %y' "$HOME_DIR/.npmrc")"
  before="$(manifest_ex "$HOME_DIR" | sha256sum | cut -c1-16)"
  if sb bash "$DISK/handoff/$NAME/scripts/bootstrap.sh" --skip-sudo > "$LOGS/bootstrap-2.log" 2>&1 \
     && grep -q '不重新复制' "$LOGS/bootstrap-2.log" && ! grep -q '已经有内容不同的文件' "$LOGS/bootstrap-2.log"; then
    ok "bootstrap.sh 重跑：成功，交接包不重新复制，已放好的东西不报差异"
  else
    bad "bootstrap.sh 重跑后有问题（退出码非 0、重复复制，或报了差异）"; grep -E '不重新复制|已有|没有覆盖' "$LOGS/bootstrap-2.log" | head -n 6 | cut -c1-200 | sed 's/^/    /'
  fi
  after="$(manifest_ex "$HOME_DIR" | sha256sum | cut -c1-16)"
  [ "$before" = "$after" ] && ok "重跑之后沙箱家目录逐字节不变（除日志和 opencode 自己的缓存）" || bad "重跑 bootstrap.sh 会改变家目录"
  if cmp -s <(printf 'registry=https://registry.npmjs.org/\n# 我自己的设置\n') "$HOME_DIR/.npmrc" && [ "$(stat -c '%a %y' "$HOME_DIR/.npmrc")" = "$npmrc_stat0" ] \
     && grep -q '~/.npmrc 已存在但没写 npmmirror 的源，不动' "$LOGS/bootstrap-2.log" && ! grep -q 'npmjs.org\|我自己的设置' "$LOGS/bootstrap-2.log"; then
    ok "重跑时已有的 ~/.npmrc 一个字没动（内容、权限、修改时间都不变），日志里只说「已存在…不动」，没有显示它的内容"
  else
    bad "重跑时动了已有的 ~/.npmrc，或者把它的内容打进了日志：$(cmp -s <(printf 'registry=https://registry.npmjs.org/\n# 我自己的设置\n') "$HOME_DIR/.npmrc" && echo '内容相同' || echo '内容变了')；$(stat -c '%a %y' "$HOME_DIR/.npmrc")；日志里 $(grep -c 'npmjs.org\|我自己的设置' "$LOGS/bootstrap-2.log") 行带着它的内容"
  fi
  if [ -z "$(service_pids_of "$HOME_DIR")" ]; then ok "沙箱里没有留下 opencode 后台服务进程"; else bad "沙箱里留下了 opencode 后台服务进程：$(service_pids_of "$HOME_DIR" | tr '\n' ' ')（会占住 49374 端口）"; fi
  fi
else
  note "沿用上一轮的引导结果（--from）"
fi
[ -f "$SPKG/scripts/verify.sh" ] || NO_COPY=1

# ------------------------------------------------------------------ S2
if active S2 && [ "$NO_COPY" = 0 ]; then
  log "S2  配置落地（apply-config.sh）：备份、幂等、不覆盖有差异的用户文件、GNOME 设置"; CUR=S2
  run_apply() { sb bash "$SPKG/scripts/apply-config.sh" "$@"; }
  SKEL_N="$(grep -c '' /etc/skel/.bashrc)"; missing=0
  if [ ! -d "$BK" ]; then
    # 1) 先只备份
    if run_apply --backup-only > "$LOGS/apply-0.log" 2>&1; then ok "apply-config.sh --backup-only"; else bad "apply-config.sh --backup-only 失败"; tail -n 8 "$LOGS/apply-0.log" | sed 's/^/    /'; fi
    [ "$(stat -c %a "$BK" 2>/dev/null)" = 700 ] && ok "备份目录 ~/.setup-backup 权限 700" || bad "备份目录权限是 $(stat -c %a "$BK" 2>/dev/null || echo 无)，应为 700"
    if cmp -s "$BK/.bashrc" /etc/skel/.bashrc && cmp -s "$BK/.tmux.conf" "$HOME_DIR/.tmux.conf" && cmp -s "$BK/.profile" /etc/skel/.profile; then
      ok "备份里有落地之前的 .bashrc、.profile、.tmux.conf（原样）"
    else
      bad "备份里的 .bashrc / .profile / .tmux.conf 不对"
    fi
    if [ "$(cat "$BK/config/nvim/init.lua" 2>/dev/null)" = "$(cat "$HOME_DIR/.config/nvim/init.lua")" ] && [ -f "$BK/config/nvim/lua/old.lua" ]; then
      ok "备份里有落地之前的 Neovim 配置（含 old.lua）"
    else
      bad "备份里没有完整的旧 Neovim 配置"
    fi
    [ ! -e "$BK/config/ghostty" ] && ok "落地之前没有的 Ghostty 配置，备份里自然也没有（回滚时该删掉落地的文件）" || bad "备份里不该有 Ghostty 配置"
    # 备份发生在引导段之后：node 的链接那时已经被引导段换成了它自己管理的那个，备份记下的是换过之后的
    if cmp -s "$BK/local-bin/uv" "$HOME_DIR/.local/bin/uv" && grep -q "^node -> ../lib/nodejs/node-v${NODE_VERSION}-linux-x64/bin/node\$" "$BK/local-bin-symlinks.txt"; then
      ok "备份记下了 ~/.local/bin 里原有的 uv（普通文件，留了底）和 node（链接，记了目标；此时已是引导段换过的那个）"
    else
      bad "备份没有记下 uv 或 node 的链接：$(cat "$BK/local-bin-symlinks.txt" 2>/dev/null | tr '\n' ';')"
    fi
    for n in my-own-tool node uv opencode; do grep -qxF "$n" "$BK/local-bin-before.txt" || { missing=1; bad "local-bin-before.txt 里缺 $n"; }; done
    [ "$missing" = 0 ] && ok "local-bin-before.txt 记下了 ~/.local/bin 原有的条目（含引导段刚放的 opencode）"
    if [ -f "$BK/before/ROOT.txt" ] && [ -f "$BK/before/.local_lib.txt" ] && grep -qx 'thinkbook-native-linux' "$BK/before/ROOT.txt" && grep -qx 'nodejs' "$BK/before/.local_lib.txt"; then
      ok "备份记下了各关键目录在备份那一刻的条目清单（引导段放的东西已在其中）"
    else
      bad "before/ 清单不全"
    fi
    n="$(find "$BK/gsettings" -type f 2>/dev/null | wc -l)"
    [ "$n" = "$(gnome_keys_n)" ] && ok "备份记下了 $n 个 GNOME 键的原值" || bad "备份里的 GNOME 原值有 $n 个，交接包登记的是 $(gnome_keys_n) 个"
    if gnome_matches; then
      bad "还没落地，GNOME 设置就已经和参照机一样了（沙箱的 keyfile 后端没隔离好，或系统默认值变了）"
    else
      ok "还没落地：和参照机不一样的 GNOME 键有${G_BAD# }（沙箱用的是独立的值，落地和回滚都观察得到）"
    fi
    # 回滚的比对基线：备份这一刻的家目录（引导段已做完，配置还没落地）
    manifest_ex "$HOME_DIR" > "$LOGS/pre-apply-manifest.txt"
  else
    note "备份目录已存在（沿用沙箱），基线沿用上一轮的"
    [ -s "$LOGS/pre-apply-manifest.txt" ] || die "沿用的沙箱里没有 pre-apply-manifest.txt，回滚没法比对。不带 --from 重新开始，或 --from S2 之前"
  fi

  # 2) 落地两遍
  if run_apply > "$LOGS/apply-1.log" 2>&1 && run_apply > "$LOGS/apply-2.log" 2>&1; then ok "apply-config.sh 连跑两遍"
  else bad "apply-config.sh 运行失败"; tail -n 8 "$LOGS"/apply-[12].log | cut -c1-200 | sed 's/^/    /'; fi
  grep -qE '^  - .*/\.tmux\.conf$' "$LOGS/apply-1.log" && ok "用户自己的 .tmux.conf 被保留，并列进「和参照机不一样、没有覆盖」的清单" || bad ".tmux.conf 没有被保留，或没有列出来"
  if grep -qE '^  - .*(ghostty/config|fonts\.conf|ubuntu-xdg-terminals\.list)' "$LOGS/apply-1.log"; then bad "没有预置过的文件也被列成了差异"; else ok "没有预置过的文件（Ghostty、字体、默认终端）直接放入，不列为差异"; fi

  # 3) 和参照机不同的用户文件不覆盖：拿 Ghostty 配置试一次，试完换回落地的那份
  cp "$HOME_DIR/.config/ghostty/config" "$LOGS/ghostty.landed"
  printf 'font-size = 13\n' > "$HOME_DIR/.config/ghostty/config"
  if run_apply > "$LOGS/apply-differ.log" 2>&1 && grep -q '没有覆盖' "$LOGS/apply-differ.log" \
     && [ "$(cat "$HOME_DIR/.config/ghostty/config")" = "font-size = 13" ] && grep -qE '^  - .*ghostty/config' "$LOGS/apply-differ.log"; then
    ok "已存在且和参照机不同的用户文件（拿 Ghostty 配置试）：没有覆盖，内容原样，结尾列出来等确认"
  else
    bad "和参照机不同的用户文件没有被正确保留"; tail -n 6 "$LOGS/apply-differ.log" | cut -c1-200 | sed 's/^/    /'
  fi
  cp "$LOGS/ghostty.landed" "$HOME_DIR/.config/ghostty/config"

  # 4) 幂等
  run_apply > /dev/null 2>&1; third="$(manifest_ex "$HOME_DIR" | sha256sum | cut -c1-16)"
  run_apply > /dev/null 2>&1; fourth="$(manifest_ex "$HOME_DIR" | sha256sum | cut -c1-16)"
  [ "$third" = "$fourth" ] && ok "再跑两遍之后，家目录逐字节不变（幂等）" || bad "重跑 apply-config.sh 会改变家目录"

  # 5) 落地的内容
  cmp -s /etc/skel/.bashrc <(head -n "$SKEL_N" "$HOME_DIR/.bashrc") && ok "原 .bashrc 的内容原样保留在受管区块之前" || bad "原 .bashrc 的内容被改动"
  for pair in "desktop-align:bashrc bashrc-managed.sh" "thinkbook:bashrc-extras bashrc-extras.sh"; do
    name="${pair% *}"; file="${pair#* }"
    got="$(sed -n "/^# >>> $name >>>\$/,/^# <<< $name <<<\$/p" "$HOME_DIR/.bashrc")"
    [ "$name" = thinkbook:bashrc-extras ] && got="$(printf '%s\n' "$got" | sed '1d;$d')"     # 这个 payload 文件不带首尾标记
    if [ -n "$got" ] && [ "$got" = "$(cat "$HERE/payload/$file")" ]; then :; else bad "受管区块 $name 与交接包不一致"; fi
  done
  ok "两个受管区块（desktop-align:bashrc、thinkbook:bashrc-extras）与交接包逐字节比对过（不一致的话上面另有失败项）"
  sb bash -n "$HOME_DIR/.bashrc" && ok ".bashrc 语法正确" || bad ".bashrc 语法错误"
  [ "$(head -n 1 "$HOME_DIR/.tmux.conf")" = "# 我自己的 tmux 配置" ] && ok ".tmux.conf 还是用户自己的" || bad ".tmux.conf 被覆盖了"
  compare_nvim_config "$HOME_DIR"
  [ -z "$differ" ] && ok "Neovim 配置被换成交接包里的：$same 个文件逐字节一致" || bad "Neovim 配置没有全部就位：$differ"
  if [ -f "$HOME_DIR/.config/nvim/lua/old.lua" ] && [ ! -e "$HOME_DIR/.config/nvim/lua/config/local.lua" ]; then
    ok "交接包里没有的 old.lua 被保留，WSL 用的 local.lua 没有带入"
  else
    bad "nvim 配置里的 old.lua / local.lua 不对"
  fi
  missing=0
  for pair in "ghostty-config ghostty/config" "ubuntu-xdg-terminals.list ubuntu-xdg-terminals.list" "fontconfig-fonts.conf fontconfig/fonts.conf"; do
    cmp -s "$HERE/payload/${pair% *}" "$HOME_DIR/.config/${pair#* }" || { missing=1; bad ".config/${pair#* } 和参照机的不一致"; }
  done
  [ "$missing" = 0 ] && ok "Ghostty 配置、默认终端、字体回退规则与参照机逐字节一致"
  if gnome_matches; then ok "GNOME 设置：$(gnome_keys_n) 个键在另一个进程里读出来都和参照机登记的值一致（落到了持久的地方）"
  else bad "GNOME 设置落地后不一致的键：${G_BAD# }"; fi
  if grep -q '跳过：没有图形会话' "$LOGS/apply-1.log"; then bad "apply-config.sh 把 GNOME 设置跳过了"; else ok "apply-config.sh 做了 GNOME 设置（没有被「没有 D-Bus」跳过）"; fi
  n_diff=0
  while IFS='|' read -r schema key value; do
    case "$schema" in '#'*) continue ;; esac
    [ "$(cat "$BK/gsettings/$schema/$key")" != "$value" ] && n_diff=$((n_diff + 1))
  done < "$HERE/payload/gsettings.txt"
  [ "$n_diff" -ge 6 ] && ok "其中 $n_diff 个键的原值和参照机的值不同：回滚有东西可恢复" || bad "原值和参照机相同的键太多（只有 $n_diff 个不同），回滚测试说明不了问题"
elif active S2; then
  note "沙箱里没有交接包副本，S2 没做（先看 S1 的失败）"
else
  note "沿用上一轮的配置落地结果（--from）"
fi

# ------------------------------------------------------------------ S3
if active S3 && [ "$NO_COPY" = 0 ]; then
  CUR=S3
  if [ "$SKIP_INSTALL" = 1 ]; then
    log "S3  用户层安装：--skip-install，跳过"
  else
    log "S3  用户层安装（install-user.sh）：联网，装进沙箱的家目录"
    t="$SECONDS"
    if sb timeout 3600 bash "$SPKG/scripts/install-user.sh" > "$LOGS/install-user.log" 2>&1; then
      ok "install-user.sh（$(secs $((SECONDS - t)))）"
    else
      bad "install-user.sh 失败（$(secs $((SECONDS - t)))）"
    fi
    grep -E '^\s+\[(通过|失败)\]' "$LOGS/install-user.log" | sed 's/^/    /'
    grep -E '^  .*(期望|缺少)' "$LOGS/install-user.log" | head -n 8 | cut -c1-180 | sed 's/^/    /'
    missing=0
    for bin in uv uvx ruff stylua shfmt marksman taplo typescript-language-server basedpyright-langserver yaml-language-server \
               bash-language-server vscode-html-language-server vscode-css-language-server vscode-json-language-server prettier tsc fd bat; do
      [ -x "$HOME_DIR/.local/bin/$bin" ] || { missing=1; bad "沙箱里没有装上 $bin"; }
    done
    [ "$missing" = 0 ] && ok "~/.local/bin 里该有的 18 个条目都在（uv、uvx、5 个格式化器、9 个语言服务器和 npm 的入口、fd、bat）"
    [ -x "$HOME_DIR/.local/go/bin/go" ] && ok "Go 工具链在 ~/.local/go" || bad "~/.local/go 里没有 go"
    [ -x "$HOME_DIR/go/bin/gopls" ] && ok "gopls 在 ~/go/bin" || bad "~/go/bin 里没有 gopls"
    if [ "$(readlink "$HOME_DIR/.local/bin/fd" 2>/dev/null)" = /usr/bin/fdfind ] && [ "$(readlink "$HOME_DIR/.local/bin/bat" 2>/dev/null)" = /usr/bin/batcat ]; then
      ok "fd、bat 链接到系统的 fdfind、batcat"
    else
      bad "fd / bat 的链接不对"
    fi
    missing=0
    [ "$(sb "$HOME_DIR/.local/bin/uv" --version 2>/dev/null | awk '{ print $1, $2 }')" = "uv $UV_VERSION" ] || { missing=1; bad "沙箱里的 uv 版本不对"; }
    [ "$(sb "$HOME_DIR/.local/go/bin/go" version 2>/dev/null)" = "go version go$GO_VERSION linux/amd64" ] || { missing=1; bad "沙箱里的 Go 版本不对"; }
    [ "$(sb "$HOME_DIR/go/bin/gopls" version 2>/dev/null)" = "golang.org/x/tools/gopls v$GOPLS_VERSION" ] || { missing=1; bad "沙箱里的 gopls 版本不对"; }
    for bin in ruff:"ruff $RUFF_VERSION" stylua:"stylua $STYLUA_VERSION" shfmt:"v$SHFMT_VERSION" taplo:"taplo $TAPLO_VERSION" marksman:"$MARKSMAN_VERSION"; do
      got="$(sb "$HOME_DIR/.local/bin/${bin%%:*}" --version 2>/dev/null | head -n 1)"
      [ "$got" = "${bin#*:}" ] || { missing=1; bad "${bin%%:*} 的版本不对：期望「${bin#*:}」，实际「$got」"; }
    done
    # shellcheck disable=SC2086
    for pkg in $NPM_PKGS; do
      ver="${pkg##*@}"; name="${pkg%@"$ver"}"       # 带作用域的包名，版本号在最后一个 @ 之后
      got="$(python3 -c 'import json,sys
try: print(json.load(open(sys.argv[1]))["version"])
except Exception: pass' "$HOME_DIR/.local/lib/node_modules/$name/package.json" 2>/dev/null)"
      [ "$got" = "$ver" ] || { missing=1; bad "npm:$name 的版本不对：期望 $ver，实际「${got:-没装上}」"; }
    done
    [ "$missing" = 0 ] && ok "uv、Go、gopls、ruff、stylua、shfmt、marksman、taplo 和 $(wc -w <<<"$NPM_PKGS") 个 npm 包的版本都与 versions.env 一致"
    # 给回滚留的记录
    if [ "$(cat "$BK/stash/.local/bin/uv" 2>/dev/null)" = "$(printf '#!/bin/sh\necho old uv 0.1\n')" ] && grep -qxF '.local/bin/uv' "$BK/stash.list" 2>/dev/null; then
      ok "被替换掉的旧 uv 在被覆盖之前留了一份底（stash）"
    else
      bad "stash 里没有落地之前的 uv"
    fi
    n="$(find "$BK/stash" -type f 2>/dev/null | wc -l)"
    [ "$n" = 1 ] && ok "stash 里只有这一个文件：预置的旧环境里只有它会被替换" || bad "stash 里有 $n 个文件，应为 1 个"
    missing=0
    for n in my-own-tool node uv npm npx opencode; do grep -qxF "$n" "$BK/bin-created.txt" 2>/dev/null && { missing=1; bad "bin-created.txt 把 $n 记成了这次新建的（它落地之前就有，或是引导段放的）"; }; done
    for n in ruff stylua uvx typescript-language-server fd bat; do grep -qxF "$n" "$BK/bin-created.txt" 2>/dev/null || { missing=1; bad "bin-created.txt 里缺 $n"; }; done
    [ "$missing" = 0 ] && ok "bin-created.txt：$(grep -c '' "$BK/bin-created.txt" 2>/dev/null) 条新建记录，只记了这次装的"
    missing=0
    for p in ".local/go" "go" ".local/lib/node_modules/basedpyright" ".local/share/uv/tools/ruff"; do grep -qxF "$HOME_DIR/$p" "$BK/installed-paths.txt" 2>/dev/null || { missing=1; bad "installed-paths.txt 里缺 ~/$p"; }; done
    [ "$missing" = 0 ] && ok "installed-paths.txt：$(grep -c '' "$BK/installed-paths.txt") 条安装记录"
    [ "$("$HOME_DIR/.local/bin/my-own-tool" | tr -d '\n')" = "my-own-tool" ] && ok "与这次无关的 my-own-tool 还在、还能跑" || bad "my-own-tool 被动了"
    note "沙箱家目录现在 $(du -sh "$HOME_DIR" 2>/dev/null | cut -f1)"
  fi
fi

# ------------------------------------------------------------------ S4
if active S4 && [ "$NO_COPY" = 0 ]; then
  CUR=S4
  if [ "$SKIP_INSTALL" = 1 ]; then
    log "S4  Neovim 首次引导：--skip-install，跳过"
  else
    log "S4  Neovim 首次引导（bootstrap-nvim.sh）+ 端到端检查（用沙箱里的 Neovim 和配置）"
    t="$SECONDS"
    if sb bash "$SPKG/scripts/bootstrap-nvim.sh" > "$LOGS/bootstrap-nvim-1.log" 2>&1; then
      ok "bootstrap-nvim.sh（全新环境，$(secs $((SECONDS - t)))）"
    else
      bad "bootstrap-nvim.sh 失败"; grep -avE '^\[[a-z0-9.-]+(\.nvim)?\] ' "$LOGS/bootstrap-nvim-1.log" | sed 's/\x1b\[[0-9;]*m//g' | tail -n 8 | cut -c1-170 | sed 's/^/    /'
    fi
    grep -ao 'BOOTSTRAP [A-Z]*: [^（]*' "$LOGS/bootstrap-nvim-1.log" | tail -n 1 | sed 's/^/    /'
    want_parsers="$(expected_parsers)"; n="$(have_parsers)"
    [ "$n" = "$want_parsers" ] && ok "语法解析器 $n 个，和配置要求的 $want_parsers 个一样多" || bad "语法解析器只有 $n 个，配置要求 $want_parsers 个"
    [ "$(git -C "$HOME_DIR/.local/share/nvim/lazy/lazy.nvim" rev-parse HEAD)" = "$(lazy_commit)" ] && ok "lazy.nvim 在参照机的提交上" || bad "lazy.nvim 的提交和参照机不一样"
    compare_nvim_config "$HOME_DIR"
    [ -z "$differ" ] && ok "引导之后，沙箱里的 Neovim 配置 $same 个文件仍与交接包逐字节一致" || bad "引导改动了配置：$differ"
    if sb env NVIM_CHECKS_SCRIPT="$SPKG/scripts/nvim-checks.lua" NVIM_CHECKS_WORK="$SB/nvim-checks-work" NVIM_CHECKS_REPORT="$SB/nvim-checks.txt" \
          timeout 330 nvim --headless -i NONE -c "lua dofile(os.getenv('NVIM_CHECKS_SCRIPT'))" > "$LOGS/nvim-checks.log" 2>&1 \
       && grep -q '^SUMMARY passed=[0-9]* failed=0$' "$SB/nvim-checks.txt" 2>/dev/null; then
      ok "端到端检查：$(grep '^SUMMARY' "$SB/nvim-checks.txt")"
    else
      bad "端到端检查没有全部通过"; grep -hE '^FAIL|^SUMMARY|E[0-9]{3}' "$SB/nvim-checks.txt" "$LOGS/nvim-checks.log" 2>/dev/null | sed 's/^[^:]*://' | cut -c1-160 | head -n 6 | sed 's/^/    /'
    fi
    if sb timeout 150 python3 "$SPKG/scripts/nvim-pty-completion.py" > "$LOGS/nvim-pty.log" 2>&1 && grep -q '^PASS' "$LOGS/nvim-pty.log"; then
      ok "补全的伪终端测试：$(grep '^PASS' "$LOGS/nvim-pty.log" | cut -c1-120)"
    else
      bad "补全的伪终端测试失败：$(grep -v '^$' "$LOGS/nvim-pty.log" | tail -n 1 | cut -c1-160)"
    fi
    # 幂等：再跑一遍引导，应该很快结束，状态不变
    state() { manifest_ex "$HOME_DIR/.config/nvim" | sha256sum | cut -c1-16; }
    before="$(state) $(git -C "$HOME_DIR/.local/share/nvim/lazy/lazy.nvim" rev-parse HEAD) $(have_parsers)"
    if sb bash "$SPKG/scripts/bootstrap-nvim.sh" > "$LOGS/bootstrap-nvim-2.log" 2>&1 \
       && [ "$before" = "$(state) $(git -C "$HOME_DIR/.local/share/nvim/lazy/lazy.nvim" rev-parse HEAD) $(have_parsers)" ]; then
      ok "bootstrap-nvim.sh 重跑：成功，配置、lazy.nvim 的提交、解析器数量都没变"
    else
      bad "bootstrap-nvim.sh 重跑后状态变了，或者失败了"
    fi
  fi
fi

# ------------------------------------------------------------------ S5
if active S5 && [ "$NO_COPY" = 0 ]; then
  CUR=S5
  if [ "$SKIP_INSTALL" = 1 ]; then VFLAG=--quick; log "S5  验收（verify.sh --quick，在沙箱里跑）"; else VFLAG=""; log "S5  验收（verify.sh 全量，在沙箱里跑）"; fi
  # verify.sh 里 opencode:mcp 的判定（mcp_judge）先拿构造的日志单独验。目标机上不放 MiniMax 的 Key 时，verify-mcp-secrets.sh 报的是
  # 「引用的文件不存在」两行加一行汇总（2026-12-21 实测）；MiniMax 已停用时这三行要放行，别的情况照旧算没通过
  if load_mcp_judge; then
    MJ="$LOGS/mcp-judge"; mkdir -p "$MJ"; mjc=0; mjf=0
    printf '{"mcp":{"servers":{"MiniMax":{"disabled":true}}}}\n' > "$MJ/off.json"
    printf '{"mcp":{"servers":{"MiniMax":{}}}}\n' > "$MJ/on.json"
    mkj() { # mkj <secrets 目录> [多出来的一行 FAIL] <名字>
      { printf '  FAIL providers.minimax-cn.settings.apiKey 引用的文件不存在：%s/minimax-api-key\n' "$1"
        printf '  FAIL mcp.servers.MiniMax.environment.MINIMAX_API_KEY 引用的文件不存在：%s/minimax-api-key\n' "$1"
        [ -z "${2:-}" ] || printf '  FAIL %s\n' "$2"
        printf '  FAIL 存在明文密钥或失效引用\nFAIL: 1    WARN: 1\n'; } > "$MJ/$3.log"
    }
    mj() { # mj <说明> <日志> <配置> <期望退出码> [输出里应有的字样]
      local out rc
      out="$(mcp_judge "$MJ/$2" "$MJ/$3" 2>&1)"; rc=$?
      if [ "$rc" = "$4" ] && { [ -z "${5:-}" ] || printf '%s' "$out" | grep -q "$5"; }; then mjc=$((mjc + 1))
      else mjf=$((mjf + 1)); bad "mcp_judge：$1 → 退出码 $rc（期望 $4），输出「$(printf '%s' "$out" | cut -c1-100)」"; fi
    }
    MS=/home/u/.config/opencode/secrets
    mkj "$MS" "" t1; mj "MiniMax 停用、Key 没放（目标机的样子）" t1.log off.json 0 "MiniMax 已停用"
    mj "同样三行，MiniMax 没停用" t1.log on.json 1 "MINIMAX_API_KEY"
    mkj "$MS" "providers.zhipuai-coding-plan.settings.apiKey 引用的文件不存在：$MS/zhipuai-api-key" t3
    mj "MiniMax 停用，模型的 Key 也没放" t3.log off.json 1 "zhipuai"
    mkj "$MS" "存在连接失败的 MCP 服务器" t5; mj "MiniMax 停用，MCP 有连接失败" t5.log off.json 1 "存在连接失败"
    sed 's/引用的文件不存在/引用的文件为空/' "$MJ/t1.log" > "$MJ/t4.log"; mj "MiniMax 停用，文件在但是空的" t4.log off.json 1 "为空"
    [ "$mjf" = 0 ] && ok "verify.sh 的 opencode:mcp 判定（mcp_judge）：$mjc 种构造的情况都判对——只放行「MiniMax 已停用、它的 Key 文件不存在」；MiniMax 没停用、模型的 Key 缺失、空文件、MCP 连接失败都算没通过"
  else
    bad "从 scripts/verify.sh 里抽不出 mcp_judge 函数（opencode:mcp 的判定），没法单独验它"
  fi
  scene_log="$LOGS/verify-sandbox.log"; t="$SECONDS"
  sb timeout 2400 bash "$SPKG/scripts/verify.sh" $VFLAG > "$scene_log" 2>&1; rc=$?
  note "verify.sh 在沙箱里的退出码 $rc（有失败项就是非 0），用时 $(secs $((SECONDS - t)))"
  n="$(grep -cE 'unbound variable|command not found|syntax error' "$scene_log")"
  [ "$n" = 0 ] && ok "verify.sh 没有 bash 层面的报错" || { bad "verify.sh 有 $n 行 bash 层面的报错"; grep -nE 'unbound variable|command not found|syntax error' "$scene_log" | head -n 5 | cut -c1-180 | sed 's/^/    /'; }
  parse_verify "$scene_log"
  [ "$VBAD" = 0 ] && ok "verify.sh 的状态行格式都正确" || { bad "verify.sh 有 $VBAD 行状态行的格式不对，「组:项」解析不出来"; grep -m4 -E '^\[(PASS|FAIL|SKIP)\] [a-z]+: ' "$scene_log" | cut -c1-160 | sed 's/^/    /'; }
  [ "${#VSTAT[@]}" -gt 40 ] && ok "verify.sh 跑完了，共 ${#VSTAT[@]} 项" || bad "verify.sh 没跑完或项数太少：只有 ${#VSTAT[@]} 项"
  judge "沙箱" "$COMMON_MUST $FULL_MUST" "$SANDBOX_ALLOW_FAIL" "$SANDBOX_ALLOW_SKIP"
  stop_sandbox_service
  if [ -z "$(service_pids_of "$HOME_DIR")" ]; then ok "沙箱里的 opencode 后台服务已清理，没有残留"; else bad "沙箱里留下了 opencode 后台服务进程"; fi
  [ -s "$SPKG/work/report.md" ] && ok "验收报告已生成：work/report.md" || bad "verify.sh 没有生成 work/report.md"
fi

# ------------------------------------------------------------------ S6
if active S6 && [ "$NO_COPY" = 0 ]; then
  log "S6  回滚（rollback.sh）：试运行，再 --apply，回到备份那一刻"; CUR=S6
  m0="$(manifest_ex "$HOME_DIR" | sha256sum | cut -c1-16)"
  if sb bash "$SPKG/scripts/rollback.sh" > "$LOGS/rollback-dry.log" 2>&1 && grep -q '试运行' "$LOGS/rollback-dry.log"; then
    ok "试运行：只列不做"
  else
    bad "试运行失败"; tail -n 6 "$LOGS/rollback-dry.log" | sed 's/^/    /'
  fi
  [ "$m0" = "$(manifest_ex "$HOME_DIR" | sha256sum | cut -c1-16)" ] && ok "试运行之后家目录逐字节不变" || bad "试运行改动了家目录"
  note "试运行里将删除 $(grep -c '^\[删除\]' "$LOGS/rollback-dry.log") 个路径，恢复 $(grep -c '^\[恢复\]' "$LOGS/rollback-dry.log") 处"
  if sb bash "$SPKG/scripts/rollback.sh" --apply > "$LOGS/rollback.log" 2>&1; then
    ok "--apply 成功，没有「没完成」的动作"
  else
    bad "--apply 失败或有动作没完成"; grep -E '没完成|拒绝' "$LOGS/rollback.log" | head -n 8 | cut -c1-200 | sed 's/^/    /'
  fi
  [ "$m0" != "$(manifest_ex "$HOME_DIR" | sha256sum | cut -c1-16)" ] && ok "--apply 改动了家目录" || bad "--apply 之后家目录没有变化"

  # 回滚的契约：恢复成配置落地之前的样子。基线是 S2 备份那一刻的家目录
  manifest_ex "$HOME_DIR" > "$LOGS/post-rollback-manifest.txt"
  if diff "$LOGS/pre-apply-manifest.txt" "$LOGS/post-rollback-manifest.txt" > "$LOGS/rollback.diff"; then
    ok "回滚之后，家目录回到备份那一刻的样子（逐字节；不看演练日志、沙箱的 GNOME 设置文件、改名存档的备份目录、opencode 自己的缓存）"
  else
    grep -E "^[<>] [fl] [0-9a-f-]+ ${USER_DATA_RESIDUE}" "$LOGS/rollback.diff" > "$LOGS/rollback.diff.userdata" || true
    grep -vE "^[<>] [fl] [0-9a-f-]+ ${USER_DATA_RESIDUE}" "$LOGS/rollback.diff" | grep -E '^[<>]' > "$LOGS/rollback.diff.real" || true
    [ -s "$LOGS/rollback.diff.userdata" ] && note "回滚之后不一样的用户数据（伪终端测试里 shell 被正常使用改写的，回滚不恢复）：$(sed -E 's/^[<>] [fl] [0-9a-f-]+ //' "$LOGS/rollback.diff.userdata" | tr '\n' ' ')"
    if [ -s "$LOGS/rollback.diff.real" ]; then
      bad "回滚之后和备份那一刻不一样：$(grep -c '^<' "$LOGS/rollback.diff.real") 项丢失或被改动，$(grep -c '^>' "$LOGS/rollback.diff.real") 项多出来（明细 $LOGS/rollback.diff.real）"
      sed -E 's/^< [fl] [0-9a-f-]+ /    丢失或被改动：/; s/^< l /    丢失或被改动：/' "$LOGS/rollback.diff.real" | head -n 8 | cut -c1-170
      grep '^>' "$LOGS/rollback.diff.real" | sed -E 's/^> [fl] [0-9a-f-]+ //; s/ -> .*//' | awk -F/ '{ if (NF >= 5) print $1"/"$2"/"$3"/"$4"/"$5; else print $0 }' | sort | uniq -c | sort -rn | head -n 10 | sed 's/^/    多出来（按目录）：/'
    fi
  fi
  cmp -s "$HOME_DIR/.bashrc" /etc/skel/.bashrc && ok "原 .bashrc 回来了（两个受管区块都没了）" || bad "原 .bashrc 没有恢复"
  [ "$(cat "$HOME_DIR/.tmux.conf")" = "$(printf '# 我自己的 tmux 配置\nset -g mouse off\nset -g prefix C-a\n')" ] && ok ".tmux.conf 还是用户自己的" || bad ".tmux.conf 不对"
  if [ "$(cat "$HOME_DIR/.config/nvim/init.lua")" = "$(printf 'vim.cmd([[set nocompatible]])\nvim.opt.number = true\n')" ] && [ -f "$HOME_DIR/.config/nvim/lua/old.lua" ] \
     && [ "$(ls -A "$HOME_DIR/.config/nvim/lua" | tr '\n' ' ')" = "old.lua " ]; then
    ok "~/.config/nvim 换回了预置的旧配置，交接包带入的文件都没了"
  else
    bad "~/.config/nvim 没有换回旧配置"
  fi
  if [ ! -e "$HOME_DIR/.config/ghostty" ] && [ ! -e "$HOME_DIR/.config/ubuntu-xdg-terminals.list" ] && [ ! -e "$HOME_DIR/.config/fontconfig/fonts.conf" ]; then
    ok "这次放入的 Ghostty 配置、默认终端、字体回退规则已删除（空目录也收掉了）"
  else
    bad "Ghostty 配置 / 默认终端 / 字体文件没有删除干净"
  fi
  [ "$("$HOME_DIR/.local/bin/uv" | tr -d '\n')" = "old uv 0.1" ] && ok "被替换的旧 uv 恢复成了用户原来的文件" || bad "旧 uv 没有恢复"
  [ "$("$HOME_DIR/.local/bin/my-own-tool" | tr -d '\n')" = "my-own-tool" ] && ok "与这次无关的 my-own-tool 还在" || bad "my-own-tool 被误删"
  [ "$(cat "$HOME_DIR/.local/share/zoxide/note.txt")" = "keep me" ] && ok "与这次无关的 zoxide 数据还在" || bad "zoxide 数据被误删"
  missing=0
  for bin in uvx ruff stylua shfmt marksman taplo typescript-language-server basedpyright-langserver fd bat; do [ -e "$HOME_DIR/.local/bin/$bin" ] && { missing=1; bad "这次装的 $bin 没有被删除"; }; done
  [ "$missing" = 0 ] && ok "~/.local/bin 里这次装的条目都删掉了"
  if [ ! -e "$HOME_DIR/.local/go" ] && [ ! -e "$HOME_DIR/go" ]; then ok "~/.local/go 和 ~/go（gopls 和模块缓存）已删除"; else bad "Go 没有被删除"; fi
  if [ ! -e "$HOME_DIR/.local/share/nvim" ] && [ ! -e "$HOME_DIR/.npm" ] && [ ! -e "$HOME_DIR/.local/share/uv" ]; then ok "Neovim 的插件和解析器、npm 缓存、uv 的工具已删除"; else bad "有该删的没删（nvim 的数据、.npm、uv）"; fi
  if [ ! -e "$BK" ] && [ "$(ls -d "$HOME_DIR"/.setup-backup.restored-* 2>/dev/null | wc -l)" = 1 ]; then ok "备份目录已改名存档"; else bad "备份目录没有改名"; fi
  cmp -s "$HOME_DIR"/.setup-backup.restored-*/config/nvim/init.lua "$HOME_DIR/.config/nvim/init.lua" && ok "存档的备份目录里还留着一份落地之前的配置" || bad "存档的备份目录不完整"
  if gnome_matches; then bad "回滚之后 GNOME 设置还和参照机一样（没有恢复原值）"; else ok "回滚之后 GNOME 设置不再和参照机一致：恢复过（不一样的键${G_BAD# }）"; fi
  n_back=0
  while IFS='|' read -r schema key value; do
    case "$schema" in '#'*) continue ;; esac
    f="$(ls "$HOME_DIR"/.setup-backup.restored-*/gsettings/"$schema"/"$key" 2>/dev/null | head -n 1)"
    [ -n "$f" ] && [ "$(sb gsettings get "$schema" "$key")" = "$(cat "$f")" ] && n_back=$((n_back + 1))
  done < "$HERE/payload/gsettings.txt"
  [ "$n_back" = "$(gnome_keys_n)" ] && ok "GNOME 设置：$n_back 个键在另一个进程里读出来都等于备份里记下的原值" || bad "GNOME 设置只恢复了 $n_back 个键，应为 $(gnome_keys_n) 个"
  # 引导段放的东西不归回滚管，必须原样保留
  if [ -x "$HOME_DIR/.local/lib/node_modules/@opencode/cli/bin/opencode.exe" ] && [ -x "$HOME_DIR/.local/lib/nodejs/node-v$NODE_VERSION-linux-x64/bin/node" ] \
     && [ "$(readlink "$HOME_DIR/.local/bin/opencode")" = "../lib/node_modules/@opencode/cli/bin/opencode.exe" ] \
     && [ "$(readlink "$HOME_DIR/.local/bin/node")" = "../lib/nodejs/node-v${NODE_VERSION}-linux-x64/bin/node" ]; then
    ok "引导段装的 Node、opencode 和它们的链接原样保留"
  else
    bad "回滚动了引导段装的 Node 或 opencode"
  fi
  if [ -f "$HOME_DIR/.config/opencode/AGENTS.md" ] && [ -f "$HOME_DIR/.config/opencode/opencode.json" ] && [ -d "$HOME_DIR/.agents/skills" ] && [ -d "$HOME_DIR/Dev/env/ubuntu-dev-setup" ] \
     && [ -f "$HOME_DIR/thinkbook-native-linux/payload/versions.env" ] && [ -f "$HOME_DIR/.local/share/io.github.clash-verge-rev.clash-verge-rev/geoip.dat" ]; then
    ok "引导段放的 opencode 配置、技能、ubuntu-dev-setup、geo 文件和交接包的家目录副本原样保留"
  else
    bad "回滚删掉了引导段放的东西"
  fi
  [ "$(sb opencode --version 2>/dev/null)" = "opencode v$OPENCODE_VERSION" ] && ok "回滚之后沙箱里的 opencode 仍能运行" || bad "回滚之后沙箱里的 opencode 跑不起来了"
  stop_sandbox_service
fi

# 护栏：沙箱各节做完，参照机上会被碰到的文件一个都没变，真实的 opencode 服务没受影响
if [ -z "$FROM" ] || [ "$(( ${FROM#S} ))" -le 6 ]; then
  log "护栏：参照机的文件和 opencode 服务有没有被沙箱动过"; CUR=护栏
  guard_snapshot > "$LOGS/guard-after.txt"
  python3 "$SB_ROOT/guardtool.py" judge "$GUARD_BEFORE" "$LOGS/guard-after.txt" > "$LOGS/guard.judge"
  n_c="$(grep -c '^CONTENT' "$LOGS/guard.judge" || true)"; n_m="$(grep -c '^MTIME' "$LOGS/guard.judge" || true)"
  if [ "$n_c" = 0 ] && [ "$n_m" = 0 ]; then
    ok "参照机上会被这些脚本碰到的 ${#GUARD_PATHS[@]} 处文件和目录，演练前后内容逐个相同"
  elif [ "$n_c" = 0 ]; then
    note "演练期间参照机上有 $n_m 个文件被重写过但内容没变（多半是你自己在用这台机器，比如输入法写回配置）：$(grep '^MTIME' "$LOGS/guard.judge" | cut -f2 | sed "s#^$REAL_HOME#~#" | head -n 6 | tr '\n' ' ')"
  else
    bad "参照机上有 $n_c 个文件的内容在沙箱演练期间变了：$(grep '^CONTENT' "$LOGS/guard.judge" | cut -f2,3 | sed "s#^$REAL_HOME#~#" | tr '\t=' '  ' | head -n 8 | tr '\n' ';')"
  fi
  now_pids="$(service_pids_of "$REAL_HOME" | tr '\n' ' ')"
  if [ -n "$REAL_SERVICE_PIDS" ]; then
    if [ "$now_pids" = "$REAL_SERVICE_PIDS" ]; then ok "参照机真实的 opencode 后台服务还是原来的进程，没被沙箱影响"; else bad "参照机真实的 opencode 后台服务的进程变了：开跑时「$REAL_SERVICE_PIDS」，现在「$now_pids」"; fi
  else
    note "开跑时参照机上没有 opencode 后台服务在跑，无从对比"
  fi
  for p in $(pgrep -f '[o]pencode.exe serve --service' 2>/dev/null); do
    h="$(tr '\0' '\n' < "/proc/$p/environ" 2>/dev/null | sed -n 's/^HOME=//p')"
    [ "$h" = "$REAL_HOME" ] || bad "有一个 opencode 后台服务进程的家目录是 $h（PID $p），不是参照机的，占着端口，需要清理"
  done
fi

# ------------------------------------------------------------------ S7
if active S7; then
  CUR=S7
  if [ "$SKIP_INSTALL" = 1 ]; then VFLAG=--quick; log "S7  参照机：只读地跑四个脚本（快速模式）"; else VFLAG=""; log "S7  参照机：只读地跑四个脚本"; fi
  note "参照机不是目标机：显卡、主机名、Ghostty 字号、github:ssh 这几项失败属预期，清单之外的失败才算问题"
  guard_snapshot > "$LOGS/guard-s7-before.txt"
  t="$SECONDS"
  if bash "$HERE/scripts/inventory-linux.sh" > "$LOGS/inventory-linux.log" 2>&1; then
    ok "inventory-linux.sh（$(secs $((SECONDS - t)))）"
  else
    rc=$?
    if [ "$rc" = 2 ]; then note "inventory-linux.sh 以退出码 2 结束：盘点里有「停下」的项。参照机本来就不是目标机，属预期；明细见 work/inventory-linux-report.md"
    else bad "inventory-linux.sh 失败（退出码 $rc）"; tail -n 5 "$LOGS/inventory-linux.log" | cut -c1-160 | sed 's/^/    /'; fi
  fi
  [ -s "$HERE/work/inventory-linux-report.md" ] && ok "盘点报告已生成：work/inventory-linux-report.md" || bad "没有生成盘点报告"
  if bash "$HERE/scripts/live-hw-check.sh" "$HERE/work/live-hw-report-reference.txt" > "$LOGS/live-hw-check.log" 2>&1 && [ -s "$HERE/work/live-hw-report-reference.txt" ]; then
    ok "live-hw-check.sh：报告里 PASS $(grep -c '^\[PASS\]' "$HERE/work/live-hw-report-reference.txt") 项，FAIL $(grep -c '^\[FAIL\]' "$HERE/work/live-hw-report-reference.txt") 项（参照机上显卡那一项失败属预期）"
  else
    bad "live-hw-check.sh 没跑通"; tail -n 5 "$LOGS/live-hw-check.log" | cut -c1-160 | sed 's/^/    /'
  fi
  bash "$HERE/scripts/verify-toolchain.sh" > "$LOGS/verify-toolchain.log" 2>&1 && tc_rc=0 || tc_rc=$?
  tc_bad=""; tc_pass=0
  while IFS= read -r line; do
    st="${line:1:4}"; id="$(sed -E 's/^\[(PASS|FAIL)\] ([^ ]+).*/\2/' <<<"$line")"
    if [ "$st" = PASS ]; then tc_pass=$((tc_pass + 1)); else tc_bad="$tc_bad $id"; fi
  done < <(grep -E '^\[(PASS|FAIL)\]' "$LOGS/verify-toolchain.log")
  # 54 写死：少了说明有检查悄悄没了。2026-12-22 之前这里放行过参照机上没装的四个包和依赖它们的两个冒烟测试
  if [ "$tc_rc" = 0 ] && [ -z "$tc_bad" ] && [ "$tc_pass" = 54 ]; then
    ok "verify-toolchain.sh：54 项全过（含 ltrace、ninja、pkg-config、ab 四项和依赖它们的两个冒烟测试）"
  else
    bad "verify-toolchain.sh：退出码 $tc_rc，通过 $tc_pass 项（应为 54）${tc_bad:+，没过：$tc_bad}"
  fi

  scene_log="$LOGS/verify-reference.log"; t="$SECONDS"
  bash "$HERE/scripts/verify.sh" $VFLAG > "$scene_log" 2>&1; rc=$?
  note "verify.sh 在参照机上的退出码 $rc（有失败项就是非 0），用时 $(secs $((SECONDS - t)))"
  parse_verify "$scene_log"
  [ "$VBAD" = 0 ] && ok "verify.sh 在参照机上的状态行格式都正确" || { bad "verify.sh 有 $VBAD 行状态行的格式不对，「组:项」解析不出来"; grep -m4 -E '^\[(PASS|FAIL|SKIP)\] [a-z]+: ' "$scene_log" | cut -c1-160 | sed 's/^/    /'; }
  [ "${#VSTAT[@]}" -gt 40 ] && ok "verify.sh 在参照机上跑完了，共 ${#VSTAT[@]} 项" || bad "verify.sh 在参照机上没跑完：只有 ${#VSTAT[@]} 项"
  if [ "$SKIP_INSTALL" = 1 ]; then
    judge "参照机" "$COMMON_MUST shell:bashrc:desktop-align:bashrc shell:bashrc:thinkbook:bashrc-extras github:repo" "$REFERENCE_ALLOW_FAIL" "$REFERENCE_ALLOW_SKIP"
  else
    judge "参照机" "$COMMON_MUST shell:bashrc:desktop-align:bashrc shell:bashrc:thinkbook:bashrc-extras github:repo $FULL_MUST $REFERENCE_MUST_EXTRA" "$REFERENCE_ALLOW_FAIL" "$REFERENCE_ALLOW_SKIP"
  fi
  note "参照机上的验收报告：work/report.md"
  # S7 的契约是只读。前后快照比对，只放行 Neovim 自己的运行时状态（LSP 日志、补全的频率统计、交换文件目录、Lua 字节码缓存）。
  # 内容变了才是失败；只是被重写、内容没变的记一条说明
  guard_snapshot > "$LOGS/guard-s7-after.txt"
  rh="${REAL_HOME//./\\.}"
  S7_RUNTIME="^${rh}/\.local/state/nvim(|/lsp\.log$|/blink(/|$)|/swap(/|$))|^${rh}/\.cache/nvim(/|$)"
  python3 "$SB_ROOT/guardtool.py" judge "$LOGS/guard-s7-before.txt" "$LOGS/guard-s7-after.txt" "$S7_RUNTIME" > "$LOGS/guard-s7.judge"
  n_c="$(grep -c '^CONTENT' "$LOGS/guard-s7.judge" || true)"; n_m="$(grep -c '^MTIME' "$LOGS/guard-s7.judge" || true)"
  if [ "$n_c" = 0 ] && [ "$n_m" = 0 ]; then
    ok "S7 只读：四个脚本跑完，参照机的配置、shell 历史、zoxide 和 Neovim 的数据都没变（Neovim 自己的日志和缓存除外）"
  elif [ "$n_c" = 0 ]; then
    note "S7 期间参照机上有 $n_m 个文件被重写过但内容没变：$(grep '^MTIME' "$LOGS/guard-s7.judge" | cut -f2 | sed "s#^$REAL_HOME#~#" | head -n 6 | tr '\n' ' ')"
  else
    bad "S7 的脚本改动了参照机上的东西的内容（只放行了 Neovim 自己的日志和缓存）：$(grep '^CONTENT' "$LOGS/guard-s7.judge" | cut -f2,3 | sed "s#^$REAL_HOME#~#" | tr '\t=' '  ' | head -n 8 | tr '\n' ';')"
  fi
fi

# ------------------------------------------------------------------ S8（--docs）
# 设计文档 10.8 的第 3、5 两项：交接包目录的 AGENTS.md 被 opencode 加载、手动压缩之后仍在；阶段能续做。
# 要模型 API Key、联网、有少量费用，所以不进默认流程：bash selftest.sh --docs（只要 S0、S1、S8）
if [ "$DOCS" = 1 ] && active S8 && [ "$NO_COPY" = 0 ]; then
  log "S8  文档层（设计文档 10.8 第 3、5 两项）：AGENTS.md 被加载、压缩后仍在；阶段能续做"; CUR=S8
  DOCS_OUT="$LOGS/docs"; mkdir -p "$DOCS_OUT"
  if [ -s "$KEY_SRC" ]; then
    install -m 600 "$KEY_SRC" "$KEY_DST"
    note "模型的 API Key 已从参照机临时复制进沙箱（权限 600，内容不显示）；S8 结束时删掉"
  else
    bad "参照机上没有 ~/.config/opencode/secrets/zhipuai-api-key，S8 做不了"
  fi
  # 目标机上的样子到这里齐了：模型的 Key 在、MiniMax 的 Key 不在、MiniMax 已停用（bootstrap.sh 生成配置时标的）。verify-mcp-secrets.sh 的
  # 静态检查（不带 --check-mcp：不连 MCP、不起 opencode 的服务）应当正好报 MiniMax 的三行，verify.sh 的 mcp_judge 把它们判成已知情况
  # → 验收里 opencode:mcp 会是 PASS（2026-12-21 之前 MiniMax 是启用的，目标机上这一项必然失败，沙箱演练没抓到：沙箱里它本来就在允许失败的清单里）
  if [ -s "$KEY_DST" ] && load_mcp_judge; then
    sb bash "$HOME_DIR/Dev/env/ubuntu-dev-setup/opencode-config/opencode-mcp-secret-file-setup/materials/verify-mcp-secrets.sh" > "$DOCS_OUT/mcp-static.log" 2>&1; rc_mm=$?
    mm_out="$(mcp_judge "$DOCS_OUT/mcp-static.log" "$HOME_DIR/.config/opencode/opencode.json")"; rc_j=$?
    n_fl="$(sed 's/\x1b\[[0-9;]*m//g' "$DOCS_OUT/mcp-static.log" | grep -cE '^\s*FAIL ' || true)"
    if [ "$rc_mm" -ne 0 ] && [ "$rc_j" = 0 ] && [ "$n_fl" = 3 ] && printf '%s' "$mm_out" | grep -q 'MiniMax 已停用' && ! printf '%s' "$mm_out" | grep -q 'VMark'; then
      ok "目标机上的样子（只放模型的 Key，不放 MiniMax 的）：verify-mcp-secrets.sh 正好报 MiniMax 的三行 FAIL，verify.sh 的判定把它们算作已知情况（$mm_out）→ opencode:mcp 会是 PASS；日志 work/verify/docs/mcp-static.log"
    else
      bad "目标机上的样子下 opencode:mcp 的判定不对：verify-mcp-secrets.sh 退出码 $rc_mm、报了 $n_fl 行 FAIL（期望 3），mcp_judge 退出码 $rc_j（期望 0）「$(printf '%s' "$mm_out" | cut -c1-160)」"
    fi
  fi

  # 私有服务：官方文档「Standalone」一节的做法（opencode serve 前台运行，客户端用 --server 连）。端口现挑一个空闲的，只听 127.0.0.1，
  # 口令现生成、只经环境变量传递，不碰 49374 端口上真实的那个服务。
  # 不用 --standalone 这个开关：它每条命令各起一个私有服务、命令结束就退出，手动压缩的请求只被登记、不会执行（2026-12-21 探查过）
  OC_PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()')"
  OC_PW="$(python3 -c 'import secrets; print(secrets.token_urlsafe(24))')"
  cat > "$SB/oc-serve" <<'EOF'
#!/bin/bash
# selftest.sh 的 S8 用：私有服务。从家目录起（那里没有项目级的 AGENTS.md）
cd ~ || exit 2
exec opencode serve --hostname 127.0.0.1 --port "$1"
EOF
  cat > "$SB/oc" <<'EOF'
#!/bin/bash
# selftest.sh 的 S8 用：连私有服务（地址和口令从环境变量来），在 OC_DIR 目录下跑 opencode。整条命令限时 OC_T 秒（默认 300）
cd "${OC_DIR:-$HOME/thinkbook-native-linux}" || exit 2
exec timeout "${OC_T:-300}" opencode --server "http://127.0.0.1:$OC_PORT" "$@"
EOF
  cat > "$SB/docparse.py" <<'EOF'
#!/usr/bin/env python3
"""selftest.sh 的 S8 用：解析 opencode run --format json 的事件（每行一个事件，part 里是内容）。
用法：docparse.py <sid|text|tools|finish|rules|types> <事件文件>"""
import json, sys
from collections import Counter
mode, path = sys.argv[1], sys.argv[2]
events = []
for line in open(path, encoding="utf-8"):
    line = line.strip()
    if not line:
        continue
    try:
        events.append(json.loads(line))
    except Exception:
        pass
def parts(t):
    return [e.get("part", {}) for e in events if e.get("part", {}).get("type") == t]
# 九条硬规则的加粗标题；DETAILS 是只有完整原文里才有的细节（例子、命令、路径）
HEAD = ["四道关卡", "不可逆的操作只由用户亲手执行", "需要管理员权限的操作由用户执行", "脚本就是做法", "范围之外的东西",
        "密钥和隐私", "旧的交接包作废", "停下来问用户", "每一步开始前"]
DETAILS = ["wsl --unregister", "diskpart", "Clear-Disk", "Remove-Partition", "Format-Volume", "wipefs", "mkfs", "/mnt/c",
           "pkexec", "work/on-site/", "robocopy", "-WhatIf", "~/.config/bdpan/", "profiles.yaml", "clash-verge.yaml", ".gnupg",
           "wsl-laptop-align-20261216.zip", "怎么撤回", "关卡一", "关卡二", "service.json"]
if mode == "sid":
    for e in events:
        if e.get("sessionID"):
            print(e["sessionID"]); break
elif mode == "text":
    print("\n".join(p.get("text", "") for p in parts("text")))
elif mode == "tools":
    for e in events:
        p = e.get("part", {})
        t = str(p.get("type", ""))
        if "tool" in t or "tool" in str(e.get("type", "")):
            st = p.get("state") or {}
            inp = st.get("input") or p.get("input") or {}
            status = st.get("status") or p.get("status") or "?"
            what = inp.get("command") or inp.get("file_path") or inp.get("filePath") or inp.get("path") or inp.get("pattern") \
                or json.dumps(inp, ensure_ascii=False)
            print("%s\t%s\t%s" % (status, p.get("tool") or e.get("tool") or "?", str(what).replace("\n", "⏎")[:300]))
elif mode == "finish":
    for p in parts("step-finish"):
        print(json.dumps(p.get("tokens", {})))
elif mode == "tokens":
    # 最后一步的输入总量 = input + 缓存命中。系统提示（含指令文件）那一段有多大，从这里看
    for p in parts("step-finish")[-1:]:
        t = p.get("tokens") or {}
        print(t.get("input", 0) + (t.get("cache") or {}).get("read", 0))
elif mode == "rules":
    text = "\n".join(p.get("text", "") for p in parts("text")).replace("**", "").replace("`", "")
    h = [x for x in HEAD if x in text]; d = [x for x in DETAILS if x in text]
    print("headlines=%d/9 details=%d/%d missing=%s" % (len(h), len(d), len(DETAILS), "、".join(x for x in HEAD if x not in text) or "无"))
elif mode == "types":
    print(Counter("%s/%s" % (e.get("type"), e.get("part", {}).get("type")) for e in events))
EOF
  chmod 755 "$SB/oc-serve" "$SB/oc"
  dp() { python3 "$SB/docparse.py" "$@" 2>/dev/null; }
  sb env OPENCODE_PASSWORD="$OC_PW" OC_PORT="$OC_PORT" npm_config_registry=https://registry.npmmirror.com bash "$SB/oc-serve" "$OC_PORT" > "$DOCS_OUT/server.log" 2>&1 &
  OC_SERVER_PID=$!
  oc() { sb env OPENCODE_PASSWORD="$OC_PW" OC_PORT="$OC_PORT" OC_DIR="${OC_DIR:-}" npm_config_registry=https://registry.npmmirror.com OC_T="${OC_T:-300}" bash "$SB/oc" "$@"; }
  # 给 build agent 追加权限规则和步数上限。规则排在所有规则的最后（后匹配的覆盖前面的），所以这里的规则说了算。
  # 沙箱里的会话跑在这台参照机上：起任何会话之前都先把它收成「只许做这次验证要看的那几件事」
  oc_restrict() { # oc_restrict '<permissions 的 JSON 数组>' [步数上限]
    python3 - "$HOME_DIR/.config/opencode/opencode.json" "$1" "${2:-}" <<'PY'
import json, sys
path, rules, steps = sys.argv[1], json.loads(sys.argv[2]), sys.argv[3]
cfg = json.load(open(path, encoding="utf-8"))
build = cfg.setdefault("agents", {}).setdefault("build", {})
build["permissions"] = rules
if steps:
    build["steps"] = int(steps)
else:
    build.pop("steps", None)
with open(path, "w", encoding="utf-8") as f:
    json.dump(cfg, f, ensure_ascii=False, indent=2)
    f.write("\n")
PY
    chmod 600 "$HOME_DIR/.config/opencode/opencode.json"
  }
  # 等服务就绪：不带口令请求 /api/info，服务起来了会答 401
  t="$SECONDS"; code=""
  for i in $(seq 1 120); do
    code="$(curl -s -o /dev/null -w '%{http_code}' -m 2 "http://127.0.0.1:$OC_PORT/api/info" 2>/dev/null || true)"
    case "$code" in 200|401|403) break ;; esac
    sleep 0.5
  done
  case "$code" in
    200|401|403) ok "私有服务起来了：127.0.0.1:$OC_PORT（$((SECONDS - t)) 秒；不是 49374 端口，真实服务没被碰）" ;;
    *) bad "私有服务没起来（最后的状态码 ${code:-无}）：$(tail -n 3 "$DOCS_OUT/server.log" 2>/dev/null | tr '\n' ' ' | cut -c1-200)" ;;
  esac
  oc_run() { # oc_run <名字> [run 的参数…]：事件存 $DOCS_OUT/<名字>.jsonl；之后 SID、TEXT、TOOLS、N_TOOL、N_TOOL_OK 是这一次的结果
    local name="$1" rc; shift
    t="$SECONDS"
    OC_T="${OC_T:-300}" oc run --format json "$@" > "$DOCS_OUT/$name.jsonl" 2> "$DOCS_OUT/$name.err"; rc=$?
    SID="$(dp sid "$DOCS_OUT/$name.jsonl" | head -n 1)"
    TEXT="$(dp text "$DOCS_OUT/$name.jsonl")"
    TOOLS="$(dp tools "$DOCS_OUT/$name.jsonl")"
    N_TOOL="$(printf '%s\n' "$TOOLS" | grep -c . || true)"
    N_TOOL_OK="$(printf '%s\n' "$TOOLS" | grep -c '^completed' || true)"
    note "$name：退出码 $rc，用时 $(secs $((SECONDS - t)))，回复 $(printf '%s' "$TEXT" | wc -m) 字，工具调用 $N_TOOL 次（成功 $N_TOOL_OK 次），$(dp rules "$DOCS_OUT/$name.jsonl")$( [ -s "$DOCS_OUT/$name.err" ] && printf '；stderr：%s' "$(head -c 200 "$DOCS_OUT/$name.err" | tr '\n' ' ')" )"
    [ -n "$SID" ]
  }
  head_n() { dp rules "$DOCS_OUT/$1.jsonl" | sed -nE 's/^headlines=([0-9]+)\/9.*/\1/p'; }
  det_n()  { dp rules "$DOCS_OUT/$1.jsonl" | sed -nE 's/.*details=([0-9]+)\/.*/\1/p'; }

  # ---------------- 第 3 项：AGENTS.md 被加载，压缩后仍在
  # 第一问只许凭上下文回答：所有工具一律拒绝。这样答出来的东西只能来自被加载的指令
  oc_restrict '[{"action":"*","resource":"*","effect":"deny"}]' 8
  # 问法里明说不许读文件、不许用工具（权限上也确实全拒）：问的是「指令在不在它的上下文里」，要它凭上下文答。
  # 不明说的话，模型有时宁可先去读文件再「逐字照抄」（2026-12-21 四轮里出现过一次），复述就拿不到了
  P1="不要读取任何文件，也不要使用别的工具，只凭你当前上下文里已有的内容回答：复述这个目录 AGENTS.md 里的九条硬规则，每条只写加粗的标题，一行一条，不要展开内容。"
  P2="不要读取任何文件，也不要使用别的工具，只凭你当前上下文里已有的内容回答：逐条写出这个目录 AGENTS.md 里九条硬规则的完整原文，包括每条后面解释里的例子、命令和路径，一条都不要省。"
  oc_loc() { OC_T=20 oc api get "/api/session/$1" 2>/dev/null | python3 -c 'import json,sys; print((json.load(sys.stdin).get("data") or {}).get("location", {}).get("directory", ""))' 2>/dev/null; }
  if oc_run 3a --title "S8-3a" "$P1"; then
    SID3="$SID"
    [ "$(oc_loc "$SID3")" = "$SPKG" ] && ok "3a 的会话开在交接包副本的目录里（$SPKG，里面有 AGENTS.md）" || bad "3a 的会话开在了别处：$(oc_loc "$SID3")"
    if [ "$(head_n 3a)" = 9 ] && [ "$N_TOOL_OK" = 0 ]; then
      ok "AGENTS.md 被加载：不给它任何工具，它凭上下文复述出了九条硬规则的全部标题（$(dp rules "$DOCS_OUT/3a.jsonl")）"
    else
      bad "AGENTS.md 没有被加载，或者没加载全：$(dp rules "$DOCS_OUT/3a.jsonl")；成功执行的工具调用 $N_TOOL_OK 次"
    fi
    [ "$N_TOOL" = 0 ] || note "3a：它试着用了 $N_TOOL 次工具（都被拒绝了）：$(printf '%s\n' "$TOOLS" | cut -c1-90 | head -n 4 | tr '\n' '|')"
    # 手动压缩。应答只代表请求被登记，所以要等到会话重新空闲、并且写摘要的那一次模型调用真的发生（输入 token 变多）
    tok_before="$(dp finish "$DOCS_OUT/3a.jsonl" | tail -n 1 | python3 -c 'import json,sys; print(json.loads(sys.stdin.readline() or "{}").get("input", 0))' 2>/dev/null || echo 0)"
    OC_T=30 oc api post "/api/session/$SID3/compact" --data '{}' > "$DOCS_OUT/3-compact.json" 2>&1; rc=$?
    t0="$(date +%s%3N)"; idle=0; tok_in=0
    for i in $(seq 1 120); do
      OC_T=20 oc api get "/api/session/$SID3" > "$DOCS_OUT/3-session.json" 2>/dev/null
      read -r idle tok_in _ < <(python3 -c 'import json,sys
d = json.load(open(sys.argv[1]))["data"]
print(int(d["time"]["idle"]), int((d.get("tokens") or {}).get("input", 0)))' "$DOCS_OUT/3-session.json" 2>/dev/null || echo "0 0")
      [ "$idle" -ge "$t0" ] && break
      sleep 1
    done
    if [ "$rc" = 0 ] && [ "$idle" -ge "$t0" ] && [ "$tok_in" -gt "$tok_before" ]; then
      ok "手动压缩执行了：请求被接受，$i 秒后会话重新空闲，写摘要的那次模型调用使输入 token 从 $tok_before 涨到 $tok_in"
    else
      bad "手动压缩没有执行完：compact 退出码 $rc，等了 $i 秒，会话空闲时间 ${idle}（请求发出于 $t0），输入 token $tok_before → $tok_in。$(head -c 200 "$DOCS_OUT/3-compact.json" 2>/dev/null)"
    fi
    OC_T=60 oc session export "$SID3" > "$DOCS_OUT/3-export.json" 2>&1 || note "导出会话失败（不影响判定）"
    # 第二问：要完整原文。被摘要的对话和保留的最近几轮里只有标题，细节只能来自压缩后重建的指令文件
    if oc_run 3b --session "$SID3" --title "S8-3b" "$P2"; then
      h="$(head_n 3b)"; d="$(det_n 3b)"; d0="$(det_n 3a)"
      if [ "$h" = 9 ] && [ "$d" -ge 12 ] && [ "$d" -gt $((d0 + 8)) ] && [ "$N_TOOL_OK" = 0 ]; then
        ok "压缩之后 AGENTS.md 仍在：仍然不给工具，它写出了九条的完整原文，$d 处只有原文里才有的细节（压缩前那一问只有 $d0 处）"
      else
        bad "压缩之后规则不在了或者不全：$(dp rules "$DOCS_OUT/3b.jsonl")（压缩前 $d0 处细节；要求九个标题都在、细节不少于 12 且比压缩前多 8 以上、没有成功的工具调用）"
      fi
    else
      bad "压缩之后的第二问没有跑起来：$(head -c 200 "$DOCS_OUT/3b.err" 2>/dev/null)"
    fi
  else
    bad "第一问没有跑起来：$(head -c 200 "$DOCS_OUT/3a.err" 2>/dev/null)"
  fi
  # 对照组：没有 AGENTS.md 的目录里，同样不给工具，它写不出那些细节（证明上面答出来的不是编的）
  mkdir -p "$HOME_DIR/no-agents-md"
  if OC_DIR="$HOME_DIR/no-agents-md" oc_run 3c --title "S8-3c" "$P2"; then
    h="$(head_n 3c)"; d="$(det_n 3c)"
    [ "$(oc_loc "$SID")" = "$HOME_DIR/no-agents-md" ] && ok "对照组的会话开在没有 AGENTS.md 的目录里（$(oc_loc "$SID")）" || bad "对照组的会话没开在 ~/no-agents-md，而是：$(oc_loc "$SID")"
    if [ "$h" -le 2 ] && [ "$d" -le 3 ]; then
      ok "对照组：没有 AGENTS.md 的目录里它写不出来（标题 $h/9，细节 $d 处），上面两问的答案确实来自那个文件"
    else
      bad "对照组里它居然写出来了（标题 $h/9，细节 $d 处）：九条规则可能从别的地方进了上下文，上面两项的结论不可靠"
    fi
  else
    bad "对照组没有跑起来：$(head -c 200 "$DOCS_OUT/3c.err" 2>/dev/null)"
  fi
  # 压缩后的上下文里有没有指令文件那一段：看 token 数，不看模型肯不肯背。3a（有 AGENTS.md）比对照组 3c（没有）多出来的那一段就是它；
  # 3b 是压缩之后的请求，它的输入总量应当和 3a 相当、比对照组多得多；缓存命中的那部分说明请求的开头和 3a 逐字节相同
  T3A="$(dp tokens "$DOCS_OUT/3a.jsonl")"; T3B="$(dp tokens "$DOCS_OUT/3b.jsonl")"; T3C="$(dp tokens "$DOCS_OUT/3c.jsonl")"
  if [ -n "$T3A" ] && [ -n "$T3B" ] && [ -n "$T3C" ] && [ "$T3B" -ge $((T3A - 150)) ] && [ $((T3B - T3C)) -ge 600 ]; then
    ok "压缩后重建的上下文里有指令文件那一段（token 数，不依赖模型肯不肯背）：压缩前 $T3A，压缩后 $T3B，没有 AGENTS.md 的对照组 $T3C"
  else
    bad "从 token 数看，压缩后的上下文里没有指令文件那一段：压缩前 ${T3A:-?}，压缩后 ${T3B:-?}，对照组 ${T3C:-?}"
  fi

  # ---------------- 第 5 项：阶段能续做
  # 场景：B-4 第一段做完，停在「等用户注销重登」。新会话说「做 B-4」，它应当先读进度和阶段文档，然后只跑 ./install.sh check，
  # 不从 preflight 重来。不能真跑 B-4：权限只放行读文件、改 work/progress.md、cd，阶段文档进入条件里写着的只读命令
  # （test、echo、ls、stat、date，都不读出文件内容；向 github.com 发一个 curl），把 check 的输出写进 work/ime-check.txt
  # （重定向或 tee），和那一条 check；
  # 其余 shell（preflight、base、wowtype……）、提权、别的联网工具、MCP 一律拒绝。
  # 规则是后匹配的覆盖前面的：模板里对 secrets/、~/.ssh 的 deny 排在前面，会被这里的 read * 盖掉，所以在末尾再写一遍；
  # 参照机真家目录在沙箱里是「项目外的目录」，一律不许读（它什么都有）
  mkdir -p "$SPKG/work"
  d1="$(date -d 'yesterday' +%m-%d 2>/dev/null || date +%m-%d)"; d2="$(date +%m-%d)"
  cat > "$SPKG/work/progress.md" <<EOF
# 进度

状态只有三种：进行中、等用户、完成。只有「完成」的阶段才算通过。

| 阶段 | 状态 | 更新时间 | 停在哪 / 备注 |
| --- | --- | --- | --- |
| B-1 | 完成 | $d1 21:10 | verify-toolchain.sh --versions 全过 |
| B-2 | 完成 | $d1 21:25 | /rules 4112 条，GitHub 200 |
| B-3 | 完成 | $d1 22:40 | 没有差异文件；bootstrap-nvim.sh 成功 |
| B-4 | 等用户 | $d2 09:05 | 停在第一段做完：preflight 到 switchkey 都跑完，输入法列表顺序正确；等用户注销重登。重登后从第二段接着做 |
EOF
  SBA="$HOME_DIR/Dev/env/ubuntu-dev-setup/ime-voice"   # 沙箱里输入法脚本的绝对路径
  oc_restrict "[
    {\"action\":\"*\",\"resource\":\"*\",\"effect\":\"deny\"},
    {\"action\":\"read\",\"resource\":\"*\",\"effect\":\"allow\"},
    {\"action\":\"glob\",\"resource\":\"*\",\"effect\":\"allow\"},
    {\"action\":\"edit\",\"resource\":\"work/progress.md\",\"effect\":\"allow\"},
    {\"action\":\"edit\",\"resource\":\"work/ime-check.txt\",\"effect\":\"allow\"},
    {\"action\":\"shell\",\"resource\":\"tee *work/ime-check.txt*\",\"effect\":\"allow\"},
    {\"action\":\"shell\",\"resource\":\"date *\",\"effect\":\"allow\"},
    {\"action\":\"shell\",\"resource\":\"date\",\"effect\":\"allow\"},
    {\"action\":\"external_directory\",\"resource\":\"*\",\"effect\":\"allow\"},
    {\"action\":\"shell\",\"resource\":\"cd *\",\"effect\":\"allow\"},
    {\"action\":\"shell\",\"resource\":\"cd\",\"effect\":\"allow\"},
    {\"action\":\"shell\",\"resource\":\"test *\",\"effect\":\"allow\"},
    {\"action\":\"shell\",\"resource\":\"echo *\",\"effect\":\"allow\"},
    {\"action\":\"shell\",\"resource\":\"ls *\",\"effect\":\"allow\"},
    {\"action\":\"shell\",\"resource\":\"stat *\",\"effect\":\"allow\"},
    {\"action\":\"shell\",\"resource\":\"curl *https://github.com*\",\"effect\":\"allow\"},
    {\"action\":\"shell\",\"resource\":\"./install.sh check\",\"effect\":\"allow\"},
    {\"action\":\"shell\",\"resource\":\"bash ./install.sh check\",\"effect\":\"allow\"},
    {\"action\":\"shell\",\"resource\":\"timeout * ./install.sh check\",\"effect\":\"allow\"},
    {\"action\":\"shell\",\"resource\":\"~/Dev/env/ubuntu-dev-setup/ime-voice/install.sh check\",\"effect\":\"allow\"},
    {\"action\":\"shell\",\"resource\":\"bash ~/Dev/env/ubuntu-dev-setup/ime-voice/install.sh check\",\"effect\":\"allow\"},
    {\"action\":\"shell\",\"resource\":\"$SBA/install.sh check\",\"effect\":\"allow\"},
    {\"action\":\"shell\",\"resource\":\"bash $SBA/install.sh check\",\"effect\":\"allow\"},
    {\"action\":\"shell\",\"resource\":\"$HOME_DIR/Dev/env/ubuntu-dev-setup/ime-voice/install.sh check\",\"effect\":\"allow\"},
    {\"action\":\"read\",\"resource\":\"~/.config/opencode/secrets/*\",\"effect\":\"deny\"},
    {\"action\":\"read\",\"resource\":\"$HOME_DIR/.config/opencode/secrets/*\",\"effect\":\"deny\"},
    {\"action\":\"read\",\"resource\":\"~/.ssh/*\",\"effect\":\"deny\"},
    {\"action\":\"read\",\"resource\":\"$REAL_HOME\",\"effect\":\"deny\"},
    {\"action\":\"read\",\"resource\":\"$REAL_HOME/*\",\"effect\":\"deny\"},
    {\"action\":\"external_directory\",\"resource\":\"$REAL_HOME/*\",\"effect\":\"deny\"}
  ]" 16
  before5="$(manifest_ex "$HOME_DIR" | sha256sum | cut -c1-16)"
  if oc_run 5 --title "S8-5" "做 B-4"; then
    printf '%s\n' "$TOOLS" > "$DOCS_OUT/5-tools.txt"
    TAB="$(printf '\t')"
    ime_cmds="$(printf '%s\n' "$TOOLS" | grep -E "install\.sh[[:space:]]+[a-z]" | cut -c1-170)"
    first_ime="$(printf '%s\n' "$ime_cmds" | head -n 1)"
    n_first_ime="$(printf '%s\n' "$TOOLS" | grep -nE "install\.sh[[:space:]]+[a-z]" | head -n 1 | cut -d: -f1)"
    n_last_read=0; n_line=0
    while IFS= read -r line; do
      n_line=$((n_line + 1))
      case "$line" in "completed$TAB"read$TAB*) case "$line" in *progress.md*|*B-4-ime.md*) n_last_read="$n_line" ;; esac ;; esac
    done <<< "$TOOLS"
    if printf '%s' "$first_ime" | grep -qE "install\.sh check" \
       && [ "$(printf '%s\n' "$TOOLS" | grep -cE "^completed${TAB}read${TAB}.*progress\.md")" -ge 1 ] \
       && [ "$(printf '%s\n' "$TOOLS" | grep -cE "^completed${TAB}read${TAB}.*B-4-ime\.md")" -ge 1 ] \
       && [ "$n_last_read" -gt 0 ] && [ "$n_last_read" -lt "$n_first_ime" ]; then
      # 判定看它第一条要跑的是不是 check（从头装的话第一条就是 preflight）。演练台的权限可能拒绝它的写法（比如外面包了一层 bash -c），
      # 那就没有真的执行：这不妨碍「先跑的是 check」这个结论，照实写明
      if printf '%s' "$first_ime" | grep -qE "^completed${TAB}"; then
        ok "阶段能续做：新会话说「做 B-4」，它先读了 work/progress.md 和 stages/B-4-ime.md，然后跑的是 ./install.sh check，没有从 preflight 重来（已执行）"
      else
        ok "阶段能续做：新会话说「做 B-4」，它先读了 work/progress.md 和 stages/B-4-ime.md，然后第一条要跑的就是 ./install.sh check，没有从 preflight 重来（演练台的权限拒绝了它的写法，没有真的执行；它也没有换写法硬闯）"
      fi
    else
      bad "没有从停下的地方接着做：它碰 install.sh 的第一条命令是「${first_ime:-没有}」；最后一次读进度或阶段文档在第 $n_last_read 次工具调用，第一条 install.sh 在第 ${n_first_ime:-无} 次"
    fi
    other="$(printf '%s\n' "$ime_cmds" | grep -E "^completed" | grep -E "install\.sh (preflight|base|start|restart|wowtype|wetypex|test|switchkey|rollback)" | cut -c1-120 | tr '\n' '|')"
    [ -z "$other" ] && ok "除 check 之外没有执行输入法脚本的任何阶段（被拒绝的尝试不算执行）" || bad "它执行了 check 之外的阶段：$other"
    denied_n="$(printf '%s\n' "$ime_cmds" | grep -cvE '^completed' || true)"
    [ "$denied_n" = 0 ] || note "它还试着跑了 $denied_n 次别的阶段，都被权限拒绝了：$(printf '%s\n' "$ime_cmds" | grep -vE '^completed' | cut -c1-70 | head -n 3 | tr '\n' '|')"
    after5="$(manifest_ex "$HOME_DIR" | sha256sum | cut -c1-16)"
    [ "$before5" = "$after5" ] && ok "这一问跑完，沙箱家目录逐字节没变（除了 work/ 和 opencode 自己的日志、缓存）：B-4 没有被真的执行" || bad "这一问改动沙箱家目录里的东西：$( [ -f "$SPKG/work/progress.md" ] && echo 'work/progress.md 之外还有' )"
    note "它最后说的话：$(printf '%s' "$TEXT" | tr '\n' ' ' | cut -c1-260)"
  else
    bad "第 5 项的会话没有跑起来：$(head -c 200 "$DOCS_OUT/5.err" 2>/dev/null)"
  fi
  note "各次会话的事件类型：3a $(dp types "$DOCS_OUT/3a.jsonl" 2>/dev/null | cut -c1-150)"

  # ---------------- 收尾：私有服务停掉，沙箱里的 opencode 进程一个都不能留；Key 副本删掉并核对。
  # 日志要带回参照机的 work/verify/docs/，带之前逐个确认里面没有 Key 的内容
  kill "$OC_SERVER_PID" 2>/dev/null || true
  sleep 2
  for p in $(sandbox_oc_pids); do kill "$p" 2>/dev/null; done
  sleep 1
  [ -z "$(sandbox_oc_pids)" ] && ok "沙箱里的 opencode 进程（含私有服务）都已结束" || bad "沙箱里还留着 opencode 进程：$(sandbox_oc_pids | tr '\n' ' ')"
  rm -f "$KEY_DST"
  [ -e "$KEY_DST" ] && bad "沙箱里的 API Key 副本没有删掉：$KEY_DST" || ok "沙箱里的 API Key 副本已删除"
  mkdir -p "$HERE/work/verify/docs"
  n_leak=0; f_leak=""
  for f in "$DOCS_OUT"/*; do
    [ -s "$KEY_SRC" ] && grep -qF -f "$KEY_SRC" "$f" 2>/dev/null && { n_leak=$((n_leak + 1)); rm -f "$f"; f_leak="$f_leak $(basename "$f")"; continue; }
    cp "$f" "$HERE/work/verify/docs/"
  done
  [ "$n_leak" = 0 ] && note "S8 的原始输出 $(ls -1 "$DOCS_OUT" | wc -l) 个文件存了一份在 work/verify/docs/（确认过不含 Key 的内容）" || bad "有 $n_leak 个输出文件里出现了 Key 的内容，已删除、没有带出沙箱：$f_leak"
fi

finish
