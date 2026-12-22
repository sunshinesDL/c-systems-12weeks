# 凭据重放清单

> 专题，B-5 和排障的时候查。凭据全部由用户本人处理。执行者只做右列的验证，不接触凭据的值（硬规则 6）。

| 凭据 | 在目标机的位置 | 怎么来 | 验证 |
| --- | --- | --- | --- |
| 模型的 API Key | `~/.config/opencode/secrets/zhipuai-api-key`，600 | 用户从密码管理器取，引导段放的 | 发一句话有回复 |
| 模型登录（如果参照机用的是 `opencode auth login`） | opencode 的凭据表 | 用户运行 `opencode auth login` | `opencode auth list` |
| MiniMax 的 Key | `~/.config/opencode/secrets/minimax-api-key` | 用户。这项是停用的（引导段生成配置时标的，和参照机一致），可以不放；不放的话 B-5 第 1 步会多出三行 `FAIL`，属已知 | — |
| GitHub PAT | `~/.config/opencode/secrets/github_pat`，600 | 用户 | `bash ~/Dev/env/ubuntu-dev-setup/github-cli-config/github-cli-issue-submit-skill/materials/verify-gh-issue.sh`（不带参数；令牌只在脚本内部读入，不会打印） |
| Clash 订阅 | Clash Verge 的订阅页 | 用户在界面里导入 | `/rules` 和 `verify-chain.py`（B-2） |
| Clash 控制接口的 `secret` | Clash 数据目录的 `config.yaml` | 应用自己生成 | 不用迁移，不读 |
| getnote 的 API Key | `~/.getnote/config.json`，700 和 600 | 用户走 OAuth 授权 | `getnote doctor`；验证只用只读命令 |
| bdpan 的凭据 | `~/.config/bdpan/` | 用户按 `baidu-netdisk-config` 的 SOP 登录（可选） | `verify-bdpan-setup.sh` |
| GitHub SSH 私钥 | `~/.ssh/id_ed25519_github_thinkbook` | 目标机上新生成（B-5） | `ssh -T` |
| Git 提交身份 | `~/.gitconfig` | 用户告知 | `git config --global -l` |
| WeTypeX 的身份 | `~/.local/share/fcitx5-wetypex/` | 不需要配对 | `./install.sh test` |
| 磁盘口令 | — | 用户设定，离线保存 | 开机解锁 |
| BitLocker 恢复密钥 | 备份盘的 `config\` 和密码管理器 | 用户导出 | 人工 |
| VMark 令牌 | — | 不迁移（目标机不装 VMark） | — |

## 执行者要记住的几条

- **放 Key 的文件由用户自己写**，用编辑器，不用 `echo`，免得 Key 进了 shell 历史。目录 `~/.config/opencode/secrets/` 引导段已经建好（权限 700）。
- **`~/.ssh` 的内容不读。** B-5 生成密钥之后，公钥由用户自己 `cat ~/.ssh/id_ed25519_github_thinkbook.pub` 取出来，加到 GitHub 的 Deploy keys。
- **凭据存储盖过配置里的 apiKey。** provider 认证失败先跑 `opencode auth list`，有同名条目就是它。
- **Clash 的 `secret` 运行时从 `config.yaml` 读**，不写进命令、报告或文档。
- 沙箱演练的时候这些凭据一个都没有，所以「放进去之后能不能用」要到目标机上 B-5 才算数。
