---
name: win-ops-qa
description: "装机匠配套工具箱（Windows 桌面运维与软件测试）：只读环境巡检采集脚本 Inspect-WinOps.ps1、安装后冒烟证据采集脚本 Test-InstallState.ps1、安装前环境前置检查 Test-InstallPrereq.ps1（系统/运行时/VC++/WebView2/待重启/Installer 服务/磁盘/TEMP/长路径 + 版本需求核对）、虚拟化与容器运行环境诊断 Test-Virtualization.ps1（WSL2/Hyper-V 功能可用性 + VirtualBox/虚拟机状态）、路径长度诊断 Test-PathLength.ps1、网络连通性与 DNS 污染诊断 Test-NetDiag.ps1、变更确认单/冒烟测试报告/安装失败诊断报告/软件台账模板，以及无包管理器降级、受限网络分片下载与校验、虚拟化降级路线（VirtualBox + Linux VM / cloud-init / VM 内 Docker）、安装器行为预判与退出驻留判定、排障、错误码对照、hosts 修复与 GitHub 发布 playbook。当需要给这台 Windows 做只读巡检、装软件前查依赖环境、装完做冒烟测试、排查装不上/报错/缺 DLL/版本不符、判断能不能跑 WSL2/Docker/虚拟机、出变更确认单、登记软件台账、排查网页打不开（DNS 解析到 0.0.0.0/0.0.0.1）或把项目发布到 GitHub 时使用。"
---

# win-ops-qa 工具箱

装机匠专家自带的可执行工具集：**采集类脚本全部只读**，模板可直接复制填充。

## 脚本

| 脚本 | 用途 | 是否只读 |
|---|---|---|
| `scripts/Inspect-WinOps.ps1` | 一键采集环境巡检数据并生成 Markdown 报告（系统、磁盘、运行时与包管理器、已装软件、自启项、监听端口、进程内存 Top、安全组件与长路径开关、异常清单） | ✅ 只读 |
| `scripts/Test-InstallState.ps1` | 冒烟测试证据采集（进程存活与路径、子进程、文件版本与 SHA256、端口监听归属、自启项匹配、卸载注册表项匹配） | ✅ 只读 |
| `scripts/Test-PathLength.ps1` | 路径长度诊断：长路径开关 LongPathsEnabled、关键环境路径长度、扫描目录最长完整路径与 ≥200/≥260 条目数、Top 10 最长路径（诊断"路径超 260 导致装不上"） | ✅ 只读 |
| `scripts/Test-NetDiag.ps1` | 网络连通性诊断：对比系统解析与 DoH 解析、核对 hosts 配置、探测 TCP 443 与 HTTPS 响应；识别 `0.0.0.0 / 0.0.0.1 / 127.0.0.1` 类 DNS 污染并给出 hosts 修复建议（诊断"网页/接口打不开、ERR_ADDRESS_UNREACHABLE"） | ✅ 只读 |
| `scripts/Test-InstallPrereq.ps1` | 安装前环境前置检查：系统版本/架构、.NET Framework 与 5+ 运行时、VC++ Redistributable、Python/Node/Java/WebView2、待重启项、Windows Installer 服务、磁盘剩余、TEMP 可写性（`-TestWritable`）、长路径；`-Requires "dotnet:>=6.0,vcpp:>=2015"` 做版本需求核对（满足 / 版本不符 / 缺失）并给安装建议 | ✅ 只读（`-TestWritable` 会写一个临时文件并立即删除） |
| `scripts/Test-Virtualization.ps1` | 虚拟化与容器运行环境诊断：CPU 虚拟化固件/SLAT、Windows 可选功能（WSL / VirtualMachinePlatform / Hyper-V / HypervisorPlatform / Containers；DISM 查询失败回退 CIM 并标注精简镜像）、`wsl.exe`/`docker.exe` 与相关服务、VirtualBox 版本与虚拟机列表/状态/内存/vCPU；结论给「WSL2 路线可用 / 未启用 / 不可用 → 推荐 VirtualBox + Linux VM」与内存规划（`-VmName` 可看指定 VM 的启停命令） | ✅ 只读 |

### 调用方式（Windows PowerShell 5.1 兼容）

脚本含中文，需以 UTF-8 BOM 保存；执行策略可能拦截直接运行 `.ps1`，统一用下面的方式：

```powershell
# 只读巡检：报告写到工作区根目录，文件名带日期
powershell -NoProfile -ExecutionPolicy Bypass -File "<expert-dir>\skills\win-ops-qa\scripts\Inspect-WinOps.ps1" -OutFile "<workspace>\win-inspect-20260101-0930.md"

# 冒烟证据采集：进程名 / 可执行文件 / 端口 至少给一项
powershell -NoProfile -ExecutionPolicy Bypass -File "<expert-dir>\skills\win-ops-qa\scripts\Test-InstallState.ps1" -Name langbot -ExePath "D:\LangBot\langbot-desktop.exe" -Ports 5301

# 路径长度诊断：扫描安装根目录下的最长路径（排查"路径超 260 装不上"）
powershell -NoProfile -ExecutionPolicy Bypass -File "<expert-dir>\skills\win-ops-qa\scripts\Test-PathLength.ps1" -Path "D:\LangBot" -Threshold 200

# 网络诊断：域名列表用逗号分隔（排查"打不开 / 解析到 0.0.1 / 端口不通"）
powershell -NoProfile -ExecutionPolicy Bypass -File "<expert-dir>\skills\win-ops-qa\scripts\Test-NetDiag.ps1" -Targets codebuddy.ai,www.codebuddy.ai,github.com -OutFile "<workspace>\netdiag-20260101-0930.md"

# 安装前环境前置检查：目标目录 + 需求版本（排查"环境错误 / 依赖缺失 / 版本不符"）
powershell -NoProfile -ExecutionPolicy Bypass -File "<expert-dir>\skills\win-ops-qa\scripts\Test-InstallPrereq.ps1" -TargetDir "D:\App" -Requires "dotnet:>=6.0,vcpp:>=2015,python:>=3.10" -OutFile "<workspace>\prereq-20260101-0930.md"

# 虚拟化诊断：判断 WSL2 / Docker Desktop 能否用，以及 VirtualBox 虚拟机状态
powershell -NoProfile -ExecutionPolicy Bypass -File "<expert-dir>\skills\win-ops-qa\scripts\Test-Virtualization.ps1" -VmName <虚拟机名> -OutFile "<workspace>\virt-20260101-0930.md"
```

`<expert-dir>` 默认是 `%USERPROFILE%\.workbuddy-ai\plugins\marketplaces\my-experts\plugins\win-ops-qa`（或 `WORKBUDDY_CONFIG_DIR` 对应的 my-experts 目录）。

### 输出约定

- `Inspect-WinOps.ps1`：生成 Markdown 报告文件，并在 stdout 打印报告路径、关键计数与异常条数；某项采集失败会在报告里标「不可用/失败」并计入异常清单，不中断整体。
- `Test-InstallState.ps1`：把 Markdown 片段打印到 stdout；加 `-OutFile <path>` 可同时落盘。脚本只给证据，**通过/失败判定由你根据「预期」完成**。
- `Test-PathLength.ps1`：把 Markdown 报告打印到 stdout（`-OutFile` 可落盘）；判定「正常 / 偏长（≥200）/ 超限（≥260）」，超限或偏长会计入「结论与建议」。
- `Test-NetDiag.ps1`：把 Markdown 表格打印到 stdout（`-OutFile` 可落盘）；每行给出 系统解析 / DoH 解析 / hosts 配置 / TCP 443 / HTTPS / 判定，污染项在「结论与建议」里附 hosts 修复命令。**hosts 修复本身不在脚本里做**，需按确认单执行。
- `Test-InstallPrereq.ps1`：把 Markdown 报告打印到 stdout（`-OutFile` 可落盘）；四节——系统与环境 / 运行时与依赖 / 需求核对 / 结论与建议。`-Requires` 支持组件 `dotnet,dotnetfx,vcpp,python,node,java,webview2,powershell,git,uv`，约束 `any` 或 `>=6.0` 等；不提供 `-Requires` 时只做环境体检。**脚本只给证据与建议，装依赖本身仍需确认单。**
- `Test-Virtualization.ps1`：把 Markdown 报告打印到 stdout（`-OutFile` 可落盘）；五节——系统与硬件 / Windows 虚拟化功能 / 组件与服务 / VirtualBox 与虚拟机 / 结论与建议。结论按「WSL2 可用 / 未启用 / 不可用」三态给路线建议，附内存规划与「端口转发只绑 127.0.0.1」提醒。

## 模板（`templates/`）

| 模板 | 用途 |
|---|---|
| `change-confirmation.md` | 变更确认单（做什么 / 具体命令 / 影响范围 / 回滚方案 / 需要你确认的点） |
| `smoke-test-report.md` | 冒烟测试表格 + 收尾报告四段（做了什么 / 测试结果 / 遗留问题 / 下一步建议） |
| `software-ledger.md` | 工作区根目录 `软件台账.md` 的表头与填写规则 |
| `install-failure-report.md` | 安装失败诊断报告（基本信息+退出码/错误码 → 原始报错 → 环境前置检查 → 原因判定表 → 修复方案 → 复测结果） |

## 参考（`references/`）

- `references/playbook.md`：无包管理器降级决策树、镜像源与超时、常见静默安装参数、回滚手段、Junction 迁移、回收站核对、排障顺序、本机实测坑位、路径长度（MAX_PATH 260）、安装位置策略、**DNS 污染（0.0.0.0/0.0.0.1）诊断与 hosts 修复**、**GitHub 发布与凭据选择（gh 设备码 / PAT / 连接器边界）**、便携 CLI 工具安装与 PATH、**安装前环境前置检查**、**安装失败错误码与症状对照**、**安装日志与证据位置**、**受限网络分片下载与校验**、**虚拟化与容器降级路线（VirtualBox + Linux VM / cloud-init / VM 内 Docker）**、**安装器行为预判与安装后判定（NSIS/Electron / 常驻进程 / 依赖缺口 / 接入类变更）**。

## 使用纪律

1. 巡检脚本只读，不要为了"顺手修一下"在脚本里加写操作；发现异常只写进报告并给选项。
2. 任何写操作（安装、卸载、改注册表/环境变量/自启、删残留、清空回收站）都必须先出变更确认单并得到用户明确确认。
3. 脚本失败或某项不可用 → 如实记录，再用 Agent 提示词里的「常用命令速查」手工补采，不编造数据。
4. 台账与报告落在当前工作区根目录，文件名带日期。
