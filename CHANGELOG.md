# Changelog

All notable changes to this project are documented in this file.

## [2.5.0] - 2026-12-21

### Added
- 新增只读脚本 `skills/win-ops-qa/scripts/Test-Virtualization.ps1`：虚拟化与容器运行环境诊断——CPU 虚拟化固件 / SLAT、Windows 可选功能（WSL / VirtualMachinePlatform / Hyper-V / HypervisorPlatform / Containers，DISM 返回空或失败时回退 CIM 并标注精简镜像）、`wsl.exe` / `docker.exe` 与相关服务、VirtualBox 版本与虚拟机列表/状态/内存/vCPU；结论按「WSL2 可用 / 未启用 / 不可用 → 推荐 VirtualBox + Linux VM」三态给路线建议，附内存规划与「端口转发只绑 127.0.0.1」提醒（`-VmName` 可看指定 VM 的启停命令）。
- `playbook.md` 新增第 18 节「受限网络下的大文件下载与校验」（先测速估时、分片并行 range 下载模板、分片完整性核对与续传、`-r` 与 `-C -` 互斥、SHA512 base64 对比 `latest.yml` + Authenticode、npm `--prefix` + `.cmd` 包装）、第 19 节「虚拟化与容器降级路线」（精简镜像判定、VirtualBox 默认 C 盘与 1603/`VERR_INVALID_NAME` 坑、`VBoxManage` 建 VM、Ubuntu cloud image、cloud-init `seed.iso`、内存规划、NAT 仅 127.0.0.1、VM 内 Docker DNS / 镜像源 / containerd blob 预置、启停脚本、冒烟与回滚）、第 20 节「安装器行为预判与安装后判定」（MSI/NSIS/electron-builder 参数与 `/D` 规则、`/D` 被忽略的 Junction 预案、Electron 后台驻留判定、日志与依赖缺口 ⚠️ 部分通过、外部 CLI/Agent 接入验证）。
- Agent 提示词：任务路由新增 **F 虚拟化降级部署**；核心能力新增第 10 项（受限网络下载与大文件校验）与第 11 项（虚拟化/容器降级部署与 VM 运维）；新增「模式 F」工作流；模式 B 补充下载前测速与安装器类型预判；模式 D 补充 Electron 驻留判定、日志位置与依赖缺口判定；环境经验新增精简镜像、VirtualBox 安装路径坑、VM 内存规划、VM 内 Docker 三坑、大文件分片下载、NSIS/electron-builder、Electron 后台驻留、依赖缺口、npm 单程序 CLI、Orca 接入已装 Agent 等条目；常用命令速查补充测速/分片/校验与 VBoxManage 命令；输出规范补充「⚠️ 部分通过」。

## [2.4.0] - 2026-12-18

### Added
- 新增只读脚本 `skills/win-ops-qa/scripts/Test-InstallPrereq.ps1`：安装前环境前置检查——系统版本/架构、.NET Framework 与 5+ 运行时、VC++ Redistributable、Python（识别 Store 占位）/Node/Java/WebView2、待重启项、Windows Installer 服务、磁盘剩余、TEMP 可写性（`-TestWritable`）、长路径；`-Requires "dotnet:>=6.0,vcpp:>=2015"` 做版本需求核对（满足 / 版本不符 / 缺失）并给出对应安装建议。
- 新增模板 `skills/win-ops-qa/templates/install-failure-report.md`：安装失败诊断报告（基本信息+退出码/错误码 → 原始报错 → 环境前置检查 → 原因判定表 → 修复方案 → 复测结果）。
- `playbook.md` 新增第 15 节「安装前环境前置检查」、第 16 节「安装失败错误码与症状对照（MSI 错误码 / 退出码 / 缺失 DLL → 运行时 / 版本架构不符 / 判定原则）」、第 17 节「安装日志与证据位置」。
- Agent 提示词：核心能力新增第 9 项（安装前环境前置检查与安装失败定位）；模式 B 基线探测强制跑 `Test-InstallPrereq.ps1` 并把依赖结果写进确认单；模式 D 新增第 0 步环境证据采集与错误码定位顺序；环境经验新增错误码对照、缺失 DLL 对应表、版本不符形态、Installer 服务与待重启、日志位置、不降低安全性等条目；常用命令速查补充安装失败定位命令。
- 变更确认单模板新增「前置依赖」行。

## [2.3.0] - 2026-12-18

### Added
- 新增只读脚本 `skills/win-ops-qa/scripts/Test-NetDiag.ps1`：对比系统解析与 DoH 解析、核对 hosts 配置、探测 TCP 443 与 HTTPS；识别 `0.0.0.0 / 0.0.0.1 / 127.0.0.1` 类 DNS 污染并给出 hosts 修复命令（含模拟污染分支实测）。
- Agent 提示词新增**模式 E：网络诊断与 GitHub 发布**（E1 打不开/连不上、E2 发布到 GitHub），任务路由表与核心能力同步新增两项。
- `playbook.md` 新增第 12 节「域名解析异常（0.0.0.0 / 0.0.0.1）诊断与 hosts 修复」、第 13 节「GitHub 发布与凭据选择（连接器 / gh 设备码 / PAT 边界与常见报错对照）」、第 14 节「便携 CLI 工具安装与 PATH」。
- 环境经验新增：DNS 污染判定与 hosts 修复注意点（`nslookup` 不读 hosts、浏览器 DoH 绕过 hosts、边缘 IP 会变）、GitHub 凭据边界（连接器 403、gh 缺 `read:org`、`%APPDATA%\GitHub CLI\hosts.yml` 位置与 YAML 写法）、`.gitattributes` 用 `*.ps1 -text` 保护 BOM+CRLF、大文件下载续传、命令行写文件避免 `\n` 转义。
- 变更确认单模板新增「网络 / hosts / DNS」影响范围行；常用命令速查新增 DNS/DoH/hosts 与 gh 发布命令。

### Changed
- 模式 D 失败定位顺序在「网络/镜像源」前加入 DNS 检查（`Test-NetDiag.ps1`）；硬性规则「先确认后动手」明确包含改 hosts/DNS。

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
