#!/usr/bin/env bash
# 关卡四：验收（执行者 B）。写 work/report.md，末尾附人工检查清单。
#   bash scripts/verify.sh --quick   快速：跳过端到端检查和伪终端测试
#   bash scripts/verify.sh           全量，3 到 5 分钟
#
# 每项 PASS、FAIL 或 SKIP（SKIP 不算失败，报告里写明为什么）。有 FAIL 的按 reference/troubleshooting.md
# 一次只改一处，改完重跑。全部通过（SKIP 不算）才往下走。
# 只读：不改任何配置，不提交，不推送。
# 依赖 ~/Dev/env/ubuntu-dev-setup/ 的组（终端、输入法、代理、GitHub）在那个目录不存在时整组 SKIP，
# 所以沙箱演练和目标机实跑用的是同一份脚本。
# toolchain 组直接转用 verify-toolchain.sh 的结果（两台机器共用的那份）。

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG="$(cd "$HERE/.." && pwd)"
WORK="$PKG/work"; OUT="$WORK/verify"; mkdir -p "$OUT"
REPORT="$WORK/report.md"
QUICK=0; [ "${1:-}" = "--quick" ] && QUICK=1
export PATH="$HOME/.local/bin:$HOME/.local/go/bin:$HOME/go/bin:$PATH"
. "$PKG/payload/versions.env" 2>/dev/null || true
UDS="$HOME/Dev/env/ubuntu-dev-setup"
TC="$UDS/terminal-config"
CLASH_DIR="$HOME/.local/share/io.github.clash-verge-rev.clash-verge-rev"
# opencode 的后台进程可能不带图形会话的环境变量，而 terminal、gnome 两组的 gsettings get 要 D-Bus。
# socket 在标准位置就用它。沙箱里 GSETTINGS_BACKEND 已设，不碰（apply-config.sh 同样的判断）
if [ -z "${DBUS_SESSION_BUS_ADDRESS:-}" ] && [ -z "${GSETTINGS_BACKEND:-}" ] && [ -S "/run/user/$(id -u)/bus" ]; then
  export DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$(id -u)/bus"
fi

ROWS=()      # 报告的行：组|项|状态|说明
FAILED=()
row() { local d="${4//|//}"; ROWS+=("$1|$2|$3|$d"); printf '[%s] %s:%s%s\n' "$3" "$1" "$2" "${d:+ —— $d}"; [ "$3" = FAIL ] && FAILED+=("$1:$2"); return 0; }
pass() { row "$1" "$2" PASS "$3"; }
fail() { row "$1" "$2" FAIL "$3"; }
skip() { row "$1" "$2" SKIP "$3"; }
check() { # check <组> <项> <期望> <实际>：字符串相等
  if [ "$3" = "$4" ]; then pass "$1" "$2" "$4"; else fail "$1" "$2" "期望「$3」，实际「${4:-空}」"; fi
}
run() { # run <组> <项> <说明> <命令...>：退出码 0 算过；输出进 $OUT/<项>.log，失败时带最后一行
  local g="$1" n="$2" desc="$3"; shift 3
  if "$@" > "$OUT/$n.log" 2>&1; then pass "$g" "$n" "$desc"
  else fail "$g" "$n" "$desc；$(tail -n 1 "$OUT/$n.log" 2>/dev/null | cut -c1-120)（明细 work/verify/$n.log）"; fi
}
have() { command -v "$1" >/dev/null 2>&1; }

# ---------------------------------------------------------------- package
if (cd "$PKG" && sha256sum -c MANIFEST.sha256 --quiet > "$OUT/manifest.log" 2>&1); then
  pass package manifest "交接包完整"
else
  fail package manifest "有文件对不上校验和：$(paste -sd' ' <(cut -c1-60 "$OUT/manifest.log" | head -n 4))。回到参照机重新拷贝，先核对 zip 自己的 .sha256"
fi

# ---------------------------------------------------------------- system
. /etc/os-release 2>/dev/null
os_name="$(lsb_release -ds 2>/dev/null || echo "${NAME:-?} ${VERSION_ID:-?}")"
[[ "$os_name" == "Ubuntu 26.04"* ]] && pass system os "$os_name" || fail system os "$os_name，不是 Ubuntu 26.04"
kernel_ref="$(printf '%s\n%s\n' "${KERNEL_VERSION:-0}" "$(uname -r)" | sort -V | tail -n 1)"
[ "$kernel_ref" = "$(uname -r)" ] && pass system kernel "$(uname -r)（不低于参照机 ${KERNEL_VERSION:-?}）" || fail system kernel "$(uname -r)，低于参照机 ${KERNEL_VERSION:-?}"
lsblk -r -n -o TYPE,FSTYPE 2>/dev/null | grep -q '^part crypto_LUKS' && pass system luks "crypto_LUKS 在用" || fail system luks "没检测到 crypto_LUKS"
[ -S "/run/user/$(id -u)/wayland-0" ] && pass system session "Wayland" || fail system session "没有 Wayland socket"
gpu="$(for d in /sys/class/drm/card*/device/driver; do [ -e "$d" ] && basename "$(readlink "$d")"; done 2>/dev/null | sort -u | tr '\n' ' ' | sed 's/ $//')"
echo "$gpu" | grep -qw amdgpu && pass system gpu "amdgpu（$gpu）" || { fail system gpu "驱动是「${gpu:-未识别}」，不是 amdgpu；记进 hardware-quirks.md"; }
nmcli -t -f TYPE,STATE dev 2>/dev/null | grep -q '^wifi:connected' && pass system wifi "Wi-Fi 已连接" || fail system wifi "Wi-Fi 没连上（用 USB 共享网络时属预期，记进 hardware-quirks.md）"
check system hostname "thinkbook" "$(hostname)"
check system user "${THINKBOOK_TARGET_USER:-reborn}" "$(id -un)"   # 目标机的用户名；selftest.sh 在沙箱和参照机上用环境变量覆盖成 seven
case "${LANG:-}" in zh_CN.UTF-8) pass system lang "LANG=$LANG" ;; *) fail system lang "LANG 是「${LANG:-空}」，应为 zh_CN.UTF-8（opencode 的后台进程不继承 shell 环境时属预期，在桌面终端里核对 localectl）" ;; esac
[ "$(timedatectl show -p Timezone --value 2>/dev/null)" = "Asia/Shanghai" ] && pass system timezone "Asia/Shanghai" || fail system timezone "$(timedatectl show -p Timezone --value 2>/dev/null)"

# ---------------------------------------------------------------- toolchain（两台机器共用的那份）
if [ -f "$HERE/verify-toolchain.sh" ]; then
  # verify-toolchain.sh 的行是「[PASS] 条目 说明」「[FAIL] 条目 —— 说明」；前缀「[FAIL] 」占 7 个字符
  while IFS= read -r line; do
    case "$line" in "[PASS] "*|"[FAIL] "*) ;; *) continue ;; esac
    st="${line:1:4}"; rest="${line:7}"; id="${rest%% *}"; detail=""
    case "$rest" in *" "*) detail="${rest#* }" ;; esac
    detail="${detail#—— }"
    # verify-toolchain.sh 的条目名自带组名前缀（toolchain:GCC、smoke:make），按它归组，不要再套一层；
    # 没有前缀的（fonts）归到 toolchain 组
    case "$id" in *:*) ;; *) id="toolchain:$id" ;; esac
    if [ "$st" = PASS ]; then pass "${id%%:*}" "${id#*:}" "$detail"; else fail "${id%%:*}" "${id#*:}" "$detail"; fi
  done < <(bash "$HERE/verify-toolchain.sh" 2>/dev/null | grep -E '^\[(PASS|FAIL)\]')
else
  fail toolchain script "找不到 scripts/verify-toolchain.sh"
fi

# ---------------------------------------------------------------- apt
mirrors="$(apt-cache policy 2>/dev/null | grep -oE 'https?://[^ ]+' | sed -E 's#(https?://[^/]+).*#\1#' | sort -u | tr '\n' ' ' | sed 's/ $//')"
case " $mirrors " in
  *archive.ubuntu.com*|*security.ubuntu.com*) fail apt mirrors "还有官方源：$mirrors" ;;
  *mirrors.tuna.tsinghua.edu.cn*)              pass apt mirrors "$mirrors（微软的源是 VS Code 的，属预期）" ;;
  *)                                           fail apt mirrors "没看到清华源：${mirrors:-空}" ;;
esac
[ -z "$(dpkg --audit 2>/dev/null)" ] && pass apt audit "dpkg --audit 没有输出" || fail apt audit "dpkg --audit 有输出，见 work/verify/apt-audit.log：$(dpkg --audit 2>&1 | head -n 2 | tr '\n' ' ')"
if [ -f "$WORK/install-system.log" ]; then
  if grep -qE '^(W|E):' "$WORK/install-system.log"; then
    fail apt update-warnings "install-system.log 里有 apt 的告警：$(grep -E '^(W|E):' "$WORK/install-system.log" | head -n 2 | cut -c1-100 | tr '\n' ' ')"
  else pass apt update-warnings "install-system.log 里没有 apt 的告警"; fi
else skip apt update-warnings "没有 work/install-system.log（系统层还没装，或这份日志不在）"; fi

# ---------------------------------------------------------------- shell
check shell login-shell "/bin/bash" "$(getent passwd "$USER" | cut -d: -f7)"
for t in starship fzf zoxide; do have "$t" && pass shell "$t" "$(command -v "$t")" || fail shell "$t" "找不到（系统层没装？）"; done
# 两个受管区块都要和交接包逐字节一致。desktop-align:bashrc 的 payload 文件自带首尾标记；
# thinkbook:bashrc-extras 的不带（标记是 apply-config.sh 写入时加的），所以比对时把提取出来的首尾两行去掉
for pair in "desktop-align:bashrc bashrc-managed.sh" "thinkbook:bashrc-extras bashrc-extras.sh"; do
  name="${pair% *}"; file="${pair#* }"
  got="$(sed -n "/^# >>> $name >>>\$/,/^# <<< $name <<<\$/p" "$HOME/.bashrc" 2>/dev/null)"
  [ "$name" = thinkbook:bashrc-extras ] && got="$(printf '%s\n' "$got" | sed '1d;$d')"
  if [ -n "$got" ] && [ "$got" = "$(cat "$PKG/payload/$file"; echo)" ]; then pass shell "bashrc:$name" "与交接包逐字节一致"
  else fail shell "bashrc:$name" "受管区块没落地或和交接包不一致；重跑 apply-config.sh"; fi
done
bash -n "$HOME/.bashrc" 2>/dev/null && pass shell bashrc-syntax "~/.bashrc 语法正确" || fail shell bashrc-syntax "~/.bashrc 语法错误"
if [ -f "$TC/man-zh-pages-lang-switch/materials/verify-man-lang-switch.sh" ]; then
  # 这个脚本用 bash -ic 起交互 shell 来测 man 函数。没有 tty 时 bash 会往 stderr 打「无任务控制」，它只过滤英文的那两句；
  # starship 在 TERM=dumb 下也会往 stderr 报错。opencode 的后台进程里 TERM 常是 dumb、LC_ALL 常未设（2026-12-21 演练抓到）。
  # 所以给它一个和 Ghostty 里一样的环境，它本来就是按那个环境写的：TERM=xterm-256color、LC_ALL=C.UTF-8（Ghostty snap 写死的值）。
  # HISTFILE 指到 /dev/null：它起的交互 shell 不该把 man ls 这类测试命令写进用户的 shell 历史
  run shell man "man 默认中文、第 2、3 节英文" env TERM=xterm-256color LC_ALL=C.UTF-8 HISTFILE=/dev/null bash "$TC/man-zh-pages-lang-switch/materials/verify-man-lang-switch.sh"
else skip shell man "没有 ubuntu-dev-setup（引导段没做完？）"; fi
if [ "$QUICK" = 1 ]; then skip pty bash-keys "快速模式"; else
  if timeout 240 python3 "$HERE/bash-pty-checks.py" > "$OUT/bash-pty.log" 2>&1 && grep -q '^SUMMARY passed=[0-9]* failed=0' "$OUT/bash-pty.log"; then
    pass pty bash-keys "$(grep '^SUMMARY' "$OUT/bash-pty.log")（Ctrl-R 历史、Ctrl-T 选文件、Alt-C 选目录、cat ** 触发、z、zi，都用真实按键验证）"
  else fail pty bash-keys "$(grep '^SUMMARY' "$OUT/bash-pty.log" 2>/dev/null || echo 没跑完)；明细 work/verify/bash-pty.log，多半是 ~/.bashrc 没加载到"; fi
fi

# ---------------------------------------------------------------- gnome（apply-config.sh 落地的 GNOME 设置，逐个键和参照机登记的值比）
if [ -f "$PKG/payload/gsettings.txt" ]; then
  n_keys=0; bad_keys=""
  while IFS='|' read -r schema key value; do
    case "$schema" in '#'*) continue ;; esac
    [ -n "$key" ] || continue
    n_keys=$((n_keys + 1))
    [ "$(gsettings get "$schema" "$key" 2>/dev/null)" = "$value" ] || bad_keys="$bad_keys $key"
  done < "$PKG/payload/gsettings.txt"
  if [ -z "$bad_keys" ]; then pass gnome settings "$n_keys 个键与参照机登记的值一致（payload/gsettings.txt：工作区切换键、Super+A、Super 单按、配色）"
  else fail gnome settings "和参照机不一致的键：$bad_keys；回到桌面后重跑 bash scripts/apply-config.sh --gnome-only"; fi
else skip gnome settings "没有 payload/gsettings.txt（交接包不完整）"; fi

# ---------------------------------------------------------------- terminal（需要 ubuntu-dev-setup 和 Ghostty）
if [ ! -d "$TC" ]; then
  for n in ghostty paste-keybind font-fallback split-focus; do skip terminal "$n" "没有 ubuntu-dev-setup"; done
else
  run terminal ghostty "Ghostty 的 snap、classic、是默认终端" bash "$TC/ghostty-replace-ptyxis-default-terminal/materials/verify-ghostty-setup.sh"
  run terminal paste-keybind "粘贴键位统一到 Ctrl+Shift+V" bash "$TC/ghostty-paste-keybind-unify-ctrl-shift-v/materials/verify-paste-keybind.sh"
  run terminal font-fallback "字体回退规则在，含中文的行不会变黑" bash "$TC/ghostty-snap-font-fallback-blank-row/materials/verify-font-fallback.sh"
  run terminal split-focus "Ctrl+Alt+方向键归 Ghostty 的分屏焦点" bash "$TC/ghostty-split-focus-gnome-ctrl-alt-arrow/materials/verify-split-focus.sh"
fi

# ---------------------------------------------------------------- nvim
check nvim version "NVIM v${NVIM_VERSION:-?}" "$(nvim --version 2>/dev/null | head -n 1)"
check nvim vim-is-nvim "NVIM v${NVIM_VERSION:-?}" "$(vim --version 2>/dev/null | head -n 1)"
same=0; differ=""
while IFS= read -r rel; do
  if cmp -s "$PKG/payload/nvim/$rel" "$HOME/.config/nvim/$rel"; then same=$((same + 1)); else differ="$differ $rel"; fi
done < <(cd "$PKG/payload/nvim" 2>/dev/null && find . -type f | sed 's|^\./||')
[ -z "$differ" ] && [ "$same" -gt 0 ] && pass nvim config-identical "$same 个文件与交接包逐字节一致" || fail nvim config-identical "不一致：${differ:-（payload/nvim 不存在）}；重跑 apply-config.sh，再跑 bootstrap-nvim.sh"
LOCK_COMMIT="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["lazy.nvim"]["commit"])' "$PKG/payload/nvim/lazy-lock.json" 2>/dev/null)"
check nvim lazy-commit "${LOCK_COMMIT:0:7}" "$(git -C "$HOME/.local/share/nvim/lazy/lazy.nvim" rev-parse HEAD 2>/dev/null | cut -c1-7)"
want_parsers="$(python3 -c '
import re, sys
t = open(sys.argv[1]).read(); b = re.search(r"ensure_installed\s*=\s*\{(.*?)\n\s*\}", t, re.S).group(1)
print(len(re.findall(r"^\s*\"([a-z_]+)\"\s*,?\s*$", b, re.M)))' "$PKG/payload/nvim/lua/plugins/treesitter.lua" 2>/dev/null)"
have_parsers="$(ls "$HOME/.local/share/nvim/lazy/nvim-treesitter/parser" 2>/dev/null | grep -c '\.so$')"
check nvim parsers "$want_parsers" "$have_parsers"
if [ "$QUICK" = 1 ]; then skip nvim checks "快速模式"; skip nvim pty-completion "快速模式"; else
  rm -rf "$OUT/nvim-checks-work" "$OUT/nvim-checks.txt"
  NVIM_CHECKS_SCRIPT="$HERE/nvim-checks.lua" NVIM_CHECKS_WORK="$OUT/nvim-checks-work" NVIM_CHECKS_REPORT="$OUT/nvim-checks.txt" \
    timeout 330 nvim --headless -i NONE -c "lua dofile(os.getenv('NVIM_CHECKS_SCRIPT'))" > "$OUT/nvim-checks.log" 2>&1
  if grep -q '^SUMMARY passed=[0-9]* failed=0$' "$OUT/nvim-checks.txt" 2>/dev/null; then
    pass nvim checks "$(grep '^SUMMARY' "$OUT/nvim-checks.txt")（C 的补全、诊断、跳转、格式化等端到端）"
  else fail nvim checks "$(grep -hE '^FAIL|^SUMMARY|E[0-9]{3}' "$OUT/nvim-checks.txt" "$OUT/nvim-checks.log" 2>/dev/null | sed 's/^[^:]*://' | cut -c1-110 | head -n 2 | tr '\n' ' ')"; fi
  rm -rf "$OUT/nvim-checks-work"
  if timeout 150 python3 "$HERE/nvim-pty-completion.py" > "$OUT/nvim-pty.log" 2>&1 && grep -q '^PASS' "$OUT/nvim-pty.log"; then
    pass nvim pty-completion "$(grep '^PASS' "$OUT/nvim-pty.log" | cut -c1-100)"
  else fail nvim pty-completion "$(grep -v '^$' "$OUT/nvim-pty.log" 2>/dev/null | tail -n 1 | cut -c1-110)；多半是语言服务器没装上或还没启动完"; fi
fi

# ---------------------------------------------------------------- fonts
if fc-list :lang=zh family 2>/dev/null | grep -q 'Noto Sans CJK SC'; then pass fonts noto-cjk "fc-list 里有 Noto Sans CJK SC"; else fail fonts noto-cjk "没有 Noto Sans CJK SC（装 fonts-noto-cjk）"; fi

# ---------------------------------------------------------------- opencode（引导段 bootstrap.sh 放的东西；没有就整组跳过）
# opencode:mcp 的判定：verify-mcp-secrets.sh 以非 0 退出时，按这台机器的实际情况放行已知的例外，还剩别的 FAIL 行才算没通过。
# 独立成函数是为了 selftest.sh 能拿构造的日志单独验它（做法同 selftest.sh 的 guard_snapshot）。
# 打印放行了什么（或剩下的问题），退出码 0 = 只剩已知例外
mcp_judge() { # mcp_judge <mcp.log> <opencode.json>
  local log="$1" cfg="$2" fails rest known="" off
  fails="$(sed 's/\x1b\[[0-9;]*m//g' "$log" 2>/dev/null | grep -E '^\s*FAIL ' || true)"
  # 装了 VMark 的机器上，verify-mcp-secrets.sh 必然报一项 FAIL：VMark 只认明文留在 opencode.json 里的令牌
  # （opencode-config/opencode-vmark-mcp-integration 的 SOP）。失败只有这一项时不算失败
  if command -v vmark-mcp-server >/dev/null 2>&1 && printf '%s\n' "$fails" | grep -q 'VMARK_MCP_TOKEN'; then
    fails="$(printf '%s\n' "$fails" | grep -v 'VMARK_MCP_TOKEN')"; known="$known；VMark 的明文令牌（这台机器装了 VMark，opencode-config/opencode-vmark-mcp-integration）"
  fi
  # MiniMax 的 MCP 停用时，它的 Key 可以不放（设计文档 6.3；bootstrap.sh 生成 opencode.json 时把 MiniMax 标成 disabled: true）。
  # verify-mcp-secrets.sh 只看 {file:} 引用的文件在不在，不看那一项停没停，所以「minimax-api-key 不存在」的行在这里放行
  # （同一个文件被 MCP 和 providers.minimax-cn 各引用一次，是两行）。文件在但是空的、仍是明文、别的文件不存在、MCP 连接失败，照旧算没通过
  off="$(python3 -c 'import json, sys
c = json.load(open(sys.argv[1], encoding="utf-8"))
print("1" if ((c.get("mcp") or {}).get("servers") or {}).get("MiniMax", {}).get("disabled") is True else "0")' "$cfg" 2>/dev/null || echo 0)"
  if [ "$off" = 1 ] && printf '%s\n' "$fails" | grep -qE '引用的文件不存在：.*minimax-api-key$'; then
    fails="$(printf '%s\n' "$fails" | grep -vE '引用的文件不存在：.*minimax-api-key$')"; known="$known；MiniMax 已停用，它的 Key 文件 minimax-api-key 没放"
  fi
  # 第 [2] 段的汇总行「存在明文密钥或失效引用」自己不算：真有问题的话，它上面一定还有一行具体的
  rest="$(printf '%s\n' "$fails" | grep -v '存在明文密钥或失效引用')"
  if [ -n "$rest" ]; then printf '%s\n' "$rest"; return 1; fi
  if [ -z "$known" ]; then printf '%s\n' "（日志里没有具体的 FAIL 行，但 verify-mcp-secrets.sh 以非 0 退出）"; return 1; fi
  printf '%s\n' "${known#；}"
}
# opencode --version 的输出是「opencode v2.6.6」，只比 v 后面的版本号
check opencode version "v${OPENCODE_VERSION:-?}" "$(opencode --version 2>/dev/null | sed -n 's/^opencode //p')"
if [ ! -d "$HOME/.config/opencode" ]; then
  for n in service config:AGENTS.md config:cli.json config:json skills auth mcp plugins; do skip opencode "$n" "~/.config/opencode 不存在（引导段没做；沙箱演练时属预期）"; done
else
# opencode service status 在服务没起时也返回 0（只打印 stopped），所以看输出，不看退出码
if have opencode; then
  oc_st="$(opencode service status 2>&1 || true)"
  case "$oc_st" in
    http*://*) pass opencode service "后台服务在跑（$oc_st）" ;;
    *)         fail opencode service "后台服务没起来（${oc_st:-没有输出}）：执行 opencode service status，看 opencode-config/AGENTS.md 的「架构与文件」" ;;
  esac
else fail opencode service "找不到 opencode 命令"; fi
for f in AGENTS.md cli.json; do
  cmp -s "$PKG/payload/opencode/$f" "$HOME/.config/opencode/$f" 2>/dev/null && pass opencode "config:$f" "与交接包一致" || fail opencode "config:$f" "不一致或不存在；引导段 bootstrap.sh 第 7 步"
done
oc_json="$HOME/.config/opencode/opencode.json"
if [ "$(stat -c %a "$oc_json" 2>/dev/null)" != 600 ]; then fail opencode config:json "opencode.json 权限是 $(stat -c %a "$oc_json" 2>/dev/null || echo 无)，应为 600"
elif grep -q '"vmark"' "$oc_json" 2>/dev/null; then
  if command -v vmark-mcp-server >/dev/null 2>&1; then pass opencode config:json "opencode.json 600；这台机器装了 VMark，留着 mcp.vmark 属预期"
  else fail opencode config:json "opencode.json 还留着 mcp.vmark，而这台机器不装 VMark（会让 MCP 连接报错）：bootstrap.sh 第 7 步应去掉它"; fi
else pass opencode config:json "opencode.json 权限 600，不含 mcp.vmark"; fi
skills_have="$(ls -1 "$HOME/.agents/skills" 2>/dev/null | wc -l)"
check opencode skills "${SKILLS_COUNT:-?} 个技能目录" "$skills_have 个技能目录"
if have opencode && [ -n "$(opencode auth list 2>/dev/null | grep -vE '^\s*$' | head -n 1)" ]; then pass opencode auth "auth list 有条目"; else fail opencode auth "没有登录任何 provider：用户运行 opencode auth login 或放 API Key；认证失败先看 opencode auth list"; fi
if [ -f "$UDS/opencode-config/opencode-mcp-secret-file-setup/materials/verify-mcp-secrets.sh" ]; then
  # 先看日志再判，只记一次状态。哪些 FAIL 算这台机器上的已知例外（VMark 的明文令牌、停用的 MiniMax 的 Key 文件没放），见 mcp_judge
  if bash "$UDS/opencode-config/opencode-mcp-secret-file-setup/materials/verify-mcp-secrets.sh" --check-mcp > "$OUT/mcp.log" 2>&1; then
    pass opencode mcp "MCP 与密钥文件自检通过"
  else
    mcp_known="$(mcp_judge "$OUT/mcp.log" "$oc_json")"
    if [ $? -eq 0 ]; then
      pass opencode mcp "MCP 与密钥文件自检只报了已知例外：$mcp_known"
    else
      fail opencode mcp "MCP 与密钥文件自检未通过：$(sed 's/\x1b\[[0-9;]*m//g' "$OUT/mcp.log" 2>/dev/null | grep -E '^FAIL:' | head -n 1)（明细 work/verify/mcp.log）"
    fi
  fi
else skip opencode mcp "没有 ubuntu-dev-setup"; fi
if [ -f "$HOME/.config/opencode/plugins/prompt-undo/grouping.test.ts" ]; then
  run opencode plugins "prompt-undo 插件自检" node --test "$HOME/.config/opencode/plugins/prompt-undo/grouping.test.ts"
else skip opencode plugins "没有 prompt-undo 插件（可选）"; fi
fi

# ---------------------------------------------------------------- proxy（需要 ubuntu-dev-setup；不碰 secret，verify-chain.py 自己读）
if [ ! -d "$UDS/clash-verge-config" ]; then
  for n in running tun rules github; do skip proxy "$n" "没有 ubuntu-dev-setup"; done
else
  pgrep -f 'verge-mihomo|clash-verge' >/dev/null 2>&1 && pass proxy running "Clash Verge 在跑" || fail proxy running "Clash Verge 没在跑：让用户打开它（B-2 步骤 1）"
  ip link show Meta >/dev/null 2>&1 && pass proxy tun "TUN 网卡 Meta 存在" || fail proxy tun "没有 Meta 网卡：TUN 模式没开，或服务模式没装"
  if pgrep -f 'verge-mihomo|clash-verge' >/dev/null 2>&1 && ip link show Meta >/dev/null 2>&1; then
    # 规则要真比对：verify-chain.py 只打印链路日志、永远以 0 退出，拿它的退出码当判定的话，忘了点「重新激活订阅」也能过
    # （2026-12-21 第 6 步写 B-2 的文档时发现）。它的输出另存成 work/verify/proxy-chain.log，给 B-2 的人看链路
    run proxy rules "/rules 前两条是 DIRECT（ubuntu.com、tuna.tsinghua.edu.cn），最后一条是 Match" python3 "$HERE/clash-rules-check.py"
    python3 "$UDS/clash-verge-config/apt-tun-direct-rule-tuna-mirror/materials/verify-chain.py" > "$OUT/proxy-chain.log" 2>&1 || true
  else skip proxy rules "Clash 没在跑，链路验证没有意义"; fi
fi
code="$(curl -s -o /dev/null -w '%{http_code}' -m 15 https://github.com 2>/dev/null || true)"
check proxy github "200" "$code"

# ---------------------------------------------------------------- github（需要用户已配好密钥和仓库）
if [ ! -d "$HOME/Dev/c-systems-12weeks/.git" ]; then
  skip github ssh "学习仓库还没克隆（B-5 没做完）"; skip github repo "学习仓库还没克隆（B-5 没做完）"
else
  if timeout 30 ssh -o BatchMode=yes -T git@github.com > "$OUT/ssh-t.log" 2>&1 || grep -q 'successfully authenticated' "$OUT/ssh-t.log"; then
    [ -f "$OUT/ssh-t.log" ] && grep -q 'successfully authenticated' "$OUT/ssh-t.log" && pass github ssh "ssh -T 认证成功" || fail github ssh "$(head -n 1 "$OUT/ssh-t.log" | cut -c1-100)；22 端口不通就换 ssh.github.com 的 443"
  else fail github ssh "连不上：$(head -n 1 "$OUT/ssh-t.log" 2>/dev/null | cut -c1-100)"; fi
  run github repo "学习仓库在，远端可达" git -C "$HOME/Dev/c-systems-12weeks" ls-remote --heads origin
fi

# ---------------------------------------------------------------- ime（需要 ubuntu-dev-setup 和图形会话）
if [ ! -f "$UDS/ime-voice/install.sh" ]; then
  for n in check test; do skip ime "$n" "没有 ubuntu-dev-setup"; done
elif [ -z "${DISPLAY:-}" ] && [ -z "${WAYLAND_DISPLAY:-}" ]; then
  for n in check test; do skip ime "$n" "没有图形会话（opencode 的后台进程里常见）。在桌面终端里跑：cd ~/Dev/env/ubuntu-dev-setup/ime-voice && ./install.sh check && ./install.sh test"; done
else
  run ime check "./install.sh check 通过" bash -c "cd '$UDS/ime-voice' && timeout 120 ./install.sh check"
  run ime test "./install.sh test 的自动部分通过" bash -c "cd '$UDS/ime-voice' && timeout 300 ./install.sh test"
fi

# ---------------------------------------------------------------- 报告
{
  echo "# 关卡四：验收报告"
  echo
  echo "生成于 $(date '+%Y-%m-%d %H:%M:%S')，$( [ "$QUICK" = 1 ] && echo '快速模式' || echo '全量' )。主机 $(hostname)，$(lsb_release -ds 2>/dev/null)。"
  echo
  n_pass="$(printf '%s\n' "${ROWS[@]}" | grep -c '|PASS|')"; n_fail="$(printf '%s\n' "${ROWS[@]}" | grep -c '|FAIL|')"; n_skip="$(printf '%s\n' "${ROWS[@]}" | grep -c '|SKIP|')"
  echo "通过 $n_pass，失败 $n_fail，跳过 $n_skip。"
  echo
  echo "| 组 | 项 | 状态 | 说明 |"; echo "| --- | --- | --- | --- |"
  for r in "${ROWS[@]}"; do IFS='|' read -r g n s d <<<"$r"; printf '| `%s` | `%s` | %s | %s |\n' "$g" "$n" "$s" "${d//|/\\|}"; done
  echo
  echo "## 需要用户亲眼确认的"
  echo
  echo "| # | 检查 | 确认 |"; echo "| --- | --- | --- |"
  i=1; while IFS= read -r item; do printf '| %s | %s |  |\n' "$i" "$item"; i=$((i + 1)); done <<'EOF'
重启一次：输磁盘口令，登录，输入法和 Clash Verge 自己起来；opencode 在终端里启动后能正常对话（它不开机自启，参照机也一样）
中文输入：Ghostty、Firefox、Neovim 里打中文，候选框位置正确
Ghostty：opencode 里 Shift+Enter 换行；Ctrl+Shift+V 粘贴；含中文的行没有整行变黑
Neovim：打开一个 .c 文件，有补全、诊断，保存时格式化
VS Code：能打开学习仓库，一个 .c 文件有补全和诊断
扬声器、麦克风、亮度调节、合盖休眠再唤醒；唤醒之后 Wi-Fi 自动重连
外接显示器（有条件）
opencode：发一句话有回复；锁屏再解锁之后还正常
EOF
  echo
  echo "有 FAIL 的按 reference/troubleshooting.md 处理，一次只改一处，改完重跑。"
} > "$REPORT"

echo
echo "报告：$REPORT"
if [ "${#FAILED[@]}" -gt 0 ]; then printf '没过 %d 项：' "${#FAILED[@]}"; printf '%s ' "${FAILED[@]}"; echo; exit 1; fi
echo "全部通过（SKIP 不算）。把报告里的「需要用户亲眼确认的」8 项逐条念给用户。"
