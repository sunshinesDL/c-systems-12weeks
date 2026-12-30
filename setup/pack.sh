#!/usr/bin/env bash
# 在参照机上生成交接包。改过参照机的配置之后，跑一次：
#   bash pack.sh
#
# 做七件事：
#   1. 从参照机抽取要带走的配置（payload/ 下的东西永远是参照机文件的副本，不单独维护另一份）；
#      顺带登记 payload/ 里带执行位的文件（exec-bits.txt），目标机上 bootstrap.sh 按它补回
#   2. 组离线包 payload/offline/（Node、opencode 的二进制、geo 数据、输入法的 deb）
#   3. 生成版本表 payload/versions.env（目标机上每个工具都钉到这个版本；用 verify-toolchain.sh --dump 取，
#      两边的提取方式是同一段代码）
#   4. 密钥扫描：命中就停，只报文件和行号，不打印内容
#   5. 文档层检查：AGENTS.md、HANDOFF.md、stages/、reference/ 齐全，行数不超上限（设计文档 10.8 第 1 项）
#   6. 算 MANIFEST.sha256
#   7. 打成同级的 <目录名>-<日期>.zip 和它的 .sha256
#
# 不进包的东西：~/.config/opencode/secrets/、service.json、opencode.json、opencode 的数据库、~/.ssh、
# ~/.config/bdpan/、Clash 的 config.yaml / profiles.yaml / clash-verge.yaml / 订阅文件、WeTypeX 的身份和词库目录。
#
# 已登记的官方校验和见下面几个 *_sha() 函数。参照机的版本变了而表里没有时直接报错：先到官方发布页核对，再补表。

set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PAYLOAD="$HERE/payload"
OFFLINE="$PAYLOAD/offline"
WORK="$HERE/work"
export PATH="$HOME/.local/bin:$HOME/.local/go/bin:$HOME/go/bin:$PATH"
CLASH_DATA="$HOME/.local/share/io.github.clash-verge-rev.clash-verge-rev"
mkdir -p "$WORK"

log() { printf '\n==> %s\n' "$*"; }
die() { echo "错误：$*" >&2; exit 1; }
need() { [ -e "$1" ] || die "参照机上找不到 $1"; }
put() { # put <源> <目标>：复制并保留时间戳
  need "$1"; mkdir -p "$(dirname "$2")"; cp -p "$1" "$2"
}

# 官方发布件的校验和（node、uv、go 沿用旧交接包 2026-12-11 逐个下载核对过的登记；Clash 的 deb：2.5.10 是 2026-12-21 下载核对的，
# 2.6.0 是 2026-12-28 按 GitHub Release API 给的 digest 登记的，放进移动硬盘时 fetch-clash-deb.sh 再下载核一遍）
node_sha() { case "$1" in 26.13.1) echo 5c063e46bab0fbc1c17cc445d7ff129cbdcd0471be6ed83b6ab864f8143bc864 ;; *) return 1 ;; esac; }
uv_sha()   { case "$1" in 0.13.9)  echo a7fbaff2b9a271d85c1bdb540941090fd1ce011797b4abeb48e4dcd39c2471d5 ;; *) return 1 ;; esac; }
go_sha()   { case "$1" in 1.27.4)  echo 7226736c2339719cda28fbf3a54d71aa63bcefe376e98cef00034268dab24840 ;; *) return 1 ;; esac; }
clash_deb_sha() { case "$1" in 2.5.10) echo add8564811ba4d2305da443288d23a26c5ed19674b676a0bb58b99ec4f7d13cf ;; 2.6.0) echo 0b2f77abbb1fd0c4bbf9069b5caa537e43fc78511175da7fbfc6de6de3d46e6d ;; *) return 1 ;; esac; }
lookup() { local sum; sum="$("$1" "$2")" || die "参照机 $3 的版本是 $2，pack.sh 的校验和表里没有登记。先到官方发布页核对，补进表再打包"; echo "$sum"; }

# ---------------------------------------------------------------------------
log "1/7  抽取配置"

# Neovim：逐文件副本。local.lua 只属于 WSL，不带
rm -rf "$PAYLOAD/nvim"; cp -a "$HOME/.config/nvim" "$PAYLOAD/nvim"
rm -f "$PAYLOAD/nvim/lua/config/local.lua"
find "$PAYLOAD/nvim" -name '__pycache__' -prune -exec rm -rf {} + 2>/dev/null || true
echo "Neovim 配置：$(find "$PAYLOAD/nvim" -type f | wc -l) 个文件"

# ~/.bashrc 的受管区块（参照机逐字）
sed -n '/^# >>> desktop-align:bashrc >>>$/,/^# <<< desktop-align:bashrc <<<$/p' "$HOME/.bashrc" > "$PAYLOAD/bashrc-managed.sh"
[ "$(head -1 "$PAYLOAD/bashrc-managed.sh")" = "# >>> desktop-align:bashrc >>>" ] && [ "$(tail -1 "$PAYLOAD/bashrc-managed.sh")" = "# <<< desktop-align:bashrc <<<" ] \
  || die "~/.bashrc 里找不到完整的 desktop-align 受管区块（两个标记要各占一行）"
# 受管区块之外、目标机也要的两段：剪贴板粘贴兜底、man 中英文切换。
# 第一段的结束行是 bind -x '"\e[118;6u": _clip_paste'，行尾带着单引号，模式不能以 _clip_paste$ 结尾
# （2026-12-21 演练抓到：写错了 sed 就一直打到文件末尾，把本机专用的两行和整个 man 段都带了进来，man 段出现两次）
{
  sed -n '/^# --- 剪贴板粘贴：bash 侧只做一个兜底 ---$/,/^bind -x .*_clip_paste/p' "$HOME/.bashrc"
  echo
  sed -n '/^# ===== man 中英文切换（开始）=====$/,/^# ===== man 中英文切换（结束）=====$/p' "$HOME/.bashrc"
} > "$PAYLOAD/bashrc-extras.sh"
grep -q '^_clip_paste() {' "$PAYLOAD/bashrc-extras.sh" && grep -q '^man() {' "$PAYLOAD/bashrc-extras.sh" \
  || die "~/.bashrc 里找不到剪贴板兜底段或 man 切换段，看 pack.sh 的两个 sed 范围"
[ "$(grep -c '^_clip_paste() {' "$PAYLOAD/bashrc-extras.sh")" = 1 ] && [ "$(grep -c '^man() {' "$PAYLOAD/bashrc-extras.sh")" = 1 ] \
  || die "payload/bashrc-extras.sh 里有重复的函数定义，多半是某个 sed 范围越界了：$(grep -n '^man() {\|^_clip_paste() {' "$PAYLOAD/bashrc-extras.sh" | tr '\n' ' ')"
grep -qE 'export PATH=|Added by|/home/' "$PAYLOAD/bashrc-extras.sh" \
  && die "payload/bashrc-extras.sh 里混进了本机专用的行（export PATH、安装器加的行或写死的家目录）：$(grep -nE 'export PATH=|Added by|/home/' "$PAYLOAD/bashrc-extras.sh" | cut -c1-80 | tr '\n' ';')"
echo "~/.bashrc：受管区块 $(grep -c '' "$PAYLOAD/bashrc-managed.sh") 行；bashrc-extras $(grep -c '' "$PAYLOAD/bashrc-extras.sh") 行"

put "$HOME/.tmux.conf" "$PAYLOAD/tmux.conf"
put "$HOME/.config/ghostty/config" "$PAYLOAD/ghostty-config"
put "$HOME/.config/ubuntu-xdg-terminals.list" "$PAYLOAD/ubuntu-xdg-terminals.list"
put "$HOME/.config/fontconfig/fonts.conf" "$PAYLOAD/fontconfig-fonts.conf"

# GNOME 设置：七个键的当前值，原样登记（gsettings.sh 读这个文件）。
# toggle-overview 在参照机上就是系统默认值（@as []，Super 单按不触发概览），照样登记：目标机上按参照机的值设，不留悬念
{
  echo "# 由 pack.sh 在参照机上生成（$(date '+%Y-%m-%d %H:%M:%S')）。每行：schema|key|值。值是 gsettings get 的原样输出"
  for pair in "org.gnome.desktop.wm.keybindings switch-to-workspace-up" "org.gnome.desktop.wm.keybindings switch-to-workspace-down" \
              "org.gnome.desktop.wm.keybindings switch-to-workspace-left" "org.gnome.desktop.wm.keybindings switch-to-workspace-right" \
              "org.gnome.shell.keybindings toggle-application-view" "org.gnome.shell.keybindings toggle-overview" \
              "org.gnome.desktop.interface color-scheme"; do
    set -- $pair
    printf '%s|%s|%s\n' "$1" "$2" "$(gsettings get "$1" "$2")"
  done
} > "$PAYLOAD/gsettings.txt"
echo "GNOME 设置：$(grep -vc '^#' "$PAYLOAD/gsettings.txt") 个键"

# opencode 的配置：只带仓库里跟踪的那几样和模板，不带 opencode.json、secrets/、service.json。
# .gitignore 也带：bootstrap.sh 在目标机上把 ~/.config/opencode 建成 Git 仓库（snapshot.sh 要它），规则和参照机的相同
rm -rf "$PAYLOAD/opencode"; mkdir -p "$PAYLOAD/opencode"
for f in .gitignore AGENTS.md cli.json opencode.example.json README.md; do put "$HOME/.config/opencode/$f" "$PAYLOAD/opencode/$f"; done
cp -a "$HOME/.config/opencode/plugins" "$PAYLOAD/opencode/plugins"
[ -d "$HOME/.config/opencode/scripts" ] && cp -a "$HOME/.config/opencode/scripts" "$PAYLOAD/opencode/scripts"
find "$PAYLOAD/opencode" -name '__pycache__' -prune -exec rm -rf {} + 2>/dev/null || true
for f in opencode.json service.json; do [ -e "$PAYLOAD/opencode/$f" ] && die "payload/opencode 里混进了 $f"; done
[ -e "$PAYLOAD/opencode/secrets" ] && die "payload/opencode 里混进了 secrets/"

# 技能、配置知识库。整棵复制，两处不带：temp/ 是别的会话的活工作区；
# ime-voice/input-method-panel-caret-status-indicator/ 是进行中的工作（用户 2026-12-22 定：不进包）
rm -rf "$PAYLOAD/skills"; cp -a "$HOME/.agents/skills" "$PAYLOAD/skills"
rm -rf "$PAYLOAD/ubuntu-dev-setup"; cp -a "$HOME/Dev/env/ubuntu-dev-setup" "$PAYLOAD/ubuntu-dev-setup"
for d in temp ime-voice/input-method-panel-caret-status-indicator; do
  rm -rf "$PAYLOAD/ubuntu-dev-setup/$d"
  if [ -e "$PAYLOAD/ubuntu-dev-setup/$d" ]; then die "payload/ubuntu-dev-setup/$d 没删掉"; fi
done
find "$PAYLOAD/skills" "$PAYLOAD/ubuntu-dev-setup" -name '__pycache__' -prune -exec rm -rf {} + 2>/dev/null || true
echo "技能：$(ls -1 "$PAYLOAD/skills" | wc -l) 个目录；ubuntu-dev-setup：$(du -sh "$PAYLOAD/ubuntu-dev-setup" | cut -f1)"

# Clash Verge：只带全局扩展脚本、合并配置、DNS 设置和应用设置。订阅原文、各订阅的扩展、运行时生成物都不带
rm -rf "$PAYLOAD/clash"; mkdir -p "$PAYLOAD/clash"
for f in Script.js Merge.yaml; do [ -f "$CLASH_DATA/profiles/$f" ] && cp -p "$CLASH_DATA/profiles/$f" "$PAYLOAD/clash/$f"; done
for f in dns_config.yaml verge.yaml; do put "$CLASH_DATA/$f" "$PAYLOAD/clash/$f"; done
for f in config.yaml profiles.yaml clash-verge.yaml; do [ -e "$PAYLOAD/clash/$f" ] && die "payload/clash 里混进了 $f"; done
echo "Clash：$(ls -1 "$PAYLOAD/clash" | tr '\n' ' ')"

# fcitx5：三份配置。WeTypeX 的身份和词库在 ~/.local/share/fcitx5-wetypex/，不带
rm -rf "$PAYLOAD/fcitx5"; mkdir -p "$PAYLOAD/fcitx5"
put "$HOME/.config/fcitx5/profile" "$PAYLOAD/fcitx5/profile"
put "$HOME/.config/fcitx5/config" "$PAYLOAD/fcitx5/config"
[ -f "$HOME/.config/fcitx5/wetypex.json" ] && cp -p "$HOME/.config/fcitx5/wetypex.json" "$PAYLOAD/fcitx5/wetypex.json"

# VS Code 的 apt 源和微软的签名公钥（公钥不是密钥）
rm -rf "$PAYLOAD/apt"; mkdir -p "$PAYLOAD/apt"
put /etc/apt/sources.list.d/vscode.sources "$PAYLOAD/apt/vscode.sources"
put /usr/share/keyrings/microsoft.gpg "$PAYLOAD/apt/microsoft.gpg"

# 可执行位清单：payload/ 里在参照机上带执行位的文件（路径相对 payload/）。
# zip 和移动硬盘（NTFS/exFAT）都不保留权限位，目标机上 bootstrap.sh 落地之后按这份清单补回；
# ./install.sh、pkexec 调的 root-helper.sh、~/.config/opencode/scripts/snapshot.sh、技能目录里的脚本都靠它
(cd "$PAYLOAD" && find . -type f -perm -u+x ! -path './offline/*' | sed 's|^\./||' | LC_ALL=C sort) > "$PAYLOAD/exec-bits.txt"
[ -s "$PAYLOAD/exec-bits.txt" ] || die "payload/ 里一个带执行位的文件都没有，参照机的权限位不对"
for f in ubuntu-dev-setup/ime-voice/install.sh ubuntu-dev-setup/ime-voice/root-helper.sh ubuntu-dev-setup/ime-voice/rollback.sh opencode/scripts/snapshot.sh; do
  grep -qxF "$f" "$PAYLOAD/exec-bits.txt" || die "参照机上 $f 没有执行位；它在目标机上要用 ./ 或 pkexec 调用，先在参照机上 chmod +x 再打包"
done
echo "可执行位清单：$(grep -c '' "$PAYLOAD/exec-bits.txt") 个文件"

# ---------------------------------------------------------------------------
log "2/7  离线包"

mkdir -p "$OFFLINE/geo" "$OFFLINE/ime"
DUMP="$(bash "$HERE/scripts/verify-toolchain.sh" --dump | sed -E 's/^([A-Z0-9_]+)=/\1_VERSION=/')"
. <(printf '%s\n' "$DUMP")

# Node：官方发布件，核对登记的校验和。已有的不重下
NODE_SHA256="$(lookup node_sha "$NODE_VERSION" node)"
NODE_TAR="node-v$NODE_VERSION-linux-x64.tar.xz"
if [ -f "$OFFLINE/$NODE_TAR" ] && [ "$(sha256sum < "$OFFLINE/$NODE_TAR")" = "$NODE_SHA256  -" ]; then
  echo "Node $NODE_TAR 已在离线包里，校验和一致"
else
  echo "下载 $NODE_TAR"
  curl -fsSL --retry 10 --retry-delay 3 --connect-timeout 20 -o "$OFFLINE/$NODE_TAR.part" "https://nodejs.org/dist/v$NODE_VERSION/$NODE_TAR" \
    || curl -fsSL --retry 10 --retry-delay 3 --connect-timeout 20 -o "$OFFLINE/$NODE_TAR.part" "https://npmmirror.com/mirrors/node/v$NODE_VERSION/$NODE_TAR"
  [ "$(sha256sum < "$OFFLINE/$NODE_TAR.part")" = "$NODE_SHA256  -" ] || { rm -f "$OFFLINE/$NODE_TAR.part"; die "下载的 Node 包校验和与登记的不符"; }
  mv "$OFFLINE/$NODE_TAR.part" "$OFFLINE/$NODE_TAR"
fi

# opencode：只带 @opencode/cli 的 package.json 和 bin/opencode.exe（= cli-linux-x64 那一份，259 MB）。
# 另外三个 linux 平台包不带，省 800 MB。目标机 CPU 支持 AVX2，用的正是它（见 postinstall.mjs 的选法）
CLI_SRC="$HOME/.local/lib/node_modules/@opencode/cli"
[ -x "$CLI_SRC/bin/opencode.exe" ] || die "找不到 $CLI_SRC/bin/opencode.exe"
OC_VERSION="$(npm ls -g --depth=0 --json 2>/dev/null | python3 -c 'import json,sys; print(json.load(sys.stdin)["dependencies"]["@opencode/cli"]["version"])')"
[ "$OC_VERSION" = "${OPENCODE_VERSION:-}" ] || die "npm 包里的 opencode 是 v$OC_VERSION，opencode --version 报的是 v${OPENCODE_VERSION:-?}。后台服务没换版本？跑 opencode service restart 再打包"
if [ -f "$OFFLINE/npm-global.tar.xz" ] && [ -f "$OFFLINE/.npm-global.version" ] && [ "$(cat "$OFFLINE/.npm-global.version")" = "$OC_VERSION" ] \
   && tar -tJf "$OFFLINE/npm-global.tar.xz" >/dev/null 2>&1; then
  echo "opencode v$OC_VERSION 的离线包已在，不重打"
else
  echo "打包 opencode v$OC_VERSION 的二进制（xz，要一两分钟）"
  tar -C "$HOME/.local/lib/node_modules" -cJf "$OFFLINE/npm-global.tar.xz.part" @opencode/cli/package.json @opencode/cli/bin/opencode.exe
  mv "$OFFLINE/npm-global.tar.xz.part" "$OFFLINE/npm-global.tar.xz"; echo "$OC_VERSION" > "$OFFLINE/.npm-global.version"
fi
echo "opencode：$(du -h "$OFFLINE/npm-global.tar.xz" | cut -f1)"

# geo 数据：应用首次启动前放好，省掉它从 GitHub 下载
for f in geoip.dat geosite.dat ASN.mmdb Country.mmdb; do [ -f "$CLASH_DATA/$f" ] && cp -p "$CLASH_DATA/$f" "$OFFLINE/geo/$f"; done
# 输入法的两个 deb：ime-voice/install.sh 的 preflight 下载到这里；有就带，目标机上少下载一次
IME_CACHE="$HOME/.cache/ime-voice"
for pat in 'wowtype_*_ubuntu26.04_amd64.deb' 'fcitx5-wetypex_*_amd64.deb'; do
  f="$(ls -1 "$IME_CACHE"/$pat 2>/dev/null | sort -V | tail -n 1 || true)"
  [ -n "$f" ] && { cp -p "$f" "$OFFLINE/ime/"; echo "输入法 deb：$(basename "$f")"; }
done
echo "离线包：$(du -sh "$OFFLINE" | cut -f1)"

# ---------------------------------------------------------------------------
log "3/7  版本表 payload/versions.env"

bin_sha() { sha256sum "$HOME/.local/bin/$1" | awk '{print $1}'; }
NPM_PKGS="$(npm ls -g --depth=0 --json 2>/dev/null | python3 -c '
import json, sys
deps = json.load(sys.stdin).get("dependencies", {})
want = ["basedpyright", "bash-language-server", "prettier", "typescript-language-server", "typescript",
        "vscode-langservers-extracted", "yaml-language-server", "@getnote/cli", "@kud/opencode-sessions-cli"]
missing = [n for n in want if n not in deps]
if missing: sys.stderr.write("本机 npm 全局包里缺：%s\n" % "、".join(missing)); sys.exit(1)
print(" ".join("%s@%s" % (n, deps[n]["version"]) for n in want))')"
UV_SHA256="$(lookup uv_sha "$UV_VERSION" uv)"
GO_SHA256="$(lookup go_sha "$GO_VERSION" go)"
CLASH_DEB_SHA="$(lookup clash_deb_sha "$CLASH_VERGE_VERSION" clash-verge)"

printf '%s\n' "$DUMP" > "$PAYLOAD/versions.env.new"
{
  echo "# 由 pack.sh 在参照机上生成（$(date '+%Y-%m-%d %H:%M:%S')）。不要手改；要更新就在参照机上重跑 pack.sh。"
  echo "# <名称>_VERSION 由 scripts/verify-toolchain.sh --dump 生成，目标机核对时用的是同一段提取代码。"
  # 空值要让人在打包时就看见：哪个工具在参照机上没了，目标机上就只验装了没。
  # 用一条 awk 做完，不接管道：grep 没匹配到时退出码是 1，在 set -e -o pipefail 下会让这行赋值失败、打包中止（2026-12-22 栽过一次）
  empties="$(awk '/^[A-Z0-9_]+_VERSION=$/ { sub(/_VERSION=$/, ""); printf "%s ", $0 }' "$PAYLOAD/versions.env.new")"; empties="${empties% }"
  echo "# 值为空的（参照机上没装的工具；本次：${empties:-无}）：目标机上只验装了没。Firefox 例外：只记录、不比对（见 scripts/verify-toolchain.sh 的头注释）"
  echo "# 带 _SHA256 的是官方发布件的校验和；带 _BIN_SHA256 的是参照机 ~/.local/bin 里那个可执行文件的校验和（装完逐字节相同）。"
  cat "$PAYLOAD/versions.env.new"
  echo "OPENCODE_CLI_VERSION=$OC_VERSION"
  echo "NODE_SHA256=$NODE_SHA256"
  echo "UV_SHA256=$UV_SHA256"
  echo "GO_SHA256=$GO_SHA256"
  echo "CLASH_VERGE_DEB_SHA256=$CLASH_DEB_SHA"
  echo "RUFF_BIN_SHA256=$(bin_sha ruff)"
  echo "STYLUA_BIN_SHA256=$(bin_sha stylua)"
  echo "SHFMT_BIN_SHA256=$(bin_sha shfmt)"
  echo "MARKSMAN_BIN_SHA256=$(bin_sha marksman)"
  echo "TAPLO_BIN_SHA256=$(bin_sha taplo)"
  echo "KERNEL_VERSION=$(uname -r)"
  echo "SKILLS_COUNT=$(ls -1 "$PAYLOAD/skills" | wc -l)"
  echo "NPM_PKGS=\"$NPM_PKGS\""
} > "$PAYLOAD/versions.env"
rm -f "$PAYLOAD/versions.env.new"
sed 's/^/    /' "$PAYLOAD/versions.env" | tail -n +5 | grep -vE '^(    [A-Z0-9_]+_VERSION=|    .*_SHA256=)' ; echo "    （各 *_VERSION 和 *_SHA256 共 $(grep -cE '^[A-Z0-9_]+_(VERSION|SHA256)=' "$PAYLOAD/versions.env") 行）"

# 完整性：install-user.sh 靠版本号拼下载地址、钉安装的版本，这些一个都不能空
# （2026-12-21 演练抓到：ruff、stylua、shfmt、marksman、taplo 的版本号一度没生成，install-user.sh 一启动就报未绑定的变量）
for name in RUFF STYLUA SHFMT MARKSMAN TAPLO UV GO GOPLS NODE NPM OPENCODE NVIM; do
  eval "val=\"\${${name}_VERSION:-}\""
  [ -n "$val" ] || die "版本表缺 ${name}_VERSION：在这台参照机上取不到 $name 的版本。先确认这个工具装着、--version 能用，再重跑"
done
echo "版本表完整性：install-user.sh 和 bootstrap.sh 要用的 12 个版本号都在"

# ---------------------------------------------------------------------------
log "4/7  密钥扫描"

# 第一条：名字后面跟着足够长的值。第二条：长的十六进制或 base64 串，只查小而关键的目录（文档里的 git 哈希会误报）。
# 只报文件和行号，不打印内容。二进制文件跳过。work/secret-scan.approved 里列的「文件:行号」是人工确认过的误报
APPROVED="$WORK/secret-scan.approved"; touch "$APPROVED"
scan() { # scan <正则> <路径...>：输出「相对路径:行号」
  local re="$1"; shift
  grep -rnI -P -e "$re" "$@" --exclude-dir=.git 2>/dev/null | cut -d: -f1,2 | sed "s#^$HERE/##"
}
{
  scan '(?i)(token|secret|passw(or)?d|api[_-]?key|private[_-]?key)["'"'"']?\s*[:=]\s*["'"'"']?[A-Za-z0-9+/_\-]{24,}' "$PAYLOAD" --exclude-dir=offline --exclude=gsettings.txt
  scan '\b[0-9a-fA-F]{32,}\b' "$PAYLOAD/clash" "$PAYLOAD/fcitx5" "$PAYLOAD/opencode/opencode.example.json"
} | sort -u | grep -vxF -f "$APPROVED" > "$WORK/secret-scan.txt" || true
if [ -s "$WORK/secret-scan.txt" ]; then
  echo "密钥扫描命中 $(grep -c '' "$WORK/secret-scan.txt") 处（只列位置，不显示内容）："
  sed 's/^/    /' "$WORK/secret-scan.txt" | head -n 30
  die "停下。逐处看是不是真的密钥：是就说明抽取范围有误；确认是误报的，把「文件:行号」写进 $APPROVED 后重跑。打包前把 secret-scan.approved 和 secret-scan.txt 删掉"
fi
echo "密钥扫描：0 命中"

# ---------------------------------------------------------------------------
log "5/7  文档层（设计文档 10.8 第 1 项）"

# 给 opencode 和用户的执行文档按设计文档第 10 节裁成四部分，都进清单。缺一份或超了行数，这个包就不完整：
# AGENTS.md 每轮都跟着，长了挤占上下文；阶段文档是点名才读的，长了会把会话撑到压缩
DOCS=(
  AGENTS.md HANDOFF.md
  stages/A-1-inventory.md stages/A-2-backup.md stages/A-3-verify-offline.md
  stages/B-1-inventory-system.md stages/B-2-proxy.md stages/B-3-user-layer-nvim.md
  stages/B-4-ime.md stages/B-5-skills-github.md stages/B-6-verify.md
  stages/user/start.md stages/user/manual-backup.md stages/user/windows-image-and-recovery.md
  stages/user/live-check.md stages/user/installer.md stages/user/bootstrap.md
  reference/aliases.md reference/backup-checklist.md reference/troubleshooting.md reference/rollback.md
  reference/credentials.md reference/toolchain.md reference/network.md reference/sync-and-diffs.md
)
for f in "${DOCS[@]}"; do [ -s "$HERE/$f" ] || die "缺 $f，或者是空文件。交接包的文档层按设计文档第 10 节裁出，缺一份都不算完整"; done
extra="$(cd "$HERE" && ls -1 stages/*.md stages/user/*.md reference/*.md 2>/dev/null | grep -vxF -f <(printf '%s\n' "${DOCS[@]}") || true)"
[ -z "$extra" ] || die "stages/ 和 reference/ 里有清单之外的文档（改名了就同步改 pack.sh 的 DOCS）：$(echo "$extra" | tr '\n' ' ')"
n="$(grep -c '' "$HERE/AGENTS.md")"
[ "$n" -le 60 ] || die "AGENTS.md 有 $n 行，上限 60 行"
longest=0
for f in "$HERE"/stages/*.md; do
  m="$(grep -c '' "$f")"
  [ "$m" -le 100 ] || die "$(basename "$f") 有 $m 行，上限 100 行"
  if [ "$m" -gt "$longest" ]; then longest="$m"; fi
done
# 「脚本就是做法」：文档里点名的交接包 scripts/ 下的脚本必须真的在包里，文档和脚本不能各说各话。
# 只认前面不是路径字符的 scripts/（技能目录里也有 scripts/gh-issue.sh 这种，那是别处的东西）
ghost="$(grep -hoP '(?<![A-Za-z0-9_./-])scripts/[A-Za-z0-9_.-]+\.(sh|py|lua)' "${DOCS[@]/#/$HERE/}" | LC_ALL=C sort -u | while IFS= read -r p; do [ -e "$HERE/$p" ] || echo "$p"; done)"
[ -z "$ghost" ] || die "文档里点名的脚本在包里找不到：$(echo "$ghost" | tr '\n' ' ')"
echo "文档层：AGENTS.md $n 行；阶段文档 9 份，最长的一份 $longest 行；stages/user/ $(ls -1 "$HERE/stages/user" | wc -l) 份；reference/ $(ls -1 "$HERE/reference" | wc -l) 份"

# ---------------------------------------------------------------------------
log "6/7  校验和清单"
find "$HERE" -name '__pycache__' -prune -exec rm -rf {} + 2>/dev/null || true
(cd "$HERE" && find . -type f ! -name 'MANIFEST.sha256' ! -name '*.zip' ! -path './work/*' ! -path '*/__pycache__/*' \
  | LC_ALL=C sort | xargs -d '\n' sha256sum) > "$HERE/MANIFEST.sha256"
echo "清单里 $(grep -c '' "$HERE/MANIFEST.sha256") 个文件"

# ---------------------------------------------------------------------------
log "7/7  打包"
NAME="$(basename "$HERE")"
ZIP="$(dirname "$HERE")/$NAME-$(date +%Y%m%d).zip"
rm -f "$ZIP" "$ZIP.sha256"
if command -v zip >/dev/null 2>&1; then
  (cd "$(dirname "$HERE")" && zip -qr -X "$ZIP" "$NAME" -x '*/__pycache__/*' "$NAME/work/*")
else
  python3 - "$HERE" "$ZIP" <<'PY'
import os, sys, zipfile
root, out = sys.argv[1], sys.argv[2]; name = os.path.basename(root)
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as zf:
    for dp, dns, fns in os.walk(root):
        dns[:] = [d for d in dns if d != "__pycache__"]
        for fn in fns:
            p = os.path.join(dp, fn)
            if os.path.relpath(p, root).startswith("work" + os.sep): continue
            zf.write(p, os.path.join(name, os.path.relpath(p, root)))
PY
fi
(cd "$(dirname "$ZIP")" && sha256sum "$(basename "$ZIP")" > "$(basename "$ZIP").sha256")
echo "压缩包：$ZIP（$(du -h "$ZIP" | cut -f1)）"
cat "$ZIP.sha256"
# 这两件没有自动机制，漏过一次（2026-12-22 到 12-30 之间）：每次打包之后手工做，做法见 reference/sync-and-diffs.md
cat <<'NOTE'
打包之后还有两件事：
  1. zip 和 .sha256 拷到移动硬盘的 thinkbook-bundle/，并解压到 thinkbook-bundle/handoff/（stages/user/bootstrap.md 从那里跑引导脚本）；旧 zip 删掉
  2. 文档和脚本同步到学习仓库的 setup/，提交、推送
NOTE
