#!/usr/bin/env bash
# 回滚：把 apply-config.sh、install-user.sh 和 bootstrap-nvim.sh 改过的用户层东西，恢复成落地之前的样子。
#
# 用法：bash scripts/rollback.sh            只列出将要做的事，不改任何东西（默认）
#       bash scripts/rollback.sh --apply    真正执行
#
# 恢复的依据是 ~/.setup-backup/：第一次运行 apply-config.sh 时留下的底。它不存在时脚本拒绝执行，不去猜。
#
# 不在范围内（系统层，要 root，只把命令打印出来）：apt 装的包、Ghostty 的 snap、VS Code 的源。
# 也不动引导段（bootstrap.sh）放的东西：opencode 的配置、技能、ubuntu-dev-setup、Clash Verge。
#
# 三个约定（沿用旧交接包，都是演练里出过问题才定下来的）：
#   1. 只认备份里记下的清单，不用「列出目录下所有路径」的办法找要恢复的东西。
#   2. 删除之前先把只读目录改成可写（Go 的模块缓存这类目录本身没有写权限）。
#   3. 一个动作失败不影响其余动作；全部做完之后统一报告，并以非 0 退出。

set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BACKUP="$HOME/.setup-backup"
STATE="$BACKUP/state.env"
APPLY=0
[ "${1:-}" = "--apply" ] && APPLY=1
NOT_DONE=0

not_done() { echo "      没完成：$1" >&2; NOT_DONE=$((NOT_DONE + 1)); }

# 只删家目录之内、且不是家目录本身的路径
safe_rm() {
  local p="$1"
  if [ -z "$p" ] || [ "$p" = "/" ] || [ "$p" = "$HOME" ]; then echo "拒绝删除：$p" >&2; return 0; fi
  case "$p" in "$HOME"/*) ;; *) echo "拒绝删除家目录之外的路径：$p" >&2; return 0 ;; esac
  if [ -e "$p" ] || [ -L "$p" ]; then
    echo "[删除] $p"
    if [ "$APPLY" = 1 ]; then
      chmod -R u+w "$p" 2>/dev/null || true
      rm -rf -- "$p" 2>/dev/null || not_done "删不掉 $p（先看看它的归属和权限）"
    fi
  fi
}

# 把 dst 整个换成 src（文件或目录都行）
replace_with() {
  local src="$1" dst="$2" same
  if [ -d "$src" ] && [ ! -L "$src" ]; then
    same=false; [ -d "$dst" ] && [ ! -L "$dst" ] && diff -rq "$src" "$dst" >/dev/null 2>&1 && same=true
  else
    same=false; [ -f "$dst" ] && [ ! -L "$dst" ] && cmp -s "$src" "$dst" && same=true
  fi
  if [ "$same" = true ]; then
    echo "[一致] $dst"
  else
    echo "[恢复] $dst"
    if [ "$APPLY" = 1 ]; then
      [ -d "$dst" ] && [ ! -L "$dst" ] && chmod -R u+w "$dst" 2>/dev/null || true
      rm -rf -- "$dst" 2>/dev/null && cp -a "$src" "$dst" || not_done "恢复 $dst"
    fi
  fi
}

restore_file() { # restore_file <备份里的相对路径> <家目录里的位置>
  local src="$BACKUP/$1" dst="$2"
  if [ -e "$src" ] || [ -L "$src" ]; then
    replace_with "$src" "$dst"
  elif [ -e "$dst" ]; then
    safe_rm "$dst"     # 落地之前没有这个文件，是 apply-config.sh 放入的
  fi
}

# 回滚时可以清理的条目名：只认这次会带出来的工具和缓存。别的名字即使之后才出现也一律保留。
# opencode、.agents、Dev 不在名单里：它们是引导段放的，不属于回滚范围
ALIGN_NAMES="nvim uv gopls goimports go-build npm .npm starship basedpyright pyright clangd go nodejs node_modules corepack"

clean_new_entries() {
  local d dir list entry kept_all=""
  for d in ROOT .cache .config .local/share .local/state .local/lib; do
    dir="$HOME/${d#ROOT}"; list="$BACKUP/before/${d//\//_}.txt"
    if [ ! -f "$list" ]; then echo "[跳过] 备份里没有 ~/${d#ROOT} 的原始清单"; continue; fi
    [ -d "$dir" ] || continue
    while IFS= read -r entry; do
      grep -qxF "$entry" "$list" && continue
      case "$entry" in .setup-backup*) continue ;; esac
      case " $ALIGN_NAMES " in
        *" $entry "*) safe_rm "$dir/$entry" ;;
        *) kept_all="$kept_all ~/${d#ROOT}/$entry" ;;
      esac
    done < <(ls -1A "$dir" 2>/dev/null)
  done
  if [ -n "$kept_all" ]; then
    echo "[保留] 落地之后才出现、但不像是这次带出来的，原样保留："
    for entry in $kept_all; do echo "         $entry"; done
  fi
}

# GNOME 设置：按备份里记下的原值设回去。同一个进程里设置并读回（原因见 payload/gsettings.sh）
restore_gsettings() {
  local dir="$BACKUP/gsettings" schema keyfile f
  [ -d "$dir" ] || { echo "[跳过] 备份里没有 GNOME 设置的原值"; return 0; }
  if [ -z "${DBUS_SESSION_BUS_ADDRESS:-}" ] && [ -z "${GSETTINGS_BACKEND:-}" ] && [ -S "/run/user/$(id -u)/bus" ]; then
    export DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$(id -u)/bus"
  fi
  [ -n "${DBUS_SESSION_BUS_ADDRESS:-}" ] || [ -n "${GSETTINGS_BACKEND:-}" ] || { echo "[跳过] 没有图形会话的 D-Bus。回到桌面后重跑本脚本"; return 0; }
  echo "[GNOME] 原值（$dir）："
  find "$dir" -type f | LC_ALL=C sort | while IFS= read -r f; do
    schema="$(basename "$(dirname "$f")")"; keyfile="$(basename "$f")"
    printf '         %s %s = %s\n' "$schema" "$keyfile" "$(cat "$f")"
  done
  [ "$APPLY" = 1 ] || return 0
  python3 - "$dir" <<'PY'
import os, sys
from gi.repository import Gio, GLib
root = sys.argv[1]; bad = 0
for dp, _, fs in os.walk(root):
    schema = os.path.basename(dp)
    for fn in sorted(fs):
        value = open(os.path.join(dp, fn), encoding="utf-8").read().strip()
        s = Gio.Settings.new(schema)
        if value == "(读不到)":
            s.reset(fn); print(f"         [reset] {schema} {fn}"); continue
        want = GLib.Variant.parse(None, value)
        s.set_value(fn, want); Gio.Settings.sync()
        if s.get_value(fn).print_(True) != value:
            print(f"         没恢复成 {schema} {fn}"); bad += 1
sys.exit(1 if bad else 0)
PY
  [ "$?" = 0 ] || not_done "GNOME 设置有没恢复成的"
}

# ---------------------------------------------------------------------------
if [ ! -d "$BACKUP" ]; then
  echo "找不到备份目录 $BACKUP。没有可恢复的依据，脚本不做任何事。" >&2
  exit 1
fi
if [ "$APPLY" = 1 ]; then echo "开始回滚（--apply）"; else
  echo "这是试运行：只列出将要做的事，不改任何东西。确认无误后加 --apply 执行。"; echo
fi

echo "== 家目录里的配置文件 =="
for f in .bashrc .profile .bash_profile .bash_login .tmux.conf; do restore_file "$f" "$HOME/$f"; done

echo; echo "== Neovim、Ghostty、默认终端、字体 =="
if [ -d "$BACKUP/config/nvim" ]; then replace_with "$BACKUP/config/nvim" "$HOME/.config/nvim"; else safe_rm "$HOME/.config/nvim"; fi
restore_file "config/ghostty/config" "$HOME/.config/ghostty/config"
restore_file "config/ubuntu-xdg-terminals.list" "$HOME/.config/ubuntu-xdg-terminals.list"
restore_file "config/fontconfig/fonts.conf" "$HOME/.config/fontconfig/fonts.conf"
# 这三个目录若是落地时才建的中间目录，空了就一并收掉（只删空的）
if [ "$APPLY" = 1 ]; then
  for d in "$HOME/.config/ghostty" "$HOME/.config/fontconfig"; do rmdir "$d" 2>/dev/null && echo "[删除] $d（空目录）" || true; done
fi

echo; echo "== GNOME 设置 =="; restore_gsettings

echo; echo "== install-user.sh 和引导装的东西 =="
LIST="$BACKUP/installed-paths.txt"
if [ -s "$LIST" ]; then
  while IFS= read -r p; do [ -n "$p" ] && safe_rm "$p"; done < "$LIST"
else
  echo "（没有安装记录，按默认位置处理）"
  [ -f "$HERE/payload/versions.env" ] && . "$HERE/payload/versions.env"
  for p in ".local/share/uv/tools/ruff" "go/bin/gopls"; do safe_rm "$HOME/$p"; done
fi
# npm 带作用域的包删掉之后，~/.local/lib/node_modules/@<作用域>/ 会剩成空目录。只收掉空的；@opencode 里还有东西，不会动
if [ "$APPLY" = 1 ]; then
  for d in "$HOME"/.local/lib/node_modules/@*; do
    [ -d "$d" ] && rmdir "$d" 2>/dev/null && echo "[删除] $d（空目录）"
  done
fi
echo "（缓存和中间目录见下面「落地之后才出现的东西」）"

echo; echo "== 被替换掉的旧版本 =="
if [ -s "$BACKUP/stash.list" ]; then
  while IFS= read -r rel; do
    [ -n "$rel" ] || continue
    case "$rel" in */*) ;; *) echo "拒绝处理 stash 清单里的 $rel：它直接位于家目录下" >&2; continue ;; esac
    replace_with "$BACKUP/stash/$rel" "$HOME/$rel"
  done < "$BACKUP/stash.list"
else
  echo "（没有被替换过的旧版本）"
fi

echo; echo "== ~/.local/bin =="
BEFORE="$BACKUP/local-bin-before.txt"
if [ -f "$BEFORE" ]; then
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    dst="$HOME/.local/bin/$name"
    if grep -qxF "$name" "$BEFORE"; then
      if [ -f "$BACKUP/local-bin/$name" ]; then
        replace_with "$BACKUP/local-bin/$name" "$dst"
      elif [ -f "$BACKUP/local-bin-symlinks.txt" ] && grep -q "^$name -> " "$BACKUP/local-bin-symlinks.txt"; then
        want="$(sed -n "s/^$name -> //p" "$BACKUP/local-bin-symlinks.txt" | head -n 1)"
        if [ -L "$dst" ] && [ "$(readlink "$dst")" = "$want" ]; then echo "[一致] $dst -> $want"
        else echo "[恢复] $dst -> $want"; [ "$APPLY" = 1 ] && ln -sfn "$want" "$dst" || true; fi
      else
        echo "[保留] $dst（落地之前就有，这次没有动它）"
      fi
    elif [ -f "$BACKUP/bin-created.txt" ]; then
      if grep -qxF "$name" "$BACKUP/bin-created.txt"; then safe_rm "$dst"; else echo "[保留] $dst（不是这次装的）"; fi
    else
      echo "[保留] $dst（备份里没有新建记录，不猜）"
    fi
  done < <(ls -1A "$HOME/.local/bin" 2>/dev/null | LC_ALL=C sort)
else
  echo "[跳过] 备份里没有 ~/.local/bin 的原始清单"
fi

echo; echo "== 落地之后才出现的东西 =="; clean_new_entries

echo; echo "== 不在回滚范围内、要你亲手决定的 =="
echo "系统层（要 root，留着一般也有用）："
echo "    sudo apt remove <这次装的包，清单见 /var/log/apt/history.log>"
echo "    sudo snap refresh --unhold ghostty && sudo snap remove ghostty"
echo "    sudo rm /etc/apt/sources.list.d/vscode.sources /usr/share/keyrings/microsoft.gpg && sudo apt update"
echo "引导段放的 opencode 配置、技能、ubuntu-dev-setup、Clash Verge：没有动。"

if [ "$APPLY" = 1 ]; then
  if [ "$NOT_DONE" -gt 0 ]; then
    echo; echo "有 $NOT_DONE 个动作没有完成，见上面标「没完成」的那几行。处理之后可以重跑本脚本。"; exit 1
  fi
  NEW="${BACKUP%.restored-*}.restored-$(date +%Y%m%d-%H%M%S)"
  mv "$BACKUP" "$NEW"
  echo; echo "回滚完成。备份目录改名为 $NEW 留作存档。"
else
  echo; echo "以上是试运行的结果。确认后执行：bash scripts/rollback.sh --apply"
fi
