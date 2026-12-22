#!/usr/bin/env bash
# 配置落地（不需要 sudo）：把交接包里的配置写进家目录。可重复执行，重跑结果不变。
#
# 用法：bash scripts/apply-config.sh               备份（只在第一次做）+ 写配置
#       bash scripts/apply-config.sh --backup-only 只做备份
#       bash scripts/apply-config.sh --gnome-only  只做 GNOME 设置（图形会话起来之后补做）
#
# 动哪些东西（设计文档 5.5 第 3 步）：
#   ~/.bashrc          两个受管区块。desktop-align:bashrc 是参照机逐字的受管区块；
#                      thinkbook:bashrc-extras 是参照机 ~/.bashrc 里受管区块之外、目标机也需要的两段
#                      （剪贴板粘贴兜底、man 的中英文切换）。区块之外的内容一个字不动。
#   ~/.tmux.conf       只在这台机器还没有这个文件时才放进去。
#   ~/.config/nvim/    逐文件覆盖成交接包里的 18 个文件。包里没有的文件不动。不带 local.lua。
#   ~/.config/ghostty/config、~/.config/ubuntu-xdg-terminals.list、~/.config/fontconfig/fonts.conf
#                      放入参照机的副本。
#   GNOME 设置         跑 payload/gsettings.sh（参照机当前的值），读回核对。
#
# 已存在且内容不同的用户文件不覆盖，结束时列出来等用户确认。
#
# 备份：第一次运行时，把可能被这次改动的东西原样存进 ~/.setup-backup/（权限 700）。
#       之后的运行不再备份，所以这个目录里永远是落地之前的样子；rollback.sh 用的就是它。

set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PAYLOAD="$HERE/payload"
BACKUP="$HOME/.setup-backup"
STATE="$BACKUP/state.env"
MODE=all
[ "${1:-}" = "--backup-only" ] && MODE=backup-only
[ "${1:-}" = "--gnome-only" ] && MODE=gnome-only

BEGIN_B="# >>> desktop-align:bashrc >>>"
END_B="# <<< desktop-align:bashrc <<<"
BEGIN_X="# >>> thinkbook:bashrc-extras >>>"
END_X="# <<< thinkbook:bashrc-extras <<<"

# install-user.sh 会替换或新建 ~/.local/bin 里的这些名字。备份时如果已经存在，就留一份底
MANAGED_BIN_NAMES="node npm npx uv uvx ruff stylua shfmt marksman taplo fd bat
  typescript-language-server basedpyright-langserver yaml-language-server bash-language-server
  vscode-html-language-server vscode-css-language-server vscode-json-language-server prettier tsc"
# GNOME 设置的键。备份时记下原值，回滚时用
GSETTINGS_KEYS=(
  "org.gnome.desktop.wm.keybindings switch-to-workspace-up"
  "org.gnome.desktop.wm.keybindings switch-to-workspace-down"
  "org.gnome.desktop.wm.keybindings switch-to-workspace-left"
  "org.gnome.desktop.wm.keybindings switch-to-workspace-right"
  "org.gnome.shell.keybindings toggle-application-view"
  "org.gnome.shell.keybindings toggle-overview"
  "org.gnome.desktop.interface color-scheme"
)

log() { printf '\n==> %s\n' "$*"; }
DIFFER=()   # 已存在且内容不同、没有覆盖的文件

# opencode 的后台服务可能不带图形会话的环境变量。备份时读 GNOME 的原值、落地时写值都要 D-Bus；
# socket 在标准位置就用它。沙箱里用 GSETTINGS_BACKEND=memory，这个变量已设时不碰
if [ -z "${DBUS_SESSION_BUS_ADDRESS:-}" ] && [ -z "${GSETTINGS_BACKEND:-}" ] && [ -S "/run/user/$(id -u)/bus" ]; then
  export DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$(id -u)/bus"
fi

# ---------------------------------------------------------------- 备份

backup() {
  if [ -d "$BACKUP" ]; then
    echo "备份目录已存在（$BACKUP，建于 $(date -r "$BACKUP" '+%Y-%m-%d %H:%M')），不重复备份。"
    return 0
  fi
  mkdir -m 700 "$BACKUP"
  local f
  for f in .bashrc .profile .bash_profile .bash_login .tmux.conf; do
    [ -f "$HOME/$f" ] && cp -p "$HOME/$f" "$BACKUP/$f"
  done
  for f in nvim ghostty/config ubuntu-xdg-terminals.list fontconfig/fonts.conf; do
    if [ -d "$HOME/.config/$f" ]; then
      mkdir -p "$BACKUP/config/$(dirname "$f")" && cp -a "$HOME/.config/$f" "$BACKUP/config/$f"
    elif [ -f "$HOME/.config/$f" ]; then
      mkdir -p "$BACKUP/config/$(dirname "$f")" && cp -p "$HOME/.config/$f" "$BACKUP/config/$f"
    fi
  done
  # GNOME 设置的原值，按 schema 分目录存。值原样记，回滚时原样设回去；读不到的记「(读不到)」，回滚时 reset
  mkdir -m 700 "$BACKUP/gsettings"
  local pair
  for pair in "${GSETTINGS_KEYS[@]}"; do
    set -- $pair
    mkdir -p "$BACKUP/gsettings/$1"
    gsettings get "$1" "$2" > "$BACKUP/gsettings/$1/$2" 2>/dev/null || echo "(读不到)" > "$BACKUP/gsettings/$1/$2"
  done

  # 记下几个关键目录在这一刻各有哪些条目。rollback.sh 据此清理「落地之后才出现」的东西
  mkdir -m 700 "$BACKUP/before"
  local d list
  for d in ROOT .cache .config .local/share .local/state .local/lib; do
    list="$BACKUP/before/${d//\//_}.txt"
    if [ -d "$HOME/${d#ROOT}" ]; then
      ls -1A "$HOME/${d#ROOT}" 2>/dev/null | LC_ALL=C sort > "$list"
    else
      : > "$list"; printf 'dir:%s=absent\n' "$d" >> "$STATE"
    fi
  done
  echo "created=$(date '+%Y-%m-%d %H:%M:%S %z')" >> "$STATE"

  mkdir -m 700 "$BACKUP/local-bin"
  if [ -d "$HOME/.local/bin" ]; then
    ls -1A "$HOME/.local/bin" | LC_ALL=C sort > "$BACKUP/local-bin-before.txt"
  else
    : > "$BACKUP/local-bin-before.txt"
  fi
  local name
  for name in $MANAGED_BIN_NAMES; do
    if [ -L "$HOME/.local/bin/$name" ]; then
      printf '%s -> %s\n' "$name" "$(readlink "$HOME/.local/bin/$name")" >> "$BACKUP/local-bin-symlinks.txt"
    elif [ -f "$HOME/.local/bin/$name" ]; then
      cp -p "$HOME/.local/bin/$name" "$BACKUP/local-bin/$name"
    fi
  done
  echo "已备份落地之前的文件：$BACKUP"
}

# ---------------------------------------------------------------- .bashrc

# 把两个标记之间（含标记）的行删掉，并去掉结尾的空行。去结尾空行是为了幂等
strip_block() {
  awk -v b="$1" -v e="$2" '
    $0 == b { skip = 1 }
    !skip { keep[++n] = $0 }
    $0 == e { skip = 0 }
    END {
      while (n > 0 && keep[n] ~ /^[[:space:]]*$/) n--
      for (i = 1; i <= n; i++) print keep[i]
    }'
}
cat_nl() { cat "$1"; [ -n "$(tail -c 1 "$1")" ] && echo; return 0; }

write_bashrc() {
  local tmp base mode
  tmp="$(mktemp)"; base="$HOME/.bashrc"
  {
    if [ -f "$base" ]; then
      strip_block "$BEGIN_B" "$END_B" < "$base" | strip_block "$BEGIN_X" "$END_X"
    elif [ -f /etc/skel/.bashrc ]; then
      cat /etc/skel/.bashrc
    else
      echo "# ~/.bashrc：这台机器原本没有这个文件，由交接包按系统默认内容创建。"
    fi
    echo
    cat_nl "$PAYLOAD/bashrc-managed.sh"
    echo
    echo "$BEGIN_X"
    cat_nl "$PAYLOAD/bashrc-extras.sh"
    echo "$END_X"
  } > "$tmp"
  if ! bash -n "$tmp" 2>"$tmp.err"; then
    echo "合成后的 .bashrc 语法不对，没有写入。错误信息：" >&2; cat "$tmp.err" >&2
    rm -f "$tmp" "$tmp.err"; exit 1
  fi
  rm -f "$tmp.err"
  mode="$(stat -c %a "$base" 2>/dev/null || echo 644)"
  install -m "$mode" "$tmp" "$base"; rm -f "$tmp"
  echo "已写入 $base（受管区块 $(grep -c '' "$PAYLOAD/bashrc-managed.sh") 行；bashrc-extras $(grep -c '' "$PAYLOAD/bashrc-extras.sh") 行）"
}

check_profile() {
  local f
  for f in .bash_profile .bash_login; do
    if [ -f "$HOME/$f" ]; then
      echo "注意：~/$f 存在。bash 登录时只读它、不再读 ~/.profile。"
      grep -qE '(^|[^#]*[[:space:].])((\.|source)[[:space:]]+)?(~/\.)?\.bashrc' "$HOME/$f" \
        && echo "  它里面引用了 .bashrc，登录 shell 能加载到。" \
        || echo "  它里面没有引用 .bashrc：登录 shell 可能加载不到。需要你确认是否加一行 source ~/.bashrc。"
    fi
  done
  if [ ! -f "$HOME/.profile" ] && [ -f /etc/skel/.profile ]; then
    install -m 644 /etc/skel/.profile "$HOME/.profile"
    echo "~/.profile 原本不存在，已按系统默认内容创建。"
  fi
}

# ---------------------------------------------------------------- 各个文件

# 目标不存在就放入；已存在且内容相同就跳过；已存在且不同就记下来，不覆盖
put_file() { # put_file <源> <目标> <说明>
  local src="$1" dst="$2" what="$3"
  if [ ! -e "$dst" ]; then
    mkdir -p "$(dirname "$dst")"; install -m 644 "$src" "$dst"; echo "已放入 $dst"
  elif cmp -s "$src" "$dst"; then
    echo "$dst 已与参照机一致"
  else
    DIFFER+=("$dst（$what）"); echo "保留：$dst 已存在且和参照机的不一样，没有覆盖"
  fi
}

write_nvim() {
  local rel src dst changed=0
  mkdir -p "$HOME/.config/nvim"
  while IFS= read -r rel; do
    src="$PAYLOAD/nvim/$rel"; dst="$HOME/.config/nvim/$rel"
    mkdir -p "$(dirname "$dst")"
    if [ -f "$dst" ] && cmp -s "$src" "$dst"; then continue; fi
    [ -e "$dst" ] && changed=$((changed + 1))
    install -m 644 "$src" "$dst"
  done < <(cd "$PAYLOAD/nvim" && find . -type f | sed 's|^\./||' | LC_ALL=C sort)
  echo "Neovim 配置：$(find "$PAYLOAD/nvim" -type f | wc -l) 个文件已就位（其中 $changed 个覆盖了原有内容）"
}

gnome_settings() {
  if [ -z "${DBUS_SESSION_BUS_ADDRESS:-}" ] && [ -z "${GSETTINGS_BACKEND:-}" ]; then
    echo "跳过：没有图形会话的 D-Bus（不在桌面里，或是纯终端）。回到桌面后运行：bash scripts/apply-config.sh --gnome-only"
    return 0
  fi
  # gsettings.sh 在同一个进程里设置并读回核对（gsettings set 返回 0 不代表写进去了）；有不一致的非 0 退出
  bash "$PAYLOAD/gsettings.sh"
}

# ---------------------------------------------------------------- 主流程

[ "$MODE" = gnome-only ] || { log "备份"; backup; }
[ "$MODE" = backup-only ] && { echo "只做备份：--backup-only"; exit 0; }

if [ "$MODE" = gnome-only ]; then
  log "GNOME 设置"; gnome_settings; exit $?
fi

log ".bashrc";               write_bashrc
log ".profile 及可能挡住它的文件"; check_profile
log ".tmux.conf"
if [ ! -e "$HOME/.tmux.conf" ]; then install -m 644 "$PAYLOAD/tmux.conf" "$HOME/.tmux.conf"; echo "已放入 ~/.tmux.conf"
elif cmp -s "$PAYLOAD/tmux.conf" "$HOME/.tmux.conf"; then echo "~/.tmux.conf 已与参照机一致"
else DIFFER+=("$HOME/.tmux.conf"); echo "保留：~/.tmux.conf 已存在且和参照机的不一样，没有覆盖"; fi
log "Neovim 配置";           write_nvim
log "Ghostty、默认终端、字体"
put_file "$PAYLOAD/ghostty-config" "$HOME/.config/ghostty/config" "Ghostty 的配置"
put_file "$PAYLOAD/ubuntu-xdg-terminals.list" "$HOME/.config/ubuntu-xdg-terminals.list" "默认终端"
put_file "$PAYLOAD/fontconfig-fonts.conf" "$HOME/.config/fontconfig/fonts.conf" "字体回退规则"
log "GNOME 设置";            gnome_settings || true

log "完成"
if [ "${#DIFFER[@]}" -gt 0 ]; then
  echo "这些文件已存在且和参照机的不一样，没有覆盖。想换成参照机的，先备份再删掉它，重跑本脚本："
  printf '  - %s\n' "${DIFFER[@]}"
fi
echo "接下来：bash scripts/install-user.sh（用户层安装），再 bash scripts/bootstrap-nvim.sh。"
