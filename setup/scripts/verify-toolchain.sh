#!/usr/bin/env bash
# 两台机器共用的工具链基线检查（只读）。参照机和目标机跑的是同一份（设计文档 1.2、附录 B、5.8）。
#   bash scripts/verify-toolchain.sh             版本检查 + 冒烟测试
#   bash scripts/verify-toolchain.sh --versions  只做版本检查
#   bash scripts/verify-toolchain.sh --dump      只打印本机各工具的版本（pack.sh 生成 versions.env 时用）
#
# 版本以 payload/versions.env 为准，它是 pack.sh 在参照机上用本脚本的 --dump 生成的，
# 所以两边的提取方式是同一段代码。比较的是上游版本（不含 - 之后的发行版修订号）：
# apt 的安全更新会让修订号不同，那不算不一致。python3 和 clangd 只比主.次。
# 版本表里值为空的工具（参照机上没装的）只验装了没。2026-12-22 起 ltrace、ninja、pkg-config、ab 在参照机上装齐并登记了版本
# （附录 E 第 8 条），版本表里没有空值，这几个也比对。
# Firefox 例外（2026-12-30 起）：只记录、不比对，装没装都算过。它是 snap，会自己升级，两台机器各升各的，精确比对没有意义
# （目标机 2026-12-29 验收时就因为 154 对 160 报了 FAIL）；之后两台机器都换成了 Brave 和 Edge，参照机上已经没有 Firefox。
#
# 冒烟测试的临时程序只建在 mktemp -d 里，退出时删掉。不碰任何现有文件。
# 退出码：有 FAIL 就是 1。输出每行「[状态] 项目 说明」，verify.sh 直接读这个格式。

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG="$(cd "$HERE/.." && pwd)"
export PATH="$HOME/.local/bin:$HOME/.local/go/bin:$HOME/go/bin:$PATH"

MODE="${1:-all}"
PASS=0; FAIL=0; FAILED=()
ok()   { PASS=$((PASS + 1)); printf '[PASS] %s%s\n' "$1" "${2:+ $2}"; }
bad()  { FAIL=$((FAIL + 1)); FAILED+=("$1"); printf '[FAIL] %s%s\n' "$1" "${2:+ —— $2}"; }
upstream() { printf '%s' "${1%%-*}"; }        # 去掉 - 之后的发行版修订号
major_minor() { printf '%s' "${1}" | cut -d. -f1,2; }
finish() {
  echo
  echo "通过 $PASS，失败 $FAIL"
  if [ "$FAIL" -gt 0 ]; then printf '没过的项：'; printf '%s ' "${FAILED[@]}"; echo; return 1; fi
  return 0
}

# ---------------------------------------------------------------------------
# 各工具的版本探测。--dump 原样输出；检查时逐项和 versions.env 比
probe() {
  # gcc 15 起 -dumpversion 只给主版本号，要完整版本用 -dumpfullversion
  p GCC         "$(gcc -dumpfullversion 2>/dev/null)"
  p GXX         "$(g++ -dumpfullversion 2>/dev/null)"
  p MAKE        "$(make --version 2>/dev/null | awk 'NR==1{print $3}')"
  p GDB         "$(gdb --version 2>/dev/null | awk 'NR==1{print $NF}')"
  p VALGRIND    "$(valgrind --version 2>/dev/null | vnum)"
  p STRACE      "$(strace --version 2>/dev/null | head -n 2 | vnum)"
  p LTRACE      "$(ltrace --version 2>/dev/null | head -n 2 | vnum)"
  p BINUTILS    "$(objdump --version 2>/dev/null | awk 'NR==1{print $NF}')"
  p CMAKE       "$(cmake --version 2>/dev/null | awk 'NR==1{print $3}')"
  p NINJA       "$(ninja --version 2>/dev/null)"
  p PKG_CONFIG  "$(pkg-config --version 2>/dev/null)"
  p GIT         "$(git --version 2>/dev/null | awk '{print $3}')"
  p GH          "$(gh --version 2>/dev/null | vnum)"
  p PYTHON      "$(python3 --version 2>/dev/null | awk '{print $2}')"
  p CURL        "$(curl --version 2>/dev/null | awk 'NR==1{print $2}')"
  p CLANGD      "$(clangd --version 2>/dev/null | vnum)"
  p NVIM        "$(nvim --version 2>/dev/null | awk 'NR==1{print $2}' | tr -d v)"
  p STARSHIP    "$(starship --version 2>/dev/null | awk 'NR==1{print $2}')"
  p FZF         "$(fzf --version 2>/dev/null | awk '{print $1}')"
  p ZOXIDE      "$(zoxide --version 2>/dev/null | awk '{print $2}')"
  p GHOSTTY     "$(ghostty +version 2>/dev/null | awk 'NR==1{print $NF}' | tr -d v)"
  p NODE        "$(node --version 2>/dev/null | tr -d v)"
  p NPM         "$(npm --version 2>/dev/null)"
  p OPENCODE    "$(opencode --version 2>/dev/null | awk '{print $2}' | tr -d v)"
  p UV          "$(uv --version 2>/dev/null | awk '{print $2}')"
  p GO          "$(go version 2>/dev/null | awk '{print $3}' | sed 's/^go//')"
  p GOPLS       "$(gopls version 2>/dev/null | awk '{print $NF}' | tr -d v)"
  # 用户层的五个二进制（install-user.sh 装的）。版本号的格式和 install-user.sh 的期望一致：shfmt 去掉 v，marksman 是日期
  p RUFF        "$(ruff --version 2>/dev/null | awk '{print $2}')"
  p STYLUA      "$(stylua --version 2>/dev/null | awk '{print $2}')"
  p SHFMT       "$(shfmt --version 2>/dev/null | tr -d v)"
  p MARKSMAN    "$(marksman --version 2>/dev/null)"
  p TAPLO       "$(taplo --version 2>/dev/null | awk '{print $2}')"
  p FCITX5      "$(dpkg-query -W -f='${Version}' fcitx5 2>/dev/null)"
  p WETYPEX     "$(dpkg-query -W -f='${Version}' fcitx5-wetypex 2>/dev/null)"
  p WOWTYPE     "$(dpkg-query -W -f='${Version}' wowtype 2>/dev/null)"
  p CLASH_VERGE "$(dpkg-query -W -f='${Version}' clash-verge 2>/dev/null)"
  p APACHE_BENCH "$(ab -V 2>/dev/null | grep -oE 'Version [0-9.]+' | awk '{print $2}')"
  p MANPAGES_DEV "$(dpkg-query -W -f='${Version}' manpages-dev 2>/dev/null)"
  p MANPAGES_ZH "$(dpkg-query -W -f='${Version}' manpages-zh 2>/dev/null)"
  p FIREFOX     "$(snap list firefox 2>/dev/null | awk 'NR==2{print $2}')"
}
p() { printf '%s=%s\n' "$1" "$2"; }
vnum() { grep -oE '[0-9]+(\.[0-9]+)+' | head -n 1; }   # 一行输出里第一个版本样式的数字串

if [ "$MODE" = --dump ]; then probe; exit 0; fi

# ---------------------------------------------------------------------------
# 版本检查
check_one() { # check_one <项目名> <比较方式 exact|minor|full|record> <显示名>。期望值读 versions.env 里的 <项目名>_VERSION
  local id="$1" how="$2" label="$3" want have
  eval "want=\"\${${id}_VERSION:-}\""
  eval "have=\"\$PROBE_$id\""
  # record：只记录本机装的是什么版本，装没装都算过（见文件头的 Firefox 例外）
  if [ "$how" = record ]; then ok "toolchain:$id" "${have:-未装}（可选，只记录、不比对）"; return; fi
  if [ -z "$have" ]; then bad "toolchain:$id" "没装或不可用（参照机：${want:-未登记}）"; return; fi
  if [ -z "$want" ]; then ok "toolchain:$id" "$have（参照机未登记版本，只验了装了没）"; return; fi
  local w h
  case "$how" in
    minor) w="$(major_minor "$want")"; h="$(major_minor "$have")" ;;   # 只比主.次（apt 的修订号会变）
    full)  w="$want"; h="$have" ;;                                      # 整串相等（版本号是日期的 marksman：upstream 会在第一个 - 处截断）
    *)     w="$(upstream "$want")"; h="$(upstream "$have")" ;;         # 去掉 - 之后的发行版修订号
  esac
  if [ "$w" = "$h" ]; then ok "toolchain:$id" "$have"
  else bad "toolchain:$id" "本机 $have，参照机 $want。两边都跑过 apt-get full-upgrade 之后再比；仍不同就记进 env-baseline.md"; fi
}

while IFS='=' read -r k v; do eval "PROBE_$k=\"\$v\""; done < <(probe)

if [ -f "$PKG/payload/versions.env" ]; then
  . "$PKG/payload/versions.env"
else
  echo "[FAIL] package:versions —— 找不到 $PKG/payload/versions.env"; FAIL=$((FAIL + 1)); FAILED+=("package:versions")
fi

check_one GCC exact gcc;            check_one GXX exact g++
check_one MAKE exact make;          check_one GDB exact gdb
check_one VALGRIND exact valgrind;  check_one STRACE exact strace
check_one LTRACE exact ltrace;      check_one BINUTILS exact binutils
check_one CMAKE exact cmake;        check_one NINJA exact ninja
check_one PKG_CONFIG exact pkg-config
check_one GIT exact git;            check_one GH exact gh
check_one PYTHON minor python3;     check_one CURL exact curl
check_one CLANGD minor clangd
check_one NVIM exact nvim;          check_one STARSHIP exact starship
check_one FZF exact fzf;            check_one ZOXIDE exact zoxide
check_one GHOSTTY exact ghostty;    check_one NODE exact node
check_one NPM exact npm;            check_one OPENCODE exact opencode
check_one UV exact uv;              check_one GO exact go
check_one GOPLS exact gopls
check_one RUFF exact ruff;          check_one STYLUA exact stylua
check_one SHFMT exact shfmt;        check_one MARKSMAN full marksman
check_one TAPLO exact taplo
check_one FCITX5 exact fcitx5;      check_one WETYPEX exact wetypex
check_one WOWTYPE exact wowtype;    check_one CLASH_VERGE exact clash-verge
check_one APACHE_BENCH exact ab
check_one MANPAGES_DEV exact manpages-dev; check_one MANPAGES_ZH exact manpages-zh
check_one FIREFOX record firefox

# 只验存在的几个
for c in tmux rg fdfind batcat; do command -v "$c" >/dev/null 2>&1 && ok "toolchain:$c" "" || bad "toolchain:$c" "没装"; done
if fc-list :lang=zh family 2>/dev/null | grep -q 'Noto Sans CJK SC'; then ok fonts noto-cjk; else bad fonts "fc-list 里没有 Noto Sans CJK SC（装 fonts-noto-cjk）"; fi

[ "$MODE" = --versions ] && { finish; exit $?; }

FAIL_BEFORE_SMOKE="$FAIL"
# ---------------------------------------------------------------------------
# 冒烟测试（5.8 的 toolchain 组）：每个工具真的用一次
SMOKE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/verify-toolchain.XXXXXX")"
trap 'rm -rf "$SMOKE_DIR"' EXIT
T="$SMOKE_DIR"
smoke_one() { # smoke_one <名> <函数>：函数返回 0 算过。函数把说明写进 WHY，经文件传出来（函数在子 shell 里跑）
  local name="$1" rc why
  ( cd "$T" && "$2"; rc=$?; printf '%s' "${WHY:-}" > ".why.$name"; exit $rc ); rc=$?
  why="$(cat "$T/.why.$name" 2>/dev/null)"
  if [ "$rc" = 0 ]; then ok "smoke:$name" "$why"; else bad "smoke:$name" "${why:-失败}（源文件留在 $T）"; fi
}

sm_make() {
  cat > main.c <<'EOF'
#include <stdio.h>
#include "util.h"
int answer = 42;
int main(void) { printf("%d\n", add(1, 2)); printf("%d\n", answer); return 0; }
EOF
  printf 'int add(int a, int b);\n' > util.h
  printf '#include "util.h"\nint add(int a, int b) { return a + b; }\n' > util.c
  printf 'CC ?= gcc\nCFLAGS ?= -Wall -Wextra -O0 -g\nprog: main.o util.o\n\t$(CC) $(CFLAGS) -o $@ $^\n%%.o: %%.c util.h\n\t$(CC) $(CFLAGS) -c $<\nclean:\n\trm -f prog *.o\n' > Makefile
  make -s clean >/dev/null; WHY="多文件用 make 构建通过"
  make -s >/dev/null && [ "$(./prog)" = "$(printf '3\n42')" ]
}
sm_asan_run() {
  printf '#include <stdio.h>\n#include <stdlib.h>\nint main(void) { int *a = malloc(4 * sizeof *a); for (int i = 0; i < 4; i++) a[i] = i; printf("%%d\\n", a[3]); free(a); return 0; }\n' > san.c
  WHY="正常程序带 -Wall -Wextra -Werror -fsanitize=address,undefined 编译运行"
  gcc -Wall -Wextra -Werror -fsanitize=address,undefined -g san.c -o san && [ "$(./san)" = 3 ]
}
sm_asan_catch() {
  printf '#include <stdlib.h>\nint main(void) { char *p = malloc(8); p[8] = 1; return p[8]; }\n' > oob.c
  WHY="故意堆越界的程序被 ASan 报出来"
  gcc -fsanitize=address -g -fno-omit-frame-pointer oob.c -o oob 2>/dev/null
  ! ./oob >out.txt 2>&1; grep -q 'AddressSanitizer' out.txt
}
sm_tsan() {
  # 先握手、再各写一次。不能写成「主线程建完线程立刻写」：那两次写入之间主线程没有任何同步操作，TSan 给它的写入盖的
  # 时间戳和建线程时是同一个，工作线程回头看会以为那次写入发生在我开始之前，于是漏报——哪个线程先写看调度，
  # 2026-12-21 在参照机上实测 12 次漏 2 次。握一次手之后两边的时钟都前进过，之后的两次写入谁先谁后都判得出并发（30 次 30 中）
  cat > race.c <<'EOF'
#include <pthread.h>
#include <stdio.h>
int shared = 0;
static pthread_mutex_t m = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t cv = PTHREAD_COND_INITIALIZER;
static int started = 0;
static void *worker(void *arg) {
  (void)arg;
  pthread_mutex_lock(&m); started = 1; pthread_cond_signal(&cv); pthread_mutex_unlock(&m);
  shared = 1;
  return NULL;
}
int main(void) {
  pthread_t t;
  pthread_create(&t, NULL, worker, NULL);
  pthread_mutex_lock(&m);
  while (!started) pthread_cond_wait(&cv, &m);
  pthread_mutex_unlock(&m);
  shared = 2;
  pthread_join(t, NULL);
  printf("%d\n", shared);
  return 0;
}
EOF
  WHY="带 pthread 的小程序用 -fsanitize=thread 编译运行，故意的数据竞争被报出来"
  # 认准「data race」的报告。只查 ThreadSanitizer 这个词不行：启动失败时的 FATAL 也带着它
  gcc -fsanitize=thread -g race.c -o race -pthread && ! ./race >out.txt 2>&1 && grep -q 'WARNING: ThreadSanitizer: data race' out.txt
}
sm_valgrind() {
  printf '#include <stdlib.h>\nint main(void) { char *p = malloc(64); p[0] = 1; return p[0]; }\n' > leak.c
  WHY="valgrind --leak-check=full 报出一个故意泄漏的程序"
  gcc -g leak.c -o leak || return 1
  valgrind --leak-check=full --error-exitcode=42 ./leak >out.txt 2>&1
  grep -qE 'definitely lost: [1-9][0-9,]* bytes' out.txt
}
sm_gdb() {
  sm_make >/dev/null 2>&1 || return 1
  WHY="gdb --batch 在 main 下断点并打印变量"
  out="$(gdb --batch -ex 'break main' -ex run -ex 'print answer' -ex continue ./prog 2>&1)" && printf '%s' "$out" | grep -q 'Breakpoint 1, main' && printf '%s' "$out" | grep -q ' = 42'
}
sm_strace() {
  sm_make >/dev/null 2>&1 || return 1
  WHY="strace 跟到一次 write 系统调用"
  strace -e trace=write -o strace.txt ./prog >/dev/null 2>&1; grep -q 'write(1,' strace.txt
}
sm_cmake() {
  sm_make >/dev/null 2>&1 || return 1
  printf 'cmake_minimum_required(VERSION 3.16)\nproject(smoke C)\nadd_executable(smoke main.c util.c)\n' > CMakeLists.txt
  WHY="cmake 加 ninja 构建一个小项目"
  cmake -S . -B build -G Ninja >/dev/null 2>&1 && cmake --build build >/dev/null 2>&1 && [ "$(./build/smoke)" = "$(printf '3\n42')" ]
}
sm_ab() {
  local port=18089 i
  ss -ltn 2>/dev/null | grep -q ":$port " && port=18091
  python3 -m http.server "$port" --bind 127.0.0.1 >/dev/null 2>&1 &
  local pid=$!
  for i in 1 2 3 4 5 6 7 8 9 10; do curl -s -o /dev/null "http://127.0.0.1:$port/" && break; sleep 0.5; done
  WHY="ab 压本地端口 20 个请求"
  ab -n 20 "http://127.0.0.1:$port/" >ab.txt 2>&1; local rc=$?
  kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null
  [ "$rc" = 0 ] && grep -qE 'Complete requests: +20' ab.txt
}

smoke_one make sm_make
smoke_one asan-run sm_asan_run
smoke_one asan-catch sm_asan_catch
smoke_one tsan sm_tsan
smoke_one valgrind sm_valgrind
smoke_one gdb sm_gdb
smoke_one strace sm_strace
smoke_one cmake-ninja sm_cmake
smoke_one ab sm_ab

# 冒烟全过就清掉临时目录；有不过的留着，好查源文件和输出
trap - EXIT
if [ "$FAIL" -eq "$FAIL_BEFORE_SMOKE" ]; then rm -rf "$SMOKE_DIR"; else echo "冒烟测试的临时目录留在 $SMOKE_DIR"; fi

finish; exit $?
