#!/usr/bin/env bash
# 关卡三：擦盘后的盘点（执行者 B，只读）。在设计文档 5.2。
#   bash scripts/inventory-linux.sh
# 不改任何文件、不装任何东西、不弹需要密码的提示。产出 work/inventory-linux-report.md。
# 末尾是「与文档假设的核对」：有「停下」就以退出码 2 结束；有「注意」就记进 work/hardware-quirks.md。

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG="$(cd "$HERE/.." && pwd)"
WORK="$PKG/work"
REPORT="$WORK/inventory-linux-report.md"
QUIRKS="$WORK/hardware-quirks.md"
export PATH="$HOME/.local/bin:$HOME/.local/go/bin:$HOME/go/bin:$PATH"

mkdir -p "$WORK"
[ -f "$PKG/payload/versions.env" ] && . "$PKG/payload/versions.env"

NOTE=(); STOP=()
note() { NOTE+=("$*"); }
stop() { STOP+=("$*"); }
have() { command -v "$1" >/dev/null 2>&1; }

# ---------------------------------------------------------------------------
# 判断用的值
. /etc/os-release 2>/dev/null
OS="${PRETTY_NAME:-未知}"
KVER="$(uname -r)"
HOST="$(hostname)"
USER_NAME="$(id -un)"
UID_NUM="$(id -u)"
LUKS=no; lsblk -r -n -o TYPE,FSTYPE 2>/dev/null | grep -q '^part crypto_LUKS' && LUKS=yes
# opencode 的后台服务不继承 shell 环境，XDG_SESSION_TYPE 多半是空的。看 socket：有 wayland-0 就是 Wayland
# （Wayland 会话里的 XWayland 也会建 X0，所以 X0 不能当 x11 的证据）
SESSION=unknown
[ -S "/tmp/.X11-unix/X0" ] && SESSION=x11
[ -S "/run/user/$UID_NUM/wayland-0" ] && SESSION=wayland
GPU_DRIVER="$(for d in /sys/class/drm/card*/device/driver; do [ -e "$d" ] && basename "$(readlink "$d")"; done 2>/dev/null | sort -u | tr '\n' ' ')"
GPU_DRIVER="${GPU_DRIVER% }"
WIFI_IF="$(for n in /sys/class/net/*; do [ -e "$n/wireless" ] && basename "$n"; done 2>/dev/null | head -n 1)"
WIFI_DRIVER=unknown
[ -n "$WIFI_IF" ] && [ -e "/sys/class/net/$WIFI_IF/device/driver" ] && WIFI_DRIVER="$(basename "$(readlink "/sys/class/net/$WIFI_IF/device/driver")")"
WIFI_STATE=unknown
[ -n "$WIFI_IF" ] && WIFI_STATE="$(nmcli -t -f DEVICE,STATE,CONNECTION dev 2>/dev/null | grep "^$WIFI_IF:" | cut -d: -f2-)"
APT_MIRRORS="$(apt-cache policy 2>/dev/null | grep -oE 'https?://[^ ]+' | sed -E 's#(https?://[^/]+).*#\1#' | sort -u | tr '\n' ' ')"
APT_LOCKED=no; pgrep -x 'apt|apt-get|dpkg' >/dev/null 2>&1 && APT_LOCKED=yes
NODE_VER=未装;   have node     && NODE_VER="$(node --version 2>/dev/null)"
OC_VER=未装;     have opencode && OC_VER="$(opencode --version 2>/dev/null)"

# 移动硬盘上的离线包：插着就查，没插不算错（B-1 起用不到它）
BUNDLE=""
for m in /media/"$USER_NAME"/*/thinkbook-bundle /run/media/"$USER_NAME"/*/thinkbook-bundle; do
  [ -d "$m/offline" ] && { BUNDLE="$m"; break; }
done
MISSING=()
if [ -n "$BUNDLE" ]; then
  o="$BUNDLE/offline"
  [ -f "$o/node-v${NODE_VERSION:-?}-linux-x64.tar.xz" ] || MISSING+=("Node 包")
  [ -f "$o/npm-global.tar.xz" ] || MISSING+=("npm-global.tar.xz")
  ls "$o" | grep -qiE '^clash.*\.deb$' || MISSING+=("clash-verge 的 deb")
  [ -f "$o/geo/geoip.dat" ] || MISSING+=("geo/geoip.dat")
  [ -f "$o/geo/geosite.dat" ] || MISSING+=("geo/geosite.dat")
fi

# ---------------------------------------------------------------------------
# 核对
if [ "${VERSION_ID:-}" = 26.04 ] && [ "$USER_NAME" = seven ]; then
  R_SYS="符合"
else
  R_SYS="**停下**。路径假设全部失效，交回用户决定"
  stop "不是 Ubuntu 26.04（是 $OS），或用户名不是 seven（是 $USER_NAME）"
fi
[ "$LUKS" = yes ] && R_LUKS="符合" || { R_LUKS="注意。和已确认的决定不符，要不要重装由用户定"; note "没启用 LUKS"; }
if [ "$GPU_DRIVER" = amdgpu ] && [ "$SESSION" = wayland ]; then
  R_GPU="符合"
else
  R_GPU="注意，记进 hardware-quirks.md"
  note "显卡驱动是「$GPU_DRIVER」（预期 amdgpu），会话是「$SESSION」（预期 wayland）"
fi
[ "$UID_NUM" = 1000 ] && R_UID="符合" || {
  R_UID="注意。clash 域 SOP 里控制接口的路径带着 users/1000，要相应改"
  note "uid 是 $UID_NUM，不是 1000：控制接口 socket 路径里的 users/1000 要改成 users/$UID_NUM"
}
if [ -z "$BUNDLE" ]; then
  R_OFFLINE="移动硬盘没挂载。B-1 起用不到它，引导段已经用过了"
elif [ "${#MISSING[@]}" -eq 0 ]; then
  R_OFFLINE="齐全（$BUNDLE/offline）"
else
  R_OFFLINE="缺：${MISSING[*]}。回不去 Windows 了，缺的按 6.2 在线获取，先起代理"
  note "离线包缺：${MISSING[*]}"
fi
[ "$APT_LOCKED" = yes ] && R_LOCK="被占。等它结束，不去抢" || R_LOCK="空闲"

# ---------------------------------------------------------------------------
# 各节的采集，都是只读命令
s_system()      { echo "$OS"; uname -a; }
s_identity()    { hostname; id; echo "HOME=$HOME"; echo "SHELL=$SHELL"; }
s_locale()      { locale; echo; timedatectl 2>/dev/null | head -n 6; }
s_disk()        { lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINTS; }
s_gpu()         { lspci -nnk 2>/dev/null | grep -A4 -E 'VGA|3D|Display'
                  for d in /sys/class/drm/card*; do [ -e "$d/device/driver" ] && echo "$(basename "$d") -> $(basename "$(readlink "$d/device/driver")")"; done; }
s_display()     { if have gnome-randr; then gnome-randr 2>&1 | head -n 12; else echo "gnome-randr 不可用"; fi
                  echo "scaling-factor: $(gsettings get org.gnome.desktop.interface scaling-factor 2>/dev/null)"
                  echo "text-scaling-factor: $(gsettings get org.gnome.desktop.interface text-scaling-factor 2>/dev/null)"; }
s_session()     { echo "XDG_SESSION_TYPE=${XDG_SESSION_TYPE:-（空）}"; loginctl list-sessions --no-legend 2>/dev/null; }
s_network()     { ip -br addr; echo; nmcli -t -f DEVICE,TYPE,STATE,CONNECTION dev 2>/dev/null
                  echo; nmcli -f IN-USE,SSID,SIGNAL,CHAN dev wifi 2>/dev/null | head -n 8; }
s_wifi()        { lspci -nnk 2>/dev/null | grep -i -A4 -E 'network|wireless'
                  lsusb 2>/dev/null | grep -i -E 'wireless|wlan|802\.11|realtek|mediatek|ralink'
                  [ -n "$WIFI_IF" ] || return 0
                  echo "接口 $WIFI_IF，驱动 $WIFI_DRIVER"
                  iw dev 2>/dev/null | grep -E 'Interface|addr|ssid|channel|txpower'
                  iw dev "$WIFI_IF" get power_save 2>/dev/null; }
s_bluetooth()   { rfkill list 2>/dev/null; bluetoothctl list 2>/dev/null || echo "bluetoothctl 不可用"; }
s_sound()       { cat /proc/asound/cards 2>/dev/null; pactl list short sinks 2>/dev/null || echo "pactl 不可用"; }
s_power()       { for p in /sys/class/power_supply/*; do
                    [ -r "$p/type" ] && echo "$(basename "$p"): $(cat "$p/type") $(cat "$p/status" 2>/dev/null) $(cat "$p/capacity" 2>/dev/null)%"
                  done; echo "支持的睡眠状态: $(cat /sys/power/state 2>/dev/null)"; }
s_apt()         { for f in /etc/apt/sources.list.d/*.sources /etc/apt/sources.list.d/*.list; do
                    [ -f "$f" ] || continue; echo "--- $f"; grep -vE '^\s*(#|$)' "$f"; done
                  echo; apt-cache policy 2>/dev/null | grep -E 'https?://' | sort -u; }
s_packages()    { for p in build-essential gdb valgrind strace ltrace binutils cmake ninja-build pkg-config \
                       git gh clangd clang-format neovim starship fzf zoxide tmux ripgrep fd-find bat \
                       fonts-noto-cjk manpages-dev manpages-zh apache2-utils ghostty code clash-verge \
                       fcitx5 fcitx5-wetypex wowtype; do
                    v="$(dpkg-query -W -f='${Version}' "$p" 2>/dev/null)" || v="未装"
                    printf '%-18s %s\n' "$p" "$v"; done; }
s_snap()        { snap list 2>/dev/null || echo "snap 不可用"; }
s_node_oc()     { have node && { echo "node $(node --version)  ($(readlink -f "$(command -v node)"))"; echo "npm $(npm --version 2>/dev/null)"; }
                  have opencode && echo "opencode $(opencode --version 2>/dev/null)  ($(readlink -f "$(command -v opencode)"))"
                  npm ls -g --depth=0 2>/dev/null; }
s_journal()     { journalctl -b -p err --no-pager -n 30 2>/dev/null || echo "读不了 journal（要在 systemd-journal 组里）"; }

sec() { # sec <标题> <函数名>
  printf '\n### %s\n\n```text\n' "$1"; "$2" 2>&1; printf '```\n'
}

# ---------------------------------------------------------------------------
{
  echo "# 关卡三：擦盘后的盘点报告"
  echo
  echo "生成于 $(date '+%Y-%m-%d %H:%M:%S')，由 inventory-linux.sh 采集，全部是只读查询。"
  echo
  echo "## 结论先行"
  echo
  echo "- 系统：$OS，内核 $KVER"
  echo "- 主机名 / 用户：$HOST / $USER_NAME（uid $UID_NUM）"
  echo "- LUKS：$LUKS"
  echo "- 显卡驱动：${GPU_DRIVER:-未识别}；会话：$SESSION"
  echo "- 无线网卡：${WIFI_IF:-未发现}（驱动 $WIFI_DRIVER；状态 $WIFI_STATE）"
  echo "- APT 源：${APT_MIRRORS:-未识别}"
  echo "- Node：$NODE_VER；opencode：$OC_VER"
  echo
  echo "## 与文档假设的核对"
  echo
  echo "| 核对 | 结果 | 怎么处理 |"
  echo "| --- | --- | --- |"
  echo "| 不是 Ubuntu 26.04，或用户名不是 seven | $OS，用户 $USER_NAME | $R_SYS |"
  echo "| 没启用 LUKS | $LUKS | $R_LUKS |"
  echo "| 显卡不是 amdgpu，或会话不是 Wayland | $GPU_DRIVER，$SESSION | $R_GPU |"
  echo "| uid 不是 1000 | $UID_NUM | $R_UID |"
  echo "| 离线包缺文件 | ${BUNDLE:+$BUNDLE} | $R_OFFLINE |"
  echo "| apt 的锁被占 | $APT_LOCKED | $R_LOCK |"
  echo
  echo "## 明细"
  sec "系统" s_system
  sec "主机名与用户" s_identity
  sec "locale 与时区" s_locale
  sec "磁盘布局（要有 crypto_LUKS）" s_disk
  sec "显卡" s_gpu
  sec "显示" s_display
  sec "会话" s_session
  sec "网络" s_network
  sec "无线网卡的型号与驱动" s_wifi
  sec "蓝牙" s_bluetooth
  sec "声音" s_sound
  sec "电源" s_power
  sec "APT 源" s_apt
  sec "相关的包" s_packages
  sec "snap" s_snap
  sec "Node 与 opencode" s_node_oc
  sec "本次启动以来的内核错误" s_journal
  echo
  echo "## 离线包"
  echo
  if [ -z "$BUNDLE" ]; then
    echo "移动硬盘没挂载，没查。"
  else
    printf '```text\n'; ls -la "$BUNDLE/offline" 2>&1; ls -la "$BUNDLE/offline/geo" 2>&1; printf '```\n'
    [ "${#MISSING[@]}" -eq 0 ] && echo "齐全。" || echo "缺：${MISSING[*]}"
  fi
} > "$REPORT"

if [ "${#NOTE[@]}" -gt 0 ]; then
  { echo; echo "## $(date '+%Y-%m-%d %H:%M') 关卡三盘点注意到的"; printf -- '- %s\n' "${NOTE[@]}"; } >> "$QUIRKS"
fi

echo "报告：$REPORT"
if [ "${#STOP[@]}" -gt 0 ]; then
  echo; echo "停下："; printf '  - %s\n' "${STOP[@]}"
  echo "不要往下做，交回用户决定。"; exit 2
fi
if [ "${#NOTE[@]}" -gt 0 ]; then
  echo "注意（已记进 $QUIRKS）："; printf '  - %s\n' "${NOTE[@]}"
fi
echo "没有「停下」。把这条交给用户在自己的终端里跑：sudo bash scripts/install-system.sh"
