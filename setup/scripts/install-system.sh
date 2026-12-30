#!/usr/bin/env bash
# 系统层安装（擦盘后，目标机的原生 Ubuntu 26.04 上）。由用户以 root 运行：
#   sudo bash scripts/install-system.sh
#
# 做什么（设计文档 5.3）：
#   1. 确认 APT 源已是清华镜像，apt-get update 和 apt-get full-upgrade
#   2. 装学习工具链（附录 B 里来源是 apt 的那些）
#   3. 跑 nvim-config/install-system.sh（交接包 payload 里的那份）
#   4. 装 Ghostty 的 snap（classic）并 hold 在这个版本；不装 apt 版
#   5. 配微软的 apt 源，装 VS Code（deb）
#   6. 装可选加装的那批工具，个别装不上只记下
#   7. 把各工具的版本写进 work/system-versions.txt
#
# 幂等，可重跑。只新增软件包和两个源文件（vscode.sources、microsoft.gpg），不卸载、不降级。
# 需要联网；full-upgrade 可能要 20～40 分钟。终端显示的输出同时记进 work/install-system.log。
#
# 回滚（不在 rollback.sh 的范围内，那个只管用户层配置）：
#   snap refresh --unhold ghostty && snap remove ghostty
#   rm /etc/apt/sources.list.d/vscode.sources /usr/share/keyrings/microsoft.gpg && apt-get update
#   apt-get remove 这台机器上装的包（apt 日志 /var/log/apt/history.log 里有清单）

set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
PKG="$(cd "$HERE/.." && pwd)"
PAYLOAD="$PKG/payload"
WORK="$PKG/work"

log() { printf '\n==> %s\n' "$*"; }
die() { echo "错误：$*" >&2; exit 1; }

# ---------------------------------------------------------------------------
log "预检"

[ "$(id -u)" -eq 0 ] || die "需要 root：sudo bash $0"
[ -n "${SUDO_USER:-}" ] || die "请用 sudo 运行（脚本要知道原用户是谁）"
[ -r /etc/os-release ] && . /etc/os-release
[ "${VERSION_ID:-}" = "26.04" ] || die "这台机器是 ${VERSION_ID:-未知}，不是 Ubuntu 26.04。停下，交回用户决定"
[ -d "$PAYLOAD" ] || die "找不到 $PAYLOAD：脚本要从交接包目录里跑"
[ -r "$PAYLOAD/apt/vscode.sources" ] && [ -r "$PAYLOAD/apt/microsoft.gpg" ] || die "payload/apt/ 里缺 vscode.sources 或 microsoft.gpg"

SRC=/etc/apt/sources.list.d/ubuntu.sources
n_tuna="$(grep -c '^URIs: http://mirrors.tuna.tsinghua.edu.cn/ubuntu/$' "$SRC" 2>/dev/null || true)"
[ "$n_tuna" = 2 ] || die "$SRC 里的两条 URIs 不都是清华镜像（现在是 $n_tuna 条）。先跑完 bootstrap.sh 再来；仍不对就交回用户"

# 新装的系统常在后台跑更新。有 apt / dpkg 在跑就等它结束，最多等 10 分钟
wait_apt() {
  local i
  for i in $(seq 1 120); do
    pgrep -x 'apt|apt-get|dpkg|unattended-upgrade' >/dev/null 2>&1 || return 0
    [ "$i" = 1 ] && echo "    apt / dpkg 正在跑，等它结束（最多 10 分钟）"
    sleep 5
  done
  die "apt / dpkg 10 分钟后仍在跑。停下，交回用户处理"
}
wait_apt

mkdir -p "$WORK"
touch "$WORK/install-system.log" "$WORK/system-versions.txt"
chown "$SUDO_USER:" "$WORK" "$WORK/install-system.log" "$WORK/system-versions.txt" 2>/dev/null || true
# 从这里起，终端上看到的都追加进日志（文件属主已定，tee 以 root 追加不改属主）
exec > >(tee -a "$WORK/install-system.log") 2>&1
echo "===== install-system.sh  $(date '+%Y-%m-%d %H:%M:%S') ====="

export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a

# ---------------------------------------------------------------------------
log "1/6  APT 源已是清华；apt-get update 和 full-upgrade"

wait_apt
apt-get update
# 新装的系统第一次升级可能要换内核，20～40 分钟
apt-get -y full-upgrade

# ---------------------------------------------------------------------------
log "2/6  学习工具链"

# starship、zoxide 是 apt 版的 shell 工具（reference/toolchain.md 基线表）；2026-12-28 在目标机上发现漏了
TOOLCHAIN=(
  build-essential gdb valgrind strace ltrace binutils cmake ninja-build pkg-config
  autoconf automake libtool git gh openssh-client rsync curl ca-certificates
  python3 python3-venv man-db manpages-dev manpages-zh apache2-utils
  tmux ripgrep fd-find bat starship zoxide clangd clang-format fonts-noto-cjk fonts-noto-cjk-extra
)
apt-get -y install "${TOOLCHAIN[@]}"

# ---------------------------------------------------------------------------
log "3/6  Neovim 的系统层（nvim-config/install-system.sh）"

# 跑交接包 payload 里的那份，不依赖家目录里的副本在不在
bash "$PAYLOAD/ubuntu-dev-setup/nvim-config/install-system.sh"

# ---------------------------------------------------------------------------
log "4/6  Ghostty（snap，classic）"

command -v snap >/dev/null 2>&1 || die "找不到 snap 命令。snapd 没装或没起来，交回用户处理"
# apt 版和 snap 版并存时命令指向 apt 版、图标却是 snap 的（terminal-config 的红线）。新机器不该有，有就停下
if dpkg -s ghostty >/dev/null 2>&1; then
  die "这台机器装着 apt 版的 ghostty。两个版本不能并存，卸载属于删除操作，交回用户处理"
fi
if ! snap list ghostty >/dev/null 2>&1; then
  # 全新系统上 snapd 可能还在做首次 seeding，装不上就等一等再试
  installed=0
  for i in $(seq 1 12); do
    if snap install ghostty --classic; then installed=1; break; fi
    echo "    snap install 第 $i 次没成功，10 秒后重试"
    sleep 10
  done
  [ "$installed" = 1 ] || die "snap install ghostty 12 次都没成功。交回用户处理"
fi
# 和参照机一样 hold：两台机器的 Ghostty 版本要一致（附录 B 是 1.4.0），不让它自动升级。
# 想放开：sudo snap refresh --unhold ghostty
# Ubuntu 26.04 的 snapd（2.78）没有 hold 子命令，只有 refresh --hold（2026-12-28 在目标机上撞到）：有 hold 就用，没有就用 refresh --hold=forever
snap hold ghostty 2>/dev/null || snap refresh --hold=forever ghostty
echo "ghostty: $(snap list ghostty | tail -n 1)"

# ---------------------------------------------------------------------------
log "5/6  VS Code（deb，微软官方 apt 源）"

# 源文件和公钥是参照机那两份的副本。公钥不是密钥，可以带
install -m 644 "$PAYLOAD/apt/vscode.sources" /etc/apt/sources.list.d/vscode.sources
install -m 644 "$PAYLOAD/apt/microsoft.gpg" /usr/share/keyrings/microsoft.gpg
# 和参照机一致：加源这一项由本脚本做了，不再让包的安装脚本重复加；不注册 copilot 命令
echo 'code code/add-microsoft-repo boolean true' | debconf-set-selections
echo 'code code/add-copilot-command boolean false' | debconf-set-selections
wait_apt
apt-get update
apt-get -y install code
# 微软的安装脚本只写源不拉索引，装完补一次，之后才能收到更新（vscode-config 的记录）
apt-get update

# ---------------------------------------------------------------------------
log "6/6  可选加装的工具"

# 对学系统和后端有帮助，但不进两台机器的共同基线（附录 B 末尾）。个别装不上只记下，不整段放弃
OPTIONAL=(clang lld shellcheck jq tree wget python3-pip netcat-openbsd tcpdump iperf3 dnsutils)
optional_failed=()
for p in "${OPTIONAL[@]}"; do
  if ! apt-get -y install "$p"; then
    echo "    可选的 $p 装不上，跳过"
    optional_failed+=("$p")
  fi
done

# ---------------------------------------------------------------------------
log "各工具的版本（同时写进 work/system-versions.txt）"

# 第一行就是版本的命令。取不到就记「未装」，不让 set -e 中断
ver() { # ver <标签> <命令...>
  local label="$1" out; shift
  if out="$("$@" 2>&1 | head -n 1)" && [ -n "$out" ]; then
    printf '%-12s %s\n' "$label" "$out"
  else
    printf '%-12s %s\n' "$label" "未装或不可用"
  fi
}
dpkg_ver() { # dpkg_ver <标签> <包名>
  local v
  v="$(dpkg-query -W -f='${Version}' "$2" 2>/dev/null || true)"
  printf '%-12s %s\n' "$1" "${v:-未装}"
}

{
  echo "# install-system.sh 于 $(date '+%Y-%m-%d %H:%M:%S') 采集。和 payload/versions.env 对照用 verify-toolchain.sh"
  ver gcc gcc -dumpversion
  ver g++ g++ -dumpversion
  ver make make --version
  ver gdb gdb --version
  ver valgrind valgrind --version
  ver strace strace --version
  ver ltrace ltrace --version
  ver objdump objdump --version
  ver cmake cmake --version
  ver ninja ninja --version
  ver pkg-config pkg-config --version
  ver git git --version
  ver gh gh --version
  ver python3 python3 --version
  ver curl curl --version
  ver clangd clangd --version
  ver clang-format clang-format --version
  ver nvim nvim --version
  ver starship starship --version
  ver fzf fzf --version
  ver zoxide zoxide --version
  ver tmux tmux -V
  ver rg rg --version
  ver fdfind fdfind --version
  ver batcat batcat --version
  ver ghostty ghostty +version
  # code 的包装脚本不让 root 直接运行（不带 --user-data-dir 就报错退出），本脚本用 sudo 跑，--version 拿不到版本；
  # 改为查 deb 包的版本号（2026-12-28 在目标机上撞到：表里记成「未装」，实际装着）
  dpkg_ver code code
  dpkg_ver ab apache2-utils
  dpkg_ver manpages-dev manpages-dev
  dpkg_ver manpages-zh manpages-zh
  dpkg_ver noto-cjk fonts-noto-cjk
} | tee "$WORK/system-versions.txt"

if [ "${#optional_failed[@]}" -gt 0 ]; then
  echo
  echo "可选加装里没装上的：${optional_failed[*]}"
fi
chown "$SUDO_USER:" "$WORK/system-versions.txt" "$WORK/install-system.log" 2>/dev/null || true

log "完成"
echo "版本表在 $WORK/system-versions.txt。让 opencode 核对它和 payload/versions.env。"
