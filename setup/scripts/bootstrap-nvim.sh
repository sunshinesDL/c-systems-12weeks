#!/usr/bin/env bash
# 首次引导：装插件、把 lazy.nvim 钉到参照机的提交、等语法解析器全部编译完。可重复执行。
#
# 用法：bash scripts/bootstrap-nvim.sh        （要先跑过 apply-config.sh，配置就位之后）
# 需要联网：插件的源码、解析器的源码、补全的预编译库都从 GitHub 下载。要在 B-2（代理）之后跑。
# 一般 2 到 10 分钟；网络很差时最长可能一个多小时才报出失败。
#
# 分三步，每一步都有在演练中量出来的理由：
#   1. nvim --headless "+Lazy! restore" +qa   按锁文件检出插件。只装插件，不编译解析器：
#      解析器的下载和编译是启动后异步做的，+qa 一退出任务就被杀了。
#   2. lazy.nvim 钉到参照机的提交              lazy 的 restore 不管它自己：它被留在 stable 分支的
#      最新提交上，而且下次启动时会把锁文件里自己那一项改成这个新提交。
#   3. nvim-bootstrap.lua                     让 Neovim 呆到所有解析器都能加载了再退出。
#
# 终端只打每个阶段的结果；Neovim 和 git 的输出追加在 work/bootstrap-nvim.log 里。

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PAYLOAD="$HERE/payload"
LOG="$HERE/work/bootstrap-nvim.log"
mkdir -p "$HERE/work"; touch "$LOG"

export PATH="$HOME/.local/bin:$HOME/.local/go/bin:$HOME/go/bin:$PATH"
NVIM_BIN="$(command -v nvim || true)"
[ -n "$NVIM_BIN" ] || { echo "找不到 nvim：先让用户跑 sudo bash scripts/install-system.sh" >&2; exit 1; }
[ -f "$HOME/.config/nvim/init.lua" ] || { echo "~/.config/nvim/init.lua 不存在：先跑 apply-config.sh" >&2; exit 1; }

# 插件数据目录按 Neovim 的规则直接算，不要为了查它去启动一次 Neovim：
# 在全新环境里，第一次启动本身就会触发插件安装，输出和结果都没法用。
if [ -n "${XDG_DATA_HOME:-}" ]; then DATA_DIR="$XDG_DATA_HOME/nvim"; else DATA_DIR="$HOME/.local/share/nvim"; fi
LAZY_DIR="$DATA_DIR/lazy/lazy.nvim"
LOCK_COMMIT="$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["lazy.nvim"]["commit"])' "$PAYLOAD/nvim/lazy-lock.json")"
EXPECTED_PARSERS="$(python3 -c '
import re, sys
text = open(sys.argv[1]).read()
block = re.search(r"ensure_installed\s*=\s*\{(.*?)\n\s*\}", text, re.S).group(1)
print(len(re.findall(r"^\s*\"([a-z_]+)\"\s*,?\s*$", block, re.M)))' "$PAYLOAD/nvim/lua/plugins/treesitter.lua")"

# say 同时写到终端和日志；其余命令的输出一律进日志
say() { printf '%s\n' "$*" | tee -a "$LOG"; }
log() { printf '\n==> [%s] %s\n' "$(date +%H:%M:%S)" "$*" | tee -a "$LOG"; }
fail_tail() {  # 把日志里最后几行打到终端， cut 到一屏内
  tail -n 8 "$LOG" | sed 's/\x1b\[[0-9;]*m//g' | grep -avE '^\[[a-z0-9.-]+(\.nvim)?\] ' | cut -c1-160 | sed 's/^/      /'
}

# ---------------------------------------------------------------------------
log "0/3  检查"
say "Neovim：$("$NVIM_BIN" --version | head -n 1)（$NVIM_BIN）"
say "插件数据目录：$DATA_DIR；锁文件里 lazy.nvim 的提交 ${LOCK_COMMIT:0:7}；配置要求 $EXPECTED_PARSERS 个解析器"
code="$(curl -s -o /dev/null -m 15 -w '%{http_code}' https://github.com 2>/dev/null || true)"
if [ "$code" != "200" ]; then
  say "当前环境访问 GitHub 得到状态码 ${code:-000}。插件和解析器都要从 GitHub 下载，先解决网络再重跑（B-2 做完了吗？）"
  exit 1
fi
say "GitHub：可以访问"

# ---------------------------------------------------------------------------
log "1/3  装插件（按锁文件检出）"
# 配置在首次启动时会自己克隆 lazy.nvim；克隆失败时它会等按键，无头模式下就是一直等，所以外面必须有超时。
# 光数插件目录的个数不够：演练时遇到过网络很差，有的插件「克隆成功，但是检出失败」，目录在，内容却停在别的提交上。
# 所以每一遍之后都逐个核对提交（以交接包里的锁文件为准）。
lock_pairs() { # 交接包锁文件里的「插件名 提交」，一行一个
  python3 -c 'import json, sys
for name, v in json.load(open(sys.argv[1])).items():
    print(name, v["commit"])' "$PAYLOAD/nvim/lazy-lock.json"
}
plugin_head() { git -C "$DATA_DIR/lazy/$1" rev-parse HEAD 2>/dev/null || true; }

installed=0
bad=""
for attempt in 1 2 3 4 5; do
  # 克隆坏了的目录（取不到提交号的）删掉，让 restore 重新克隆。lazy.nvim 自己除外，第 2 步单独处理
  while read -r name commit; do
    dir="$DATA_DIR/lazy/$name"
    if [ "$name" != "lazy.nvim" ] && [ -d "$dir" ] && [ -z "$(plugin_head "$name")" ]; then
      chmod -R u+w "$dir" 2>/dev/null || true; rm -rf "$dir"
      say "$name 的克隆不完整，删掉重新克隆"
    fi
  done < <(lock_pairs)

  timeout 600 "$NVIM_BIN" --headless "+Lazy! restore" +qa >> "$LOG" 2>&1; rc=$?

  # 检出之后仍不在锁定提交上的：手动重新获取并检出
  while read -r name commit; do
    [ "$name" = "lazy.nvim" ] && continue
    [ "$(plugin_head "$name")" = "$commit" ] && continue
    say "$name 不在锁定的提交上，重新获取并检出 ${commit:0:7}"
    timeout 300 git -C "$DATA_DIR/lazy/$name" fetch -q origin >> "$LOG" 2>&1 || true
    timeout 300 git -C "$DATA_DIR/lazy/$name" checkout -q --detach "$commit" >> "$LOG" 2>&1 || true
  done < <(lock_pairs)

  bad=""
  while read -r name commit; do
    [ "$name" = "lazy.nvim" ] && continue
    [ "$(plugin_head "$name")" = "$commit" ] || bad="$bad $name"
  done < <(lock_pairs)
  if [ "$rc" -eq 0 ] && [ -z "$bad" ]; then installed=1; break; fi
  [ "$attempt" -lt 5 ] && { say "第 $attempt 遍之后插件没有全部就位（退出码 $rc；还差的：${bad:-无}）。多半是网络，45 秒后重试"; sleep 45; }
done
if [ "$installed" != 1 ]; then
  say "试了五次，插件还是没有全部按锁文件检出（还差的：${bad:-无}）。多半是网络：解决之后重跑本脚本即可续上。"
  fail_tail; exit 1
fi
say "插件：$(ls -1 "$DATA_DIR/lazy" 2>/dev/null | wc -l) 个目录，提交全部与锁文件一致"

# ---------------------------------------------------------------------------
log "2/3  把 lazy.nvim 钉到参照机的提交（${LOCK_COMMIT:0:7}）"
git -C "$LAZY_DIR" checkout -q --detach "$LOCK_COMMIT" >> "$LOG" 2>&1
# lazy.nvim 每次启动时，只要自己的提交和锁文件里记的不一样，就把锁文件那一项改成自己的实际提交。
# 现在两者相同了，把锁文件换回参照机的那份，以后就不会再有差别
if ! cmp -s "$PAYLOAD/nvim/lazy-lock.json" "$HOME/.config/nvim/lazy-lock.json"; then
  cp "$PAYLOAD/nvim/lazy-lock.json" "$HOME/.config/nvim/lazy-lock.json"; say "锁文件已换回参照机的那份"
else
  say "锁文件已与参照机一致"
fi

# ---------------------------------------------------------------------------
log "3/3  等语法解析器编译完"
# 等待脚本只处理异步等待时的超时；同步安装会挡住它自己的定时器，所以外面再包一层超时。
# 每次启动 nvim-treesitter 都会补装缺的解析器，所以一次没等齐就换一次会话再试，最多三次
done_parsers=0
for attempt in 1 2 3; do
  if NVIM_BOOTSTRAP_SCRIPT="$HERE/scripts/nvim-bootstrap.lua" NVIM_BOOTSTRAP_TIMEOUT=900 \
    timeout 1200 "$NVIM_BIN" --headless -c "lua dofile(os.getenv('NVIM_BOOTSTRAP_SCRIPT'))" >> "$LOG" 2>&1; then
    done_parsers=1; break
  fi
  [ "$attempt" -lt 3 ] && { say "第 $attempt 次没有等到全部解析器，换一次会话再试"; sleep 3; }
done
have="$(ls "$DATA_DIR/lazy/nvim-treesitter/parser" 2>/dev/null | grep -c '\.so$' || true)"
if [ "$done_parsers" != 1 ] || [ "$have" -lt "$EXPECTED_PARSERS" ]; then
  say "解析器只有 $have 个，配置要求 $EXPECTED_PARSERS 个。多半是下载中断或网络不通，处理之后重跑本脚本即可续上。"
  grep -ao 'BOOTSTRAP [A-Z]*: [^（]*' "$LOG" | tail -n 1 | sed 's/^/      /'
  exit 1
fi

# ---------------------------------------------------------------------------
log "完成。复核"
say "lazy.nvim：$(git -C "$LAZY_DIR" rev-parse HEAD)"
same=0; differ=""
while IFS= read -r rel; do
  if cmp -s "$PAYLOAD/nvim/$rel" "$HOME/.config/nvim/$rel"; then same=$((same + 1)); else differ="$differ $rel"; fi
done < <(cd "$PAYLOAD/nvim" && find . -type f | sed 's|^\./||')
total="$(cd "$PAYLOAD/nvim" && find . -type f | wc -l)"
if [ -n "$differ" ]; then
  say "Neovim 配置里有文件和参照机不一致：$differ（重跑 apply-config.sh，再跑一次本脚本）"
  exit 1
fi
say "Neovim 配置：$same / $total 个文件与参照机逐字节一致"
say "语法解析器：$have 个 .so"
say
say "首次引导完成。日志：$LOG"
