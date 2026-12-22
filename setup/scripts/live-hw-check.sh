#!/usr/bin/env bash
# Live 环境的硬件采集（设计文档 3.6）。目标机从安装 U 盘启动、选「Try Ubuntu」之后，由用户运行：
#   sudo bash /media/ubuntu/<卷标>/thinkbook-bundle/handoff/thinkbook-native-linux/scripts/live-hw-check.sh \
#        /media/ubuntu/<卷标>/thinkbook-bundle/work/live-hw-report.txt
# 不带 sudo 也能跑，只是少两三项（内核日志、fwupd）。不改任何东西。
#
# 每项 PASS、FAIL 或 INFO。只有脚本真能判定的才给 PASS / FAIL：
#   显卡是不是 amdgpu、会话是不是 Wayland、内置 NVMe 看不看得见、无线网卡有没有驱动。
# 无线网卡的型号和正在用的驱动单独列在前面（这台机器最该盯的一项）。
# 肉眼要确认的 12 项（扬声器、休眠唤醒、30 分钟 Wi-Fi 稳定性等）脚本判不了，列在报告末尾让用户填。
#
# 报告写到参数指定的路径，同时打印到终端。

set -uo pipefail

REPORT="${1:-}"
[ -n "$REPORT" ] || { echo "用法：bash live-hw-check.sh <报告路径>" >&2; exit 1; }
mkdir -p "$(dirname "$REPORT")" 2>/dev/null || true

# 采集用的小函数。out 是给报告的文本，st 是状态
info() { printf '%-5s %s\n' "[$1]" "$2"; }

model()      { for f in sys_vendor product_family product_name product_version bios_vendor bios_version bios_date; do
                 [ -r "/sys/class/dmi/id/$f" ] && printf '%-16s %s\n' "$f" "$(cat "/sys/class/dmi/id/$f")"; done; }
kernel()     { uname -r; echo "cmdline: $(cat /proc/cmdline)"; }
cpu_mem()    { lscpu 2>/dev/null | grep -E '^(Model name|CPU\(s\)|Thread|Core|Socket|Vendor ID)'; echo; free -h | head -n 3; }
gpu()        { lspci -nnk 2>/dev/null | grep -A4 -E 'VGA|3D|Display'
               echo "drm 设备 -> 驱动:"; for d in /sys/class/drm/card*; do [ -e "$d/device/driver" ] && echo "  $(basename "$d") -> $(basename "$(readlink "$d/device/driver")")"; done; }
gpu_driver() { for d in /sys/class/drm/card*/device/driver; do [ -e "$d" ] && basename "$(readlink "$d")"; done 2>/dev/null | sort -u | tr '\n' ' '; }
session()    { echo "XDG_SESSION_TYPE=${XDG_SESSION_TYPE:-（空）}"; loginctl list-sessions --no-legend 2>/dev/null
               [ -S "/run/user/$(id -u)/wayland-0" ] && echo "wayland-0 socket: 有" || echo "wayland-0 socket: 没有"; }
display()    { if command -v gnome-randr >/dev/null 2>&1; then gnome-randr 2>&1 | head -n 12; else echo "gnome-randr 不可用"; fi
               echo "scaling-factor: $(gsettings get org.gnome.desktop.interface scaling-factor 2>/dev/null)"; }
wifi_if()    { for n in /sys/class/net/*; do [ -e "$n/wireless" ] && basename "$n"; done 2>/dev/null | head -n 1; }
wifi()       { lspci -nnk 2>/dev/null | grep -i -A4 -E 'network|wireless'
               lsusb 2>/dev/null | grep -i -E 'wireless|wlan|802\.11|realtek|mediatek|ralink|intel'
               local ifc; ifc="$(wifi_if)"
               if [ -z "$ifc" ]; then echo "没有无线接口"; return 0; fi
               local drv=unknown; [ -e "/sys/class/net/$ifc/device/driver" ] && drv="$(basename "$(readlink "/sys/class/net/$ifc/device/driver")")"
               echo "无线接口 $ifc，正在用的驱动 $drv"
               echo "内核模块: $(lsmod | grep -E '^(rtw89|rtw88|iwlwifi|ath|mt7|mt79|cfg80211)' | awk '{print $1}' | sort -u | tr '\n' ' ')"
               iw dev 2>/dev/null | grep -E 'Interface|addr|ssid|channel|txpower'
               echo "省电: $(iw dev "$ifc" get power_save 2>/dev/null)"
               nmcli -t -f DEVICE,STATE,CONNECTION dev 2>/dev/null | grep "^$ifc:"
               nmcli -f IN-USE,SSID,SIGNAL,CHAN,RATE dev wifi 2>/dev/null | head -n 6; }
bluetooth()  { rfkill list 2>/dev/null; bluetoothctl list 2>/dev/null || echo "bluetoothctl 不可用"
               lsusb 2>/dev/null | grep -i bluetooth; }
sound()      { cat /proc/asound/cards 2>/dev/null; echo; pactl list short sinks 2>/dev/null | head -n 5 || echo "pactl 不可用"; }
camera()     { ls -la /dev/video* 2>/dev/null || echo "没有 /dev/video*"; lsusb 2>/dev/null | grep -i -E 'camera|webcam|video'; }
power()      { for p in /sys/class/power_supply/*; do
                 [ -r "$p/type" ] && echo "$(basename "$p"): $(cat "$p/type") $(cat "$p/status" 2>/dev/null) $(cat "$p/capacity" 2>/dev/null)% $(cat "$p/energy_full" 2>/dev/null | awk '{printf "%.1f Wh", $1/1e6}')"
               done; echo "睡眠状态: $(cat /sys/power/state 2>/dev/null)"; }
nvme()       { lsblk -d -o NAME,SIZE,MODEL,TRAN,ROTA 2>/dev/null; }
kerr()       { if [ "$(id -u)" = 0 ]; then journalctl -b -p err --no-pager -n 30 2>&1 | tail -n 30
               else echo "（不是 root，读不了 journal。用 sudo 跑这一项才有）"; fi
               dmesg 2>/dev/null | grep -iE 'error|fail|warn' | tail -n 10; }
fwupd()      { if ! command -v fwupdmgr >/dev/null 2>&1; then echo "fwupdmgr 不可用"; return 0; fi
               if [ "$(id -u)" = 0 ]; then timeout 60 fwupdmgr get-updates 2>&1 | tail -n 15 || echo "（fwupdmgr 没在 60 秒内返回，跳过）"
               else echo "（不是 root，fwupd 查不了。用 sudo 跑这一项才有）"; fi; }

# ---------------------------------------------------------------------------
WIFI_IF="$(wifi_if)"; WIFI_DRV=unknown
[ -n "$WIFI_IF" ] && [ -e "/sys/class/net/$WIFI_IF/device/driver" ] && WIFI_DRV="$(basename "$(readlink "/sys/class/net/$WIFI_IF/device/driver")")"
GDRV="$(gpu_driver | sed 's/ $//')"

{
echo "# Live 环境硬件报告"
echo
echo "生成于 $(date '+%Y-%m-%d %H:%M:%S')，内核 $(uname -r)，$( [ "$(id -u)" = 0 ] && echo '以 root 运行' || echo '普通用户运行（内核日志和 fwupd 两项没有）')"
echo
echo "## 先看这个：无线网卡"
echo
echo "- 型号：$(lspci -nn 2>/dev/null | grep -i -E 'network|wireless|802\.11' | head -n 1 | sed 's/^ *//')$(lsusb 2>/dev/null | grep -i -E 'wireless|wlan|802\.11|realtek|mediatek' | head -n 1 | sed 's/^ *//')"
echo "- 无线接口：${WIFI_IF:-没有}；正在用的驱动：$WIFI_DRV"
if [ -z "$WIFI_IF" ]; then echo "- 状态：FAIL —— 没有无线接口，内核没认出这块网卡"
elif [ "$WIFI_DRV" = unknown ]; then echo "- 状态：WARN —— 有接口但看不出驱动"
else echo "- 状态：PASS —— 内核认出了，驱动已加载。稳定性（30 分钟、休眠唤醒）要你亲自测，见末尾"; fi
echo
echo "## 脚本能判定的"
echo
if echo "$GDRV" | grep -qw amdgpu; then info PASS "显卡由 amdgpu 驱动（$GDRV）"; else info FAIL "显卡驱动不是 amdgpu（是「${GDRV:-未识别}」）"; fi
if [ -S "/run/user/$(id -u)/wayland-0" ]; then info PASS "会话是 Wayland"; else info FAIL "没有 Wayland socket，会话不是 Wayland"; fi
if lsblk -d -n -o TRAN 2>/dev/null | grep -qw nvme; then info PASS "内置 NVMe 看得见：$(lsblk -d -n -o NAME,SIZE,MODEL 2>/dev/null | grep -v loop | head -n 1 | tr -s ' ')"; else info FAIL "没有 nvme 设备"; fi
echo
echo "## 采集明细"
echo
for pair in "机型与 BIOS:model" "内核:kernel" "CPU 与内存:cpu_mem" "显卡:gpu" "会话:session" "显示与缩放:display" \
           "无线网卡:wifi" "蓝牙:bluetooth" "声音:sound" "摄像头:camera" "电池与供电:power" "磁盘:nvme" \
           "本次启动以来的内核错误:kerr" "固件更新:fwupd"; do
  printf '### %s\n\n```text\n' "${pair%%:*}"; "${pair##*:}" 2>&1; printf '```\n\n'
done
echo "## 要你亲眼确认的（设计文档 3.6 的 12 项）"
echo
echo "| # | 检查 | 类别 | 结果 |"
echo "| --- | --- | --- | --- |"
echo "| 1 | 能进桌面，分辨率和刷新率正常 | 阻断 |  |"
echo "| 2 | 内置键盘、触摸板能用 | 阻断 |  |"
echo "| 3 | Wi-Fi 能连上，30 分钟内没有断流；休眠唤醒后网卡还在、能自动重连 | 阻断 |  |"
echo "| 4 | 内置硬盘在安装器的磁盘页面里看得见 | 阻断 |  |"
echo "| 5 | 显卡是 amdgpu，会话是 Wayland | 阻断 | 见上面「脚本能判定的」 |"
echo "| 6 | 扬声器出声 | 可接受 |  |"
echo "| 7 | 麦克风能录 | 可接受 |  |"
echo "| 8 | 亮度调节、音量键、键盘背光 | 可接受 |  |"
echo "| 9 | 合盖休眠再唤醒，系统能用，时间正确 | 阻断 |  |"
echo "| 10 | 外接显示器（手边有条件就测） | 可接受 |  |"
echo "| 11 | 蓝牙 | 可接受 |  |"
echo "| 12 | 摄像头、指纹 | 可接受 |  |"
echo
echo "阻断项全部通过才回到第 4 节（安装）。Wi-Fi 完全连不上就暂停、回 Windows，把这份报告带回参照机的会话分析。"
echo "可接受项不过的，记进 work/hardware-quirks.md，装机后处理。"
} | tee "$REPORT"

echo
echo "报告已写到 $REPORT"
