#!/usr/bin/env bash
# 下载 Clash Verge Rev 的 deb 并登记校验和。执行者 A 在目标机上跑（设计文档 3.5）：
#   bash scripts/fetch-clash-deb.sh <目标目录>
# 目标目录是移动硬盘上的 thinkbook-bundle/offline/。校验和记进上一级的 SHA256SUMS。
#
# 版本以 payload/versions.env 的 CLASH_VERGE_VERSION 为准（参照机上装的那个）。从官方 GitHub Release
# 找 x86_64 / amd64 的 deb。文件在 GitHub 上，要走代理：代理变量照旧交接文档 5.1 的做法包着传进来。
#
# 幂等：目标目录里已有同名、同校验和的文件就不重下。参照机上真实下载过一次。

set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG="$(cd "$HERE/.." && pwd)"
DEST="${1:-}"
[ -n "$DEST" ] || { echo "用法：bash fetch-clash-deb.sh <目标目录>" >&2; exit 1; }
[ -d "$PKG/payload" ] && [ -f "$PKG/payload/versions.env" ] && . "$PKG/payload/versions.env"
V="${CLASH_VERGE_VERSION:-2.5.10}"
REPO="clash-verge-rev/clash-verge-rev"

log() { printf '\n==> %s\n' "$*"; }
die() { echo "错误：$*" >&2; exit 1; }

mkdir -p "$DEST"
SUMS="$(cd "$DEST/.." && pwd)/SHA256SUMS"

log "从 GitHub Release v$V 找 amd64 的 deb"

# 先走 API（github.com 主站不稳时也可用），拿到所有资产的下载地址
urls=""
for u in "https://api.github.com/repos/$REPO/releases/tags/v$V" "https://github.com/$REPO/releases/expanded_assets/v$V"; do
  if body="$(curl -fsSL --retry 5 --retry-delay 3 --connect-timeout 20 -m 60 "$u" 2>/dev/null)"; then
    urls="$(printf '%s' "$body" | grep -oE 'https://[^"<> ]+\.deb' || true)"
    [ -n "$urls" ] && break
  fi
done
[ -n "$urls" ] || die "两次都没拿到 Release v$V 的资产清单。确认代理能访问 GitHub 后重试"

# 只要 x86_64 / amd64，排除 arm 的。资产命名随版本变过，这里两种写法都认
pick="$(printf '%s\n' "$urls" | grep -E '(amd64|x86_64)' | grep -viE 'arm|aarch' | head -n 1)"
[ -n "$pick" ] || { echo "Release 里找不到 amd64 的 deb。现有的 deb："; printf '%s\n' "$urls" | grep '\.deb$' | sed 's/^/  /'; die "停止"; }
name="${pick##*/}"
file="$DEST/$name"
log "选中 $name"

want="$(sha256sum "$file" 2>/dev/null | awk '{print $1}' || true)"
if [ -s "$file" ] && grep -q "  offline/$name\$" "$SUMS" 2>/dev/null && grep -q "^$want  offline/$name\$" "$SUMS" 2>/dev/null; then
  log "已有且校验和一致，不重下"
else
  log "下载到 $file"
  curl -fL --retry 15 --retry-delay 3 --retry-max-time 900 --connect-timeout 20 -C - -o "$file" "$pick"
fi
[ -s "$file" ] || die "下载得到的是空文件"
if command -v dpkg-deb >/dev/null 2>&1; then
  dpkg-deb -I "$file" >/dev/null 2>&1 || die "$file 不是有效的 deb"
fi
got="$(sha256sum "$file" | awk '{print $1}')"

log "登记进 $SUMS"
touch "$SUMS"
# 同名的旧行先去掉，再追加；路径写成相对 bundle 的 offline/<名字>
grep -v "  offline/$name\$" "$SUMS" > "$SUMS.tmp" || true
printf '%s  offline/%s\n' "$got" "$name" >> "$SUMS.tmp"
mv "$SUMS.tmp" "$SUMS"
grep "offline/$name\$" "$SUMS"

# 包里的版本号也核一下，防止 Release 页面的标签和包不一致
if command -v dpkg-deb >/dev/null 2>&1; then
  inpkg="$(dpkg-deb -f "$file" Version 2>/dev/null || echo '?')"
  case "$inpkg" in
    "$V"*) log "包里的 Version 是 $inpkg，和 v$V 一致" ;;
    *)     echo "注意：包里的 Version 是 $inpkg，和 v$V 不完全一致。给用户看一眼再决定用不用" ;;
  esac
fi
log "完成"
