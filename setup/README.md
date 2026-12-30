# setup：环境配置文档与交接脚本

这个目录是从参照机的交接包（`~/文档/thinkbook-native-linux/`）同步过来的文档和脚本，两台机器经这个仓库共用一份：

- `HANDOFF.md`：路线图和入口
- `AGENTS.md`、`stages/`、`reference/`：按阶段给 opencode 的交接文档
- `scripts/`、`pack.sh`、`selftest.sh`：交接包里的脚本

**这里不能直接跑安装脚本**：脚本旁边的 `payload/`（配置副本和离线包）不进仓库。可运行的那一份是参照机的 `~/文档/thinkbook-native-linux/` 和移动硬盘上的交接包（zip）。

改动在交接包里做（参照机上改、重打包、演练），再把 `HANDOFF.md`、`AGENTS.md`、`stages/`、`reference/`、`scripts/`、`pack.sh`、`selftest.sh` 同步到这里提交；不要只改一边。同步的具体命令写在 `reference/sync-and-diffs.md` 里，`pack.sh` 打完包也会提醒这两件事（2026-12-30 加：12-22 到 12-30 之间漏了同步，这里一直是 12-22 的版本）。

目标机验收后写的 `env-baseline.md` 也放在这个目录。
