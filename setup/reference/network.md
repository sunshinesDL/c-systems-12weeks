# 联网顺序与代理

> 专题，排「下载不下来」「这个要不要走代理」这类问题的时候查。

## 擦盘之后，每样东西从哪里来

| 步骤 | 需要什么 | 从哪来 | 要不要代理 |
| --- | --- | --- | --- |
| 换源、apt | 清华镜像 | 网络 | 不要 |
| Node | 离线包 | 移动硬盘 | 不要 |
| opencode | 离线包里的二进制，或 npmmirror | 移动硬盘或网络 | 不要 |
| opencode 的配置和技能 | 交接包 | 移动硬盘 | 不要 |
| Clash Verge | deb | `thinkbook-bundle/offline/` | 不要 |
| 订阅 | 用户的订阅链接 | 用户 | 不要 |
| 模型对话 | 模型服务商的接口 | 网络 | 一般不要 |
| Neovim 的插件和解析器 | GitHub | 网络 | 要 |
| 输入法的 deb、GNOME 扩展 | GitHub、extensions.gnome.org | 交接包的 `payload/offline/ime/` 里有两个 deb；扩展要下载 | 要 |
| Ghostty | snap 商店 | 网络 | 有无都行 |
| uv、Go 的压缩包，stylua 等格式化器 | GitHub | 网络 | 要 |
| npm 的语言服务器 | npmmirror | 网络 | 不要（走代理也行） |
| 输入法的离线语音模型 | 腾讯的 CDN | 网络 | 不要 |

顺序是固定的：引导段 → B-1（盘点、系统层）→ 用户起 Clash → B-2 以后。B-1 里的盘点和系统层安装都不需要代理；`apt-get full-upgrade` 的流量很大，不在 TUN 已开、直连规则（B-2）还没生效的时候跑。

## 各自的源

- **apt**：清华镜像。引导段换的源，原文件备份在同目录。
- **npm**：`https://registry.npmmirror.com`，和参照机一致（`install-user.sh` 默认用这个源）。
- **pip、uv**：`install-user.sh` 用 uv 装工具时，依次试清华、阿里、中科大、官方四个镜像。Go 的模块代理是 `goproxy.cn`。uv 和 Go 的压缩包本身在 GitHub 上，要代理。
- **GitHub**：经 Clash 的 TUN 模式。
- **TUN 的副作用**：DNS 被劫持成 fake-ip，`nslookup` 得到的不是真实 IP。排查网络问题时不要信解析结果，要看 Clash 的规则命中（B-2 的 `verify-chain.py`）。

## 执行者 A（WSL 里）：代理变量要自己带上

交互式 zsh 里往往有代理变量，opencode 起的子进程里没有。让用户在 zsh 里执行 `env | grep -i proxy`，把值照原样写进 `work/proxy.env`，每条联网命令都包着执行：

```bash
cat > work/proxy.env <<'EOF'
export http_proxy=http://127.0.0.1:<端口>
export https_proxy=$http_proxy
export no_proxy=localhost,127.0.0.1,::1
EOF

# 先验一下通不通，再照样包着每一条联网命令
( set -a; . work/proxy.env; set +a; curl -s -o /dev/null -w '%{http_code}\n' -m 15 https://github.com )
( set -a; . work/proxy.env; set +a; bash scripts/fetch-clash-deb.sh "/mnt/<盘符>/thinkbook-bundle/offline" )
```

- 值里带口令的，报告和对话里遮掉；`work/proxy.env` 含口令，不放进备份的 `config\`。
- 不改 `.zshrc`、不改系统设置（硬规则 5）。

## 执行者 B（新 Ubuntu 上）：Clash 起来之前只用直连可达的

引导段、B-1 只碰清华镜像和本地文件。B-2 做完、`proxy:github` 返回 200 之后才跑要 GitHub 的东西（`install-user.sh`、`bootstrap-nvim.sh`、输入法的扩展）。

## 下载卡住的时候

- 先分清是「没走代理」还是「代理节点不行」：`curl -s -o /dev/null -w '%{http_code}\n' -m 15 https://github.com` 的结果交给用户。
- 节点的问题交给用户在 Clash 里换节点，执行者不碰订阅（`proxy:github` 不过就是这一类）。
- `install-user.sh` 和 `bootstrap-nvim.sh` 都能续跑：整轮跑完后对没成功的步骤自动再试两遍，还不行就以非 0 退出并列出失败项。处理之后重跑同一个脚本即可，已经装好的会跳过。
