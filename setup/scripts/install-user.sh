#!/usr/bin/env bash
# 用户层安装（不需要 sudo）：uv、Go 工具链、gopls、语言服务器和格式化器。
# 全部装在当前用户的家目录里。每个工具的版本都钉在 payload/versions.env（参照机 pack.sh 生成的）。
#
# 用法：bash scripts/install-user.sh
# 前置：bash scripts/apply-config.sh --backup-only 已跑过（给回滚留底）；Node 已由 bootstrap.sh 装好。
#
# 幂等，可重复运行，失败可续跑。每一步在子进程里跑，一步失败或意外崩掉都不影响其余步骤；
# 整轮跑完后，对没成功的步骤自动再试两遍（经代理访问 GitHub 会间歇性地断上几分钟）；
# 最后统一列出仍然失败的项，并以非 0 退出。处理之后重跑本脚本即可续上。
# 需要联网，要代理（B-2 之后跑）。
#
# 终端只打每个步骤的标题和结果；每一步的详细输出追加在 work/install-user.log 里。
#
# 给回滚留的记录（在 ~/.setup-backup/ 里）：
#   installed-paths.txt   这次新建的路径，回滚时删除
#   stash/                被替换掉的旧文件，回滚时恢复
#
# 不装的三样，各自归别处：Neovim 和 starship 是 apt 版（install-system.sh）；Node 是离线包（bootstrap.sh）。
# 改编自旧交接包的 install-user.sh 和 nvim-config/install-user.sh；差别是所有版本都钉死并核对校验和。

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../payload/versions.env
. "$HERE/payload/versions.env"

BIN="$HOME/.local/bin"
BACKUP="$HOME/.setup-backup"
LOG="$HERE/work/install-user.log"
PYPI_MIRROR="https://mirrors.tuna.tsinghua.edu.cn/pypi/web-simple"
GOPROXY_URL="https://goproxy.cn,direct"
mkdir -p "$HERE/work"; touch "$LOG"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/opencode/handoff-install.XXXXXX" 2>/dev/null || mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
export PATH="$BIN:$HOME/.local/go/bin:$HOME/go/bin:$PATH"

FAILED=()
log() { printf '\n==> [%s] %s\n' "$(date +%H:%M:%S)" "$*"; }

fetch() { # fetch <url> <目标文件>
  # 经代理访问 GitHub 会间歇性地连不上，一断就是几分钟。单次下载要耐心：多重试、总时长给够
  curl -sS -fL --retry 15 --retry-delay 5 --retry-all-errors --retry-max-time 420 --connect-timeout 20 --max-time 900 -o "$2" "$1"
}
sha_ok() { [ -f "$1" ] && [ "$(sha256sum < "$1")" = "$2  -" ]; }

created() { # created <这次新建的路径>：记下来，回滚时删
  [ -d "$BACKUP" ] || return 0
  local list="$BACKUP/installed-paths.txt"
  grep -qxF "$1" "$list" 2>/dev/null || echo "$1" >> "$list"
}
stash() { # stash <将被替换的既有路径>：先留一份底，回滚时恢复。同一个路径只留一次
  [ -d "$BACKUP" ] || return 0
  [ -e "$1" ] || [ -L "$1" ] || return 0
  local dst="$BACKUP/stash/${1#"$HOME"/}"
  { [ -e "$dst" ] || [ -L "$dst" ]; } && return 0
  mkdir -p "$(dirname "$dst")" && cp -a "$1" "$dst" && echo "${1#"$HOME"/}" >> "$BACKUP/stash.list"
}
unzip_py() { python3 -m zipfile -e "$1" "$2"; }

# 往 BIN 里放一个本脚本管理的可执行文件。先删再放：那里若原本是指向别处的链接，直接 install 会穿过链接改别人的文件
install_bin() { # install_bin <下载好的文件> <安装名>
  mkdir -p "$BIN"
  if [ -f "$BIN/$2" ] && [ ! -L "$BIN/$2" ]; then stash "$BIN/$2"; fi
  rm -f "$BIN/$2" && install -m 755 "$1" "$BIN/$2" && echo "已安装 $BIN/$2"
}
absent_link() { # absent_link <链接> <目标>：只在不存在时才建
  local dst="$1" target="$2"
  if [ -e "$dst" ] || [ -L "$dst" ]; then echo "已存在，保留：$dst -> $(readlink "$dst" 2>/dev/null || echo '(普通文件)')"; return 0; fi
  mkdir -p "$(dirname "$dst")" && ln -s "$target" "$dst" && echo "$dst -> $target"
}
version_of() { "$1" --version 2>/dev/null | head -1; }

# ---------------------------------------------------------------------------
step_uv() {
  local want="uv $UV_VERSION" have
  have="$("$BIN/uv" --version 2>/dev/null | awk '{ print $1, $2 }')"     # 输出里还带着平台名，只比前两段
  if [ -x "$BIN/uv" ] && [ "$have" = "$want" ]; then echo "已是 $UV_VERSION，跳过"; return 0; fi
  fetch "https://github.com/astral-sh/uv/releases/download/$UV_VERSION/uv-x86_64-unknown-linux-gnu.tar.gz" "$WORK/uv.tar.gz" &&
    sha_ok "$WORK/uv.tar.gz" "$UV_SHA256" || { echo "uv 压缩包下载失败，或校验和与登记的不符" >&2; return 1; }
  rm -rf "$WORK/uv" && mkdir -p "$WORK/uv" && tar -xzf "$WORK/uv.tar.gz" -C "$WORK/uv" &&
    install_bin "$WORK/uv/uv-x86_64-unknown-linux-gnu/uv" uv && install_bin "$WORK/uv/uv-x86_64-unknown-linux-gnu/uvx" uvx
}

step_go() {
  if [ "$(head -n 1 "$HOME/.local/go/VERSION" 2>/dev/null || true)" = "go$GO_VERSION" ]; then
    echo "已是 go$GO_VERSION，跳过"
  else
    if [ -e "$HOME/.local/go" ]; then echo "~/.local/go 已存在但不是 go$GO_VERSION。为避免覆盖，请先手动处理后再运行。" >&2; return 1; fi
    fetch "https://go.dev/dl/go$GO_VERSION.linux-amd64.tar.gz" "$WORK/go.tar.gz" &&
      sha_ok "$WORK/go.tar.gz" "$GO_SHA256" || { echo "Go 压缩包下载失败，或校验和与登记的不符" >&2; return 1; }
    mkdir -p "$HOME/.local" && tar -xzf "$WORK/go.tar.gz" -C "$HOME/.local" || return 1
    created "$HOME/.local/go"
  fi
  "$HOME/.local/go/bin/go" version || return 1
  if [ ! -e "$HOME/.config/go" ]; then
    "$HOME/.local/go/bin/go" env -w GOPROXY="$GOPROXY_URL" && created "$HOME/.config/go"
  else
    "$HOME/.local/go/bin/go" env -w GOPROXY="$GOPROXY_URL"
  fi
}

step_gopls() {
  local want="golang.org/x/tools/gopls v$GOPLS_VERSION" whole=0
  if [ -x "$HOME/go/bin/gopls" ] && [ "$("$HOME/go/bin/gopls" version 2>/dev/null)" = "$want" ]; then echo "已是 v$GOPLS_VERSION，跳过"; return 0; fi
  [ -x "$HOME/.local/go/bin/go" ] || { echo "Go 未安装，跳过" >&2; return 1; }
  # ~/go 原本没有的话，gopls 和模块缓存都在这次新建的 ~/go 里，回滚时整个删；原本有的话只处理 gopls 这一个文件
  if [ ! -d "$HOME/go" ]; then whole=1; else stash "$HOME/go/bin/gopls"; fi
  "$HOME/.local/go/bin/go" install "golang.org/x/tools/gopls@v$GOPLS_VERSION" || return 1
  if [ "$whole" = 1 ]; then created "$HOME/go"; else created "$HOME/go/bin/gopls"; fi
  "$HOME/go/bin/gopls" version
}

# ruff 走 PyPI 镜像：wheel 是 Astral 官方发布的，uv 会校验哈希。镜像不行就换，最后退回官方源
# （旧交接包实测：uv 请求清华镜像的 ruff 索引得到 404，阿里云、中科大正常，官方源经代理慢但能用）
step_ruff() {
  local want="ruff $RUFF_VERSION" i idx
  if [ -x "$BIN/ruff" ] && [ "$(version_of "$BIN/ruff")" = "$want" ]; then echo "已是 $RUFF_VERSION，跳过"; return 0; fi
  [ -x "$BIN/uv" ] || { echo "uv 未安装，跳过" >&2; return 1; }
  stash "$HOME/.local/share/uv/tools/ruff"
  local py=()
  command -v python3 >/dev/null 2>&1 && py=(--python "$(command -v python3)")    # 用系统自带的 Python，不让 uv 去 GitHub 下一份
  for idx in "$PYPI_MIRROR" "https://mirrors.aliyun.com/pypi/simple/" "https://mirrors.ustc.edu.cn/pypi/simple/" "https://pypi.org/simple"; do
    for i in 1 2 3; do
      if "$BIN/uv" tool install "ruff==$RUFF_VERSION" --default-index "$idx" "${py[@]}"; then
        printf '已从 %s 装好\n' "$idx"; created "$HOME/.local/share/uv/tools/ruff"; return 0
      fi
      echo "第 $i 次失败（源：$idx），5 秒后重试" >&2; sleep 5
    done
  done
  created "$HOME/.local/share/uv/tools/ruff"
  [ "$(version_of "$BIN/ruff")" = "$want" ]
}

step_npm() {
  command -v npm >/dev/null 2>&1 || { echo "找不到 npm，跳过（Node 没装上：引导段 bootstrap.sh 没跑完？）" >&2; return 1; }
  local registry="${HANDOFF_NPM_REGISTRY:-https://registry.npmmirror.com}" pkg name dir
  # 先留底再安装：这几个包若原本就有，旧版本要在被覆盖之前存进 stash（顺序反了存进去的就是新的）
  # shellcheck disable=SC2086
  for pkg in $NPM_PKGS; do stash "$HOME/.local/lib/node_modules/${pkg%@*}"; done
  echo "装：$NPM_PKGS"
  # 不改用户的 npm 配置：安装位置和源都在命令行上指定。镜像装不上就退回官方源再试一次
  # shellcheck disable=SC2086
  if ! npm install -g --prefix "$HOME/.local" --registry "$registry" $NPM_PKGS; then
    # shellcheck disable=SC2086
    npm install -g --prefix "$HOME/.local" $NPM_PKGS || return 1
  fi
  # shellcheck disable=SC2086
  for pkg in $NPM_PKGS; do
    name="${pkg%@*}"; dir="$HOME/.local/lib/node_modules/$name"
    created "$dir"; [ -d "$dir" ] || { echo "没有装上 $name" >&2; return 1; }
  done
  for name in typescript-language-server basedpyright-langserver yaml-language-server bash-language-server \
    vscode-html-language-server vscode-css-language-server vscode-json-language-server prettier; do
    [ -x "$BIN/$name" ] || { echo "缺少 $name" >&2; return 1; }
  done
}

# 下面四个是官方的静态可执行文件。上游没有统一发布校验和，所以装完之后拿它和参照机上的同一个文件逐字节比对
# （versions.env 里的 _BIN_SHA256）
from_release() { # from_release <名称> <地址> <解包后可执行文件的相对路径> <目标名> <期望校验和>
  local name="$1" url="$2" inner="$3" dest="$4" want="$5"
  if [ -f "$BIN/$dest" ] && [ "$(sha256sum < "$BIN/$dest")" = "$want  -" ]; then echo "$dest 已安装，且与参照机上的文件一致，跳过"; return 0; fi
  rm -rf "$WORK/$name" && mkdir -p "$WORK/$name/x"
  fetch "$url" "$WORK/$name/asset" || { echo "$name 下载失败" >&2; return 1; }
  case "$url" in
    *.zip) unzip_py "$WORK/$name/asset" "$WORK/$name/x" ;;
    *.gz) gunzip -c "$WORK/$name/asset" > "$WORK/$name/x/$inner" ;;
    *) cp "$WORK/$name/asset" "$WORK/$name/x/$inner" ;;
  esac || return 1
  [ "$(sha256sum < "$WORK/$name/x/$inner")" = "$want  -" ] || { echo "$name 解包出来的文件与参照机上的不一致，不安装" >&2; return 1; }
  install_bin "$WORK/$name/x/$inner" "$dest"
  "$BIN/$dest" --version 2>/dev/null | head -1
}
step_stylua()   { from_release stylua "https://github.com/JohnnyMorganz/StyLua/releases/download/v$STYLUA_VERSION/stylua-linux-x86_64.zip" stylua stylua "$STYLUA_BIN_SHA256"; }
step_shfmt()    { from_release shfmt "https://github.com/mvdan/sh/releases/download/v$SHFMT_VERSION/shfmt_v${SHFMT_VERSION}_linux_amd64" shfmt shfmt "$SHFMT_BIN_SHA256"; }
step_marksman() { from_release marksman "https://github.com/artempyanykh/marksman/releases/download/$MARKSMAN_VERSION/marksman-linux-x64" marksman marksman "$MARKSMAN_BIN_SHA256"; }
step_taplo()    { from_release taplo "https://github.com/tamasfe/taplo/releases/download/$TAPLO_VERSION/taplo-linux-x86_64.gz" taplo taplo "$TAPLO_BIN_SHA256"; }

# Ubuntu 下命令名和包名不一致：fd-find 提供的是 fdfind，bat 提供的是 batcat。Neovim 和日常使用都认 fd / bat
step_links() {
  local pair src dst
  for pair in "/usr/bin/fdfind fd" "/usr/bin/batcat bat"; do
    src="${pair% *}"; dst="${pair#* }"
    if [ ! -x "$src" ]; then echo "跳过：$src 不存在（系统层还没装，见 install-system.sh）"; else absent_link "$BIN/$dst" "$src"; fi
  done
}

# ---------------------------------------------------------------------------
mkdir -p "$BIN"
STEP_NAMES=("uv $UV_VERSION" "Go 工具链 go$GO_VERSION" "gopls v$GOPLS_VERSION" "ruff $RUFF_VERSION" "npm：语言服务器、getnote、sessions-cli"
            "stylua $STYLUA_VERSION" "shfmt $SHFMT_VERSION" "marksman $MARKSMAN_VERSION" "taplo $TAPLO_VERSION" "fd / bat 链接")
STEP_FNS=(step_uv step_go step_gopls step_ruff step_npm step_stylua step_shfmt step_marksman step_taplo step_links)

# 每一步的输出都进日志；终端只有一行结果
run_step() { # run_step <函数名> <显示名>
  local before lines
  before="$(grep -c '' "$LOG")"
  if ( "$1" ) >> "$LOG" 2>&1; then
    printf '  [通过] %s\n' "$2"; return 0
  fi
  lines="$(grep -c '' "$LOG")"
  printf '  [失败] %s —— 日志最后几行：\n' "$2"
  tail -n +"$((before + 1))" "$LOG" | tail -n 4 | sed 's/^/           /' | cut -c1-160
  return 1
}

FAILED_FNS=()
for i in "${!STEP_FNS[@]}"; do
  log "${STEP_NAMES[$i]}"
  run_step "${STEP_FNS[$i]}" "${STEP_NAMES[$i]}" && continue
  FAILED_FNS+=("${STEP_FNS[$i]}"); FAILED+=("${STEP_NAMES[$i]}")
done

# 整轮跑完后，对没成功的步骤再试两遍。网络断几分钟时单个下载撑不过去，过一会儿再跑就好了；每步幂等，重跑没有副作用
for pass in 2 3; do
  [ "${#FAILED_FNS[@]}" -gt 0 ] || break
  log "有 ${#FAILED_FNS[@]} 个步骤没有成功，等 45 秒后只重试它们（第 $pass 遍）"
  sleep 45; keep_fns=(); keep_names=()
  for j in "${!FAILED_FNS[@]}"; do
    log "重试：${FAILED[$j]}"
    run_step "${FAILED_FNS[$j]}" "${FAILED[$j]}" && continue
    keep_fns+=("${FAILED_FNS[$j]}"); keep_names+=("${FAILED[$j]}")
  done
  FAILED_FNS=("${keep_fns[@]}"); FAILED=("${keep_names[@]}")
done

# ---------------------------------------------------------------------------
log "逐项核对（期望 ←→ 实际）"
check() { # check <工具> <期望> <实际>
  if [ "$2" = "$3" ]; then printf '  %-26s %s\n' "$1" "$3"
  else printf '  %-26s 期望 %s，实际 %s\n' "$1" "$2" "${3:-(找不到)}"; FAILED+=("$1 的版本"); fi
}
check "node（引导段装的）" "v$NODE_VERSION" "$(node --version 2>/dev/null)"
check "uv" "uv $UV_VERSION" "$("$BIN/uv" --version 2>/dev/null | awk '{ print $1, $2 }')"
check "go" "go version go$GO_VERSION linux/amd64" "$("$HOME/.local/go/bin/go" version 2>/dev/null)"
check "gopls" "golang.org/x/tools/gopls v$GOPLS_VERSION" "$("$HOME/go/bin/gopls" version 2>/dev/null)"
check "ruff" "ruff $RUFF_VERSION" "$(version_of "$BIN/ruff")"
check "stylua" "stylua $STYLUA_VERSION" "$(version_of "$BIN/stylua")"
check "shfmt" "v$SHFMT_VERSION" "$(version_of "$BIN/shfmt")"
check "marksman" "$MARKSMAN_VERSION" "$("$BIN/marksman" --version 2>/dev/null)"
check "taplo" "taplo $TAPLO_VERSION" "$(version_of "$BIN/taplo")"
# shellcheck disable=SC2086
for pkg in $NPM_PKGS; do
  # 带作用域的包名形如 @getnote/cli@1.12.0，版本号在最后一个 @ 之后：要用 ##（最长前缀），# 会在作用域的 @ 处停下
  want="${pkg##*@}"; name="${pkg%@"$want"}"
  got="$(python3 -c 'import json,sys
try:
    print(json.load(open(sys.argv[1]))["version"])
except Exception:
    pass' "$HOME/.local/lib/node_modules/$name/package.json" 2>/dev/null)"
  check "npm:$name" "$want" "$got"
done

# 记下这次在 ~/.local/bin 里新建的条目：备份时没有、现在有的。回滚时据此删，不用手写名单（手写的漏过）
if [ -d "$BACKUP" ] && [ -f "$BACKUP/local-bin-before.txt" ]; then
  : > "$BACKUP/bin-created.txt"
  while IFS= read -r name; do grep -qxF "$name" "$BACKUP/local-bin-before.txt" || printf '%s\n' "$name" >> "$BACKUP/bin-created.txt"; done < <(ls -1A "$BIN" 2>/dev/null)
fi
[ -d "$BACKUP" ] || { echo; echo "注意：之前没有先做备份（apply-config.sh --backup-only），被替换的旧文件没有留底，回滚时恢复不了。"; }

if [ "${#FAILED[@]}" -gt 0 ]; then
  printf '\n失败的步骤：'; printf '「%s」' "${FAILED[@]}"; echo
  echo "联网的步骤失败时，多半是代理没通（B-2 没做完？）。处理之后直接重跑本脚本即可续上。"
  echo "详细日志：$LOG"
  exit 1
fi
echo "全部步骤成功。详细日志：$LOG"
