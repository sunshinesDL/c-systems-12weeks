#!/usr/bin/env bash
# 擦盘后的引导：目标机第一次进桌面之后，由用户运行（从移动硬盘上直接跑）：
#   bash /media/reborn/<卷标>/thinkbook-bundle/handoff/thinkbook-native-linux/scripts/bootstrap.sh
#
# 做什么（设计文档 5.1）：
#   0 预检：Ubuntu 26.04、LUKS 已启用、接着电源、能访问清华镜像
#   1 把交接包复制到 ~/thinkbook-native-linux/，校验 MANIFEST.sha256
#   2 等 apt 的锁
#   3 APT 源换成清华镜像，备份原文件，apt-get update           （要密码）
#   4 装 curl ca-certificates gnupg git                            （要密码）
#   5 Node 解压到 ~/.local/lib/nodejs/，核对 sha256，在 ~/.local/bin 建链接
#   6 解压 opencode 的离线包，建 ~/.local/bin/opencode，核对版本；不对就退回 npmmirror 在线装
#   7 opencode 的配置和技能落地（不含任何凭据；MiniMax 的 MCP 标成停用），放入 ubuntu-dev-setup；
#     ~/.npmrc 不存在时写入 npmmirror 的源；把 ~/.config/opencode 建成 Git 仓库（snapshot.sh 要它，2026-12-30 加）；
#     按 payload/exec-bits.txt 补回脚本的可执行位
#   8 安装 Clash Verge 的 deb（只装不启动），放 geo 文件           （要密码）
#   9 打印下一步
#
# 每一步都能重跑，已完成的跳过。全程只访问清华镜像。
# 这一步结束时终端显示的输出同时记进 ~/thinkbook-native-linux/work/bootstrap.log。
#
# 用法：bash scripts/bootstrap.sh                在目标机上正常运行
#       bash scripts/bootstrap.sh --skip-sudo    只给沙箱演练用（selftest.sh）：跳过要 sudo 的三处——换源（第 3 步）、
#                                                 装基础工具（第 4 步）、装 Clash 的 deb（第 8 步）——也不写 work/bootstrap.done。
#                                                 在目标机上不要用这个开关，用了的话这三处不会有人提醒你补
#
# 回滚：删掉 ~/thinkbook-native-linux/、~/.local/lib/nodejs/、~/.local/lib/node_modules/@opencode、
#   ~/.local/bin/ 里这次建的链接；APT 源用 /etc/apt/sources.list.d/ubuntu.sources.bak-* 恢复。

set -euo pipefail

SKIP_SUDO=0
[ "${1:-}" = "--skip-sudo" ] && SKIP_SUDO=1

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
PKG0="$(cd "$HERE/.." && pwd)"            # 交接包目录（现在还在移动硬盘上）
DEST="$HOME/thinkbook-native-linux"       # 家目录里的副本，之后都从这里跑
WORK="$DEST/work"

log() { printf '\n==> %s\n' "$*"; }
note() { printf '    %s\n' "$*"; }
die() { echo "错误：$*" >&2; exit 1; }

[ -d "$PKG0/payload" ] || die "脚本要从交接包的 scripts/ 目录里跑（现在找不到 $PKG0/payload）"

# 离线包在哪：先看交接包自己的 payload/offline/（附录 C：node、opencode 的二进制、geo 数据、输入法的 deb 都随包走，
# 也只有这样 MANIFEST.sha256 才校验得了），再看交接包外面的 offline/（设计文档 3.5 的 thinkbook-bundle\offline\：
# Clash 的 deb 由 fetch-clash-deb.sh 在目标机上下载到那里）。交接包可能在 handoff/ 或 handoff/<名字>/ 下，所以往上找三层。
# 每个文件各取先找到的那份
offline_dirs() {
  local d="$PKG0" _
  [ -d "$PKG0/payload/offline" ] && echo "$PKG0/payload/offline"
  for _ in 1 2 3 4; do
    [ "$d" != "$PKG0" ] && [ -d "$d/offline" ] && echo "$d/offline"
    d="$(dirname "$d")"
  done
  return 0
}
find_offline() { # find_offline <离线目录里的相对路径>：打印第一个含它的完整路径；都没有就不输出
  local dir
  while IFS= read -r dir; do
    [ -e "$dir/$1" ] && { echo "$dir/$1"; return 0; }
  done < <(offline_dirs)
  return 0
}
offline_where() { echo "找过的位置：$(offline_dirs | tr '\n' ' ')（都没有就是空）"; }

# ---------------------------------------------------------------------------
log "0  预检"

. /etc/os-release
[ "${VERSION_ID:-}" = "26.04" ] || die "这台机器是 ${VERSION_ID:-未知}，不是 Ubuntu 26.04。停下，交回用户决定"
[ "$(id -u)" -ne 0 ] || die "不要用 root 跑这个脚本，用普通用户：bash bootstrap.sh"
[ "$(id -u)" = 1000 ] || note "注意：当前用户的 uid 是 $(id -u)，不是 1000。clash 域 SOP 里控制接口的路径带着 users/1000，后面要相应改"

# 全盘加密：能看见 crypto_LUKS，并且根文件系统在它解出来的设备上
if lsblk -r -n -o FSTYPE | grep -qx crypto_LUKS && lsblk -r -n -o TYPE,FSTYPE | grep -q '^part crypto_LUKS'; then
  note "LUKS：已启用"
else
  die "没检测到 LUKS 加密。这和已确认的决定（1.4）不符，要不要重装由用户定。停下"
fi

# 电源：有电池就得接着电；没有电池（台式机）不算错
# 外设的电池不算：罗技鼠标、键盘的 hidpp_battery_* 的 scope 是 Device，不在充电座上时一直是 Discharging，
# 会让接着电的笔记本被当成在用电池（2026-12-28 在参照机上撞到）。系统电池没有 scope 文件
on_battery=0
for p in /sys/class/power_supply/*; do
  [ -r "$p/type" ] || continue
  [ "$(cat "$p/type")" = Battery ] || continue
  [ "$(cat "$p/scope" 2>/dev/null)" = Device ] && continue
  if [ "$(cat "$p/status" 2>/dev/null || echo Discharging)" = Discharging ]; then on_battery=1; fi
done
[ "$on_battery" = 0 ] || die "正用电池供电。引导和后面的安装要联网下载，请接上电源再来"

# 能不能访问清华镜像。新系统上还没有 curl，用 python3（Ubuntu 桌面默认有）；没有就跳过这一条
if command -v python3 >/dev/null 2>&1; then
  code="$(python3 - <<'PY' 2>/dev/null || echo 000
import urllib.request
try:
    print(urllib.request.urlopen("http://mirrors.tuna.tsinghua.edu.cn/ubuntu/", timeout=15).status)
except Exception as e:
    print(000)
PY
)"
  case "$code" in
    200|301|302) note "清华镜像：可访问（HTTP $code）" ;;
    *) die "访问清华镜像得到 $code。先确认网络，再来" ;;
  esac
else
  note "没有 python3，跳过连通性检查；第 3 步的 apt-get update 会验一次"
fi

# ---------------------------------------------------------------------------
log "1  交接包复制到家目录"

if [ -f "$DEST/MANIFEST.sha256" ] && [ "$(cd "$DEST" && sha256sum -c MANIFEST.sha256 --quiet 2>/dev/null && echo ok)" = ok ]; then
  note "家目录里已有一份且校验通过，不重新复制"
else
  if [ -e "$DEST" ] && [ -n "$(ls -A "$DEST" 2>/dev/null)" ]; then
    die "$DEST 已存在，但校验不过或是空的。为避免覆盖，请先看看里面有什么，移走或删掉再来"
  fi
  mkdir -p "$DEST"
  # 移动硬盘多是 NTFS 或 exFAT，权限位不可信：解压时按当前 umask 落权限，不保留属主。work/ 是上一台机器的，不带
  (cd "$PKG0" && tar --exclude=./work -cf - .) | (cd "$DEST" && tar --no-same-permissions -xf -)
  # 同一个问题（硬盘上的权限位不可信）：有的盘把所有文件显示成人人可写、可执行，按 umask 落权限也还是 755。
  # 普通文件去掉执行位和组/其他人的写权限，目录去掉组/其他人的写权限。包里的脚本都是用 bash 调的，不靠执行位；
  # 真正要执行位的文件在 payload/ 里，第 7 步落地之后按 exec-bits.txt 补回
  find "$DEST" -type f -exec chmod go-w,a-x {} + 2>/dev/null || true
  find "$DEST" -type d -exec chmod go-w {} + 2>/dev/null || true
  mkdir -p "$WORK"
  (cd "$DEST" && sha256sum -c MANIFEST.sha256 --quiet) || die "复制后的校验不过。移动硬盘或线可能有问题，重插后再试"
  note "已复制到 $DEST，MANIFEST.sha256 校验通过"
fi

PKG="$DEST"
PAYLOAD="$PKG/payload"
[ -f "$PAYLOAD/versions.env" ] || die "找不到 $PAYLOAD/versions.env，交接包不完整"
# shellcheck disable=SC1091
. "$PAYLOAD/versions.env"    # NODE_VERSION NODE_SHA256 OPENCODE_VERSION CLASH_VERGE_VERSION
export PATH="$HOME/.local/bin:$PATH"

mkdir -p "$WORK"
touch "$WORK/bootstrap.log"
exec > >(tee -a "$WORK/bootstrap.log") 2>&1
echo "===== bootstrap.sh  $(date '+%Y-%m-%d %H:%M:%S') ====="

# ---------------------------------------------------------------------------
log "2  等 apt 的锁"

for i in $(seq 1 120); do
  pgrep -x 'apt|apt-get|dpkg|unattended-upgrade' >/dev/null 2>&1 || break
  [ "$i" = 1 ] && note "apt / dpkg 正在跑，等它结束（最多 10 分钟）"
  sleep 5
done
pgrep -x 'apt|apt-get|dpkg' >/dev/null 2>&1 && die "apt / dpkg 10 分钟后仍在跑。停下，过一会儿重跑本脚本即可"

# ---------------------------------------------------------------------------
log "3  APT 源换成清华镜像（要密码）"

SRC=/etc/apt/sources.list.d/ubuntu.sources
TUNA='http://mirrors.tuna.tsinghua.edu.cn/ubuntu/'
count() { grep -c "$1" "$SRC" 2>/dev/null || true; }
[ -f "$SRC" ] || die "找不到 $SRC。这台机器的 APT 源布局和预期不同，交回用户处理"

if [ "$SKIP_SUDO" = 1 ]; then
  note "沙箱演练（--skip-sudo）：跳过换源和 apt-get update"
else
  if [ "$(count "^URIs: ${TUNA//\//\\/}\$")" = 2 ]; then
    note "已经是清华镜像，跳过"
  else
    n_archive="$(count '^URIs: http://\(cn\.\)\?archive\.ubuntu\.com/ubuntu/$')"
    n_security="$(count '^URIs: http://security\.ubuntu\.com/ubuntu/$')"
    if [ "$n_archive" = 1 ] && [ "$n_security" = 1 ]; then
      # 只替换两条 URIs，别的一个字不动（clash 域 SOP 第 4 节步骤 6 的做法）。Signed-By 不变，验签与镜像无关
      sed -e "s#^URIs: http://\(cn\.\)\{0,1\}archive\.ubuntu\.com/ubuntu/\$#URIs: ${TUNA}#" \
          -e "s#^URIs: http://security\.ubuntu\.com/ubuntu/\$#URIs: ${TUNA}#" "$SRC" > "$WORK/ubuntu.sources.new"
      got="$(grep -c "^URIs: ${TUNA//\//\\/}\$" "$WORK/ubuntu.sources.new" || true)"
      if [ "$got" != 2 ]; then
        echo "--- 生成的文件 ---"; cat "$WORK/ubuntu.sources.new"; echo "--- 原文件 ---"; cat "$SRC"
        die "替换后只有 $got 条 URIs 是清华，预期 2 条。没有改动任何东西，交回用户处理"
      fi
      bak="$SRC.bak-$(date +%Y%m%d)"
      sudo cp -a "$SRC" "$bak"
      sudo install -m 644 "$WORK/ubuntu.sources.new" "$SRC"
      rm -f "$WORK/ubuntu.sources.new"
      note "已换源，原文件备份为 $bak"
    else
      echo "--- $SRC ---"; cat "$SRC"
      die "APT 源文件和预期的不一样（官方源应是一条 archive 加一条 security，现在是 $n_archive 和 $n_security）。没有改动任何东西，交回用户处理"
    fi
  fi
  grep '^URIs:' "$SRC" | sed 's/^/    /'
  sudo apt-get update
  # 读回核对：返回 0 不代表写进去了
  [ "$(stat -c '%U:%G %a' "$SRC")" = "root:root 644" ] || note "注意：$SRC 的属主或权限是 $(stat -c '%U:%G %a' "$SRC")，不是 root:root 644"
  apt-cache policy 2>/dev/null | grep -E 'mirrors|archive\.ubuntu|security\.ubuntu' | sort | uniq -c | sed 's/^/    /'
fi

# ---------------------------------------------------------------------------
log "4  基础工具（要密码）"

if [ "$SKIP_SUDO" = 1 ]; then
  note "沙箱演练（--skip-sudo）：跳过 apt-get install"
  command -v curl >/dev/null || die "这台机器上没有 curl。--skip-sudo 只用于沙箱演练，要求机器上事先装好 curl 和 git"
  command -v git >/dev/null || die "这台机器上没有 git。--skip-sudo 只用于沙箱演练，要求机器上事先装好 curl 和 git"
else
  sudo apt-get install -y curl ca-certificates gnupg git
fi
command -v curl >/dev/null || die "curl 装完还是找不到"
note "curl $(curl --version | head -n 1 | awk '{print $2}')，git $(git --version | awk '{print $3}')"

# ---------------------------------------------------------------------------
log "5  Node"

NODE_DIR="$HOME/.local/lib/nodejs/node-v${NODE_VERSION}-linux-x64"
NODE_TAR="$(find_offline "node-v${NODE_VERSION}-linux-x64.tar.xz")"
if [ -x "$NODE_DIR/bin/node" ] && [ "$("$NODE_DIR/bin/node" --version)" = "v$NODE_VERSION" ]; then
  note "Node v$NODE_VERSION 已在 $NODE_DIR"
else
  [ -n "$NODE_TAR" ] || die "离线包里没有 node-v${NODE_VERSION}-linux-x64.tar.xz。$(offline_where)"
  echo "$NODE_SHA256  $NODE_TAR" | sha256sum -c - || die "Node 包的 sha256 不对，和 versions.env 登记的不一样"
  mkdir -p "$HOME/.local/lib/nodejs"
  tar -xJf "$NODE_TAR" -C "$HOME/.local/lib/nodejs"
  note "已解压到 $NODE_DIR"
fi
mkdir -p "$HOME/.local/bin"
# 和参照机同一个布局：相对链接，指向 nodejs 目录里的 bin
for b in node npm npx; do
  ln -sfn "../lib/nodejs/node-v${NODE_VERSION}-linux-x64/bin/$b" "$HOME/.local/bin/$b"
done
export PATH="$HOME/.local/bin:$PATH"
note "node $(node --version)，npm $(npm --version)"

# ---------------------------------------------------------------------------
log "6  opencode"

CLI="$HOME/.local/lib/node_modules/@opencode/cli"
want="$OPENCODE_VERSION"
got="$("$CLI/bin/opencode.exe" --version 2>/dev/null | sed -n 's/^opencode v//p' || true)"
if [ -x "$CLI/bin/opencode.exe" ] && [ "$got" = "$want" ]; then
  note "opencode v$got 已在 $CLI"
else
  TARBALL="$(find_offline npm-global.tar.xz)"
  if [ -n "$TARBALL" ]; then
    mkdir -p "$HOME/.local/lib/node_modules"
    # 里面只有 @opencode/cli/{package.json,bin/opencode.exe}：带的是 cli-linux-x64 那一份二进制，
    # 目标机的 CPU 支持 AVX2，用的正是它。另外三个 linux 平台包不带，省 800 MB
    tar -xJf "$TARBALL" -C "$HOME/.local/lib/node_modules"
    chmod 755 "$CLI/bin/opencode.exe"
  fi
  got="$("$CLI/bin/opencode.exe" --version 2>/dev/null | sed -n 's/^opencode v//p' || true)"
  if [ "$got" != "$want" ]; then
    note "离线包解压后 opencode 的版本是「${got:-跑不起来}」，不是 v$want。退回 npmmirror 在线装"
    rm -rf "$CLI"
    npm install -g --prefix "$HOME/.local" "@opencode/cli@$want" --registry=https://registry.npmmirror.com
    got="$("$CLI/bin/opencode.exe" --version 2>/dev/null | sed -n 's/^opencode v//p' || true)"
    [ "$got" = "$want" ] || die "在线装的 opencode 版本也不对（得到「${got:-跑不起来}」）。停下，把 work/bootstrap.log 交给用户"
  fi
fi
ln -sfn "../lib/node_modules/@opencode/cli/bin/opencode.exe" "$HOME/.local/bin/opencode"
note "opencode $("$HOME/.local/bin/opencode" --version 2>/dev/null)"

# ---------------------------------------------------------------------------
log "7  opencode 的配置与技能落地（不含任何凭据），npm 的源"

OC_SRC="$PAYLOAD/opencode"
OC="$HOME/.config/opencode"
mkdir -p "$OC"

# 目标不存在就放入；已存在且内容不同就记下来，不覆盖。只有本次新建的才算「落地」。
# 移动硬盘（NTFS/exFAT）上的权限位不可信，有的全显示成可写：放进去的文件一律去掉组和其他人的写权限
put() { # put <源文件> <目标文件>
  local src="$1" dst="$2" rel
  rel="${dst#$HOME/}"
  if [ -e "$dst" ]; then
    cmp -s "$src" "$dst" || DIFFER+=("$rel")
  else
    mkdir -p "$(dirname "$dst")"
    cp "$src" "$dst"
    chmod go-w "$dst"
    note "放入 $rel"
  fi
}
put_tree() { # put_tree <源目录> <目标目录>：目录里逐个文件按 put 的规则放
  local src="$1" dst="$2" f rel
  while IFS= read -r -d '' f; do
    rel="${f#"$src"/}"
    put "$f" "$dst/$rel"
  done < <(find "$src" -type f -print0)
}
DIFFER=()

put "$OC_SRC/AGENTS.md" "$OC/AGENTS.md"
put "$OC_SRC/cli.json" "$OC/cli.json"
put "$OC_SRC/README.md" "$OC/README.md"
put_tree "$OC_SRC/plugins" "$OC/plugins"
if [ -d "$OC_SRC/scripts" ]; then put_tree "$OC_SRC/scripts" "$OC/scripts"; fi
# .gitignore：参照机 ~/.config/opencode 那个 Git 仓库的忽略规则（排除 secrets/、service.json、opencode.json）。下面建仓库要用它
if [ -f "$OC_SRC/.gitignore" ]; then put "$OC_SRC/.gitignore" "$OC/.gitignore"; fi

# 主配置：从模板复制，去掉 mcp.vmark（目标机不装 VMark，留着它 MCP 连接会报错），MiniMax 标成停用，权限 600
if [ -e "$OC/opencode.json" ]; then
  note "~/.config/opencode/opencode.json 已存在，不动"
else
  node - "$OC_SRC/opencode.example.json" "$OC/opencode.json" <<'JS'
const fs = require("fs");
const [src, dst] = process.argv.slice(2);
const cfg = JSON.parse(fs.readFileSync(src, "utf8"));
if (cfg.mcp && Object.prototype.hasOwnProperty.call(cfg.mcp, "vmark")) delete cfg.mcp.vmark;
// MiniMax 的 MCP 停用：参照机真在用的配置里它就是 disabled: true，模板里漏了这一项。它的 Key 可以不放（设计文档 6.3），
// 停用之后 opencode 不再每个会话都去起它，verify.sh 的 opencode:mcp 也把「它的 Key 文件不存在」算作已知情况。
// 模板里没写 disabled 才补 true；模板里明写了的（true 或 false）以模板为准
const servers = (cfg.mcp && cfg.mcp.servers) || {};
if (Object.prototype.hasOwnProperty.call(servers, "MiniMax") && !Object.prototype.hasOwnProperty.call(servers.MiniMax, "disabled")) {
  servers.MiniMax.disabled = true;
}
fs.writeFileSync(dst, JSON.stringify(cfg, null, 2) + "\n", { mode: 0o600 });
JS
  chmod 600 "$OC/opencode.json"
  note "放入 ~/.config/opencode/opencode.json（600，已去掉 mcp.vmark，MiniMax 已停用）"
fi

# 凭据目录：只建空的，文件由用户自己放
mkdir -p "$OC/secrets" && chmod 700 "$OC/secrets"

# 技能和配置知识库
if [ -d "$PAYLOAD/skills" ]; then
  mkdir -p "$HOME/.agents/skills"
  for s in "$PAYLOAD/skills"/*/; do
    name="$(basename "$s")"
    if [ -e "$HOME/.agents/skills/$name" ]; then
      diff -rq "$s" "$HOME/.agents/skills/$name" >/dev/null 2>&1 || DIFFER+=(".agents/skills/$name/")
    else
      cp -a "$s" "$HOME/.agents/skills/$name"
      chmod -R go-w "$HOME/.agents/skills/$name"
      note "放入技能 $name"
    fi
  done
fi
if [ -d "$PAYLOAD/ubuntu-dev-setup" ]; then
  if [ ! -e "$HOME/Dev/env/ubuntu-dev-setup" ]; then
    mkdir -p "$HOME/Dev/env"
    cp -a "$PAYLOAD/ubuntu-dev-setup" "$HOME/Dev/env/"
    chmod -R go-w "$HOME/Dev/env/ubuntu-dev-setup"
    note "放入 ~/Dev/env/ubuntu-dev-setup"
  elif diff -rq "$PAYLOAD/ubuntu-dev-setup" "$HOME/Dev/env/ubuntu-dev-setup" >/dev/null 2>&1; then
    note "~/Dev/env/ubuntu-dev-setup 已与交接包一致"
  else
    DIFFER+=("Dev/env/ubuntu-dev-setup/（已存在且内容不同，不动）")
  fi
fi

# npm 的源：参照机走 npmmirror 靠的是 ~/.npmrc，这个文件不随交接包走。包里的脚本（第 6 步的在线退回、install-user.sh）都显式传了
# --registry，不受影响；受影响的是没有机会传参数的调用，比如 opencode 配置里 MCP 的 npx -y @z_ai/mcp-server。
# 没有 ~/.npmrc 才写入这一行（600：这个文件以后可能被写进鉴权令牌，参照机的也是 600）；已经有了就不动，哪怕源不是 npmmirror。
# 已有的那个文件内容不显示（npm 允许往里写令牌）
if [ -e "$HOME/.npmrc" ]; then
  if grep -qxE 'registry=https://registry\.npmmirror\.com/?' "$HOME/.npmrc"; then
    note "~/.npmrc 已存在，源已是 npmmirror，不动"
  else
    note "~/.npmrc 已存在但没写 npmmirror 的源，不动（内容不显示）。npm 的源不是 npmmirror 时，MCP 的 npx 会走官方源"
  fi
else
  (umask 077; printf 'registry=https://registry.npmmirror.com\n' > "$HOME/.npmrc")
  note "写入 ~/.npmrc：registry=https://registry.npmmirror.com（参照机的 npm 源就是它）"
fi

# 可执行位按清单补回。交接包是从移动硬盘复制来的，NTFS/exFAT 不保留权限位：可能是「全都不能执行」，也可能是「全都能执行」。
# 第 1 步的 tar 按当前 umask 落权限，上面的 cp -a 照搬源文件，两种情况下脚本的可执行位都靠不住。
# pack.sh 登记了参照机上带执行位的文件（payload/exec-bits.txt，路径相对 payload/），这里按落地后的位置补回。
# 靠它的有：ime-voice 的 ./install.sh、./rollback.sh，pkexec 调的 root-helper.sh，~/.config/opencode/scripts/snapshot.sh，
# 技能目录里的脚本。没登记的文件不动（清单外的文件不会因此变成可执行）。重跑时它们已经有执行位，不做任何事
if [ -f "$PAYLOAD/exec-bits.txt" ]; then
  n_exec=0
  while IFS= read -r rel || [ -n "$rel" ]; do
    case "$rel" in
      ubuntu-dev-setup/*) exec_dst="$HOME/Dev/env/$rel" ;;
      skills/*)            exec_dst="$HOME/.agents/$rel" ;;
      opencode/*)          exec_dst="$OC/${rel#opencode/}" ;;
      *)                   exec_dst="" ;;
    esac
    if [ -n "$exec_dst" ] && [ -f "$exec_dst" ] && [ ! -x "$exec_dst" ]; then
      chmod u+x "$exec_dst"; n_exec=$((n_exec + 1))
    fi
  done < "$PAYLOAD/exec-bits.txt"
  note "按 payload/exec-bits.txt 核对可执行位（补回 $n_exec 个；移动硬盘不保留权限位）"
fi

# ~/.config/opencode 建成 Git 仓库，和参照机一样。全局 AGENTS.md 要求「改完运行 snapshot.sh 留一个版本」，而 snapshot.sh 只往
# 所在目录的 Git 仓库里提交 AGENTS.md，没有仓库它就报「找不到 Git 仓库根目录」（2026-12-28 目标机上就是这样）。
# 只在没有 .git 时建，做一次初始提交；重跑、或用户自己已经建过的，不动。只 add 点名的这几样，不用 git add -A：
# secrets/、service.json、opencode.json 在 .gitignore 里，add 时再按路径点一遍名，双保险。没有 .gitignore 就不建（2026-12-30 加）
# 放在补执行位之后：提交记下的 scripts/snapshot.sh 要是带着执行位的，不然之后 git 一直报它改了
if [ -e "$OC/.git" ]; then
  note "~/.config/opencode 已经是 Git 仓库，不动"
elif [ ! -f "$OC/.gitignore" ]; then
  note "交接包里没有 payload/opencode/.gitignore，~/.config/opencode 没有建成 Git 仓库（snapshot.sh 用不了）"
elif ! command -v git >/dev/null 2>&1; then
  note "没有 git 命令，~/.config/opencode 没有建成 Git 仓库（装上 git 之后手工建：git init，再按 .gitignore 提交）"
else
  git_add=()
  for f in .gitignore AGENTS.md README.md cli.json opencode.example.json plugins scripts; do
    [ -e "$OC/$f" ] && git_add+=("$f")
  done
  # 这一段用 umask 022：.git 里的文件不带组可写位（和上面 put 的规则一致）。git init 放进来的示例钩子带执行位、又不在
  # exec-bits.txt 里，删掉。提交身份只对这一次提交生效：用户的 Git 身份要到 B-5 才配置
  if ( umask 022
       git -C "$OC" -c init.defaultBranch=main init -q && rm -f "$OC"/.git/hooks/*.sample \
         && git -C "$OC" add -- "${git_add[@]}" \
         && git -C "$OC" -c user.name=bootstrap -c user.email=bootstrap@localhost -c commit.gpgsign=false \
              commit -q -m "opencode 配置：交接包落地（${git_add[*]}）" ); then
    note "~/.config/opencode 建成 Git 仓库，初始提交只有：${git_add[*]}"
  else
    note "~/.config/opencode 的 Git 仓库没建成（git 的报错见上）。不影响引导，snapshot.sh 暂时用不了"
  fi
fi

if [ "${#DIFFER[@]}" -gt 0 ]; then
  echo "    这些位置已经有内容不同的文件，没有覆盖，请确认："
  printf '      - %s\n' "${DIFFER[@]}"
fi

# ---------------------------------------------------------------------------
log "8  Clash Verge：装 deb、放 geo 文件（要密码）"

if dpkg -s clash-verge >/dev/null 2>&1; then
  note "clash-verge $(dpkg-query -W -f='${Version}' clash-verge) 已装"
elif [ "$SKIP_SUDO" = 1 ]; then
  note "沙箱演练（--skip-sudo）：跳过安装 Clash Verge 的 deb"
else
  # 文件名以官方 Release 里的实际名字为准（2026-12-21 是 Clash.Verge_2.5.10_amd64.deb），只排除 arm 的
  deb=""
  while IFS= read -r dir; do
    [ -n "$deb" ] || deb="$(find "$dir" -maxdepth 1 -iname 'clash*.deb' ! -iname '*arm*' ! -iname '*aarch64*' 2>/dev/null | head -n 1)"
  done < <(offline_dirs)
  [ -n "$deb" ] || die "离线包里没有 Clash Verge 的 deb。$(offline_where)。按 6.2 在线获取：bash scripts/fetch-clash-deb.sh \"<移动硬盘上的 thinkbook-bundle/offline>\""
  [ -s "$deb" ] || die "$deb 是空文件，重新下载"
  sudo apt-get install -y "$deb"
  dpkg -s clash-verge >/dev/null 2>&1 || die "clash-verge 没装上，看上面的 apt 输出"
fi

# geo 数据放在应用首次启动之前，省掉它从网上下载（github 上的文件，这时还没有代理）。
# 已有的不覆盖：应用自己更新过的更新
GEO_DIR="$HOME/.local/share/io.github.clash-verge-rev.clash-verge-rev"
mkdir -p "$GEO_DIR"
GEO_SRC="$(find_offline geo)"
if [ -d "$GEO_SRC" ]; then
  for f in "$GEO_SRC"/*; do
    [ -e "$GEO_DIR/$(basename "$f")" ] || { cp "$f" "$GEO_DIR/"; note "放入 geo/$(basename "$f")"; }
  done
fi
# 只装不启动。启动和配置是 B-2 的事（先让用户起一次 Clash，再由执行者写规则）

# ---------------------------------------------------------------------------
if [ "$SKIP_SUDO" = 1 ]; then
  log "沙箱演练结束（--skip-sudo）"
  cat <<EOF

引导脚本跑完了，但这是沙箱演练：换源、装基础工具、装 Clash 的 deb 这三处没有做，也没有写 work/bootstrap.done。
在目标机上不要用 --skip-sudo 这个开关。

日志：$WORK/bootstrap.log
EOF
  exit 0
fi

log "引导完成"
touch "$WORK/bootstrap.done"
cat <<EOF

下一步（都在这个终端里）：
  1) 放模型的 API Key（从密码管理器取）。配置里引用的是这个文件，没有它 opencode 没有模型可用：
       touch ~/.config/opencode/secrets/zhipuai-api-key
       chmod 600 ~/.config/opencode/secrets/zhipuai-api-key
       vi ~/.config/opencode/secrets/zhipuai-api-key
  2) 启动 opencode：
       cd ~/thinkbook-native-linux && opencode
  3) 对 opencode 说：「做 B-1」

日志：$WORK/bootstrap.log
EOF
