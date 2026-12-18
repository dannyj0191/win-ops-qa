# Changelog

All notable changes to this project are documented in this file.

## [2.2.0] - 2026-12-18

### Added
- **安装位置策略**：系统级共享依赖装 C 盘、程序专属依赖装程序目录内、普通程序本体优先非 C 盘短路径；Agent 提示词新增专章，`playbook.md` 新增第 11 节，变更确认单模板新增「安装位置策略」行。

## [2.1.0] - 2026-12-18

### Added
- 新增只读脚本 `skills/win-ops-qa/scripts/Test-PathLength.ps1`：读取 `LongPathsEnabled`，统计关键路径与 PATH 字符数，扫描目录最长完整路径及 ≥200 / ≥260 条目，输出判定与建议。
- `Inspect-WinOps.ps1` 新增长路径开关、关键路径长度、PATH 长度巡检项，超阈值自动计入异常清单。
- `playbook.md` 新增「路径长度限制与规避」与「回滚与收尾检查清单」章节；确认单模板新增「路径长度」行。

### Changed
- Agent 提示词：安装前强制做短路径规划（安装根 ≤ 20 字符），失败定位顺序将「路径长度是否超 260」提前；环境经验新增 MAX_PATH 相关条目。

## [2.0.0] - 2026-12-18

### Added
- 新增内置技能 `skills/win-ops-qa/`：`SKILL.md`、`references/playbook.md`、三个模板（变更确认单 / 冒烟测试报告 / 软件台账）。
- 新增只读巡检脚本 `Inspect-WinOps.ps1`（一键生成带异常清单的 Markdown 报告）。
- 新增冒烟证据采集脚本 `Test-InstallState.ps1`（进程 / 子进程 / 版本与 SHA256 / 端口归属 / 自启项 / 卸载项）。
- Agent 提示词：任务路由表与四种执行模式、无包管理器降级路线、环境经验清单、台账落盘规范、卸载残留七项核对、C→D Junction 迁移四步。
- `plugin.json` 新增 `skills` 字段，`maxTurns` 50 → 80。

### Fixed
- 修复 Store 0 字节占位程序识别失效（`0 -ne ''` 在 PowerShell 中为 False）。
- 修复 `-File` 方式传递多值端口参数被合并为一个数的问题。

## [1.0.0] - 2026-12-17

### Added
- 初始版本：Agent 型专家（只读巡检、安装升级、冒烟测试、卸载清理与台账登记）。
