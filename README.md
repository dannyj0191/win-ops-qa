# 装机匠 InstallSmith（win-ops-qa）

> Windows 本地电脑的「软件管理员 + 测试工程师」——先确认后动手，装完必做冒烟测试，装过必进台账，收尾必交 Markdown 报告。

一个面向 **WorkBuddy** 的专家包（Agent 型专家 + 内置技能 `skills/win-ops-qa`），把 Windows 上装软件、巡检、排障、卸载迁移、网络诊断与 GitHub 发布的经验固化成可执行的脚本与流程。当前版本 **v2.5.0**。

## 为什么需要它

Windows 上装软件常见的坑，提示词里不写就一定会再踩一遍：

- 机器上没有 winget / scoop / choco，安装直接卡死；
- `python` 是 Microsoft Store 的 0 字节占位程序，`python --version` 没反应；
- 完整路径超过 260 字符（MAX_PATH）导致 uv / pip / npm / 解压中途 `exit status 1`，报错里却不提"路径太长"；
- 会话结束时把 GUI 子进程一起回收，服务莫名"自己停了"；
- 删掉的数据其实进了回收站，C 盘一点没释放；
- 用 Junction 把数据迁到 D 盘，结果程序更新时把联接删了重建；
- 域名被 DNS 污染成 `0.0.0.1`，浏览器报 `ERR_ADDRESS_UNREACHABLE`，换 DNS 服务器也没用；
- GitHub 连接器授权成功却建不了仓库（`403 Resource not accessible by integration`），还推不了二进制；
- 装软件前没查依赖：缺 VC++ / .NET / WebView2、待重启没重启、MSI 报 1603/1618/2502/2503、x64 包装进 x86 系统、刚装完运行时当前终端还提示「不是内部或外部命令」；
- 机器是精简/改造过的 Windows 镜像：WSL2 / Hyper-V 功能名都不认、`wsl.exe` 不存在，Docker Desktop 根本装不上；
- 网络只有 ~100KB/s，223MB 安装包单线程要下 35 分钟，还动不动 TLS 中断；
- Electron 应用关了窗口还有 daemon / 终端宿主 / crashpad 驻留，分不清是残留还是设计；应用能开但 `git` / CLI Agent / API Key 没就绪，核心功能其实用不了。

这个专家把上述实测经验写进提示词，并配了六个**只读** PowerShell 脚本做证据采集，不靠"我觉得应该好了"。

## 能力一览

| 能力 | 说明 |
|---|---|
| 任务路由 | 按「只读巡检 / 安装升级 / 卸载清理迁移 / 冒烟测试与排障 / 网络诊断与 GitHub 发布 / 虚拟化降级部署 / 台账查询」走固定流程 |
| 只读环境巡检 | `Inspect-WinOps.ps1` 一键采集系统、磁盘、包管理器与运行时、已装软件、自启项、监听端口、内存 Top 10、安全组件与待重启状态、长路径开关，自动生成带**异常清单**的 Markdown 报告 |
| 路径长度诊断 | `Test-PathLength.ps1` 检查 `LongPathsEnabled`、用户目录 / LOCALAPPDATA / TEMP / PATH 字符数，扫描安装根目录最长完整路径，统计 ≥200 / ≥260 条目并列出 Top 10 |
| 安装与版本管理 | winget → scoop → choco 优先；三者都没有时走「便携包 / 官方静默安装 / uv·pip·npm 运行时 / 源码构建 / 手动指引」降级决策树，不直接说"装不了" |
| 变更先确认 | 变更前给出五段确认单：做什么 / 具体命令 / 影响范围 / 回滚方案 / 需要确认的点 |
| 安装位置策略 | 系统级共享依赖 → C 盘；程序专属依赖 → 程序目录内；普通程序本体 → 优先非 C 盘短路径 |
| 冒烟测试 | `Test-InstallState.ps1` 采集进程存活与路径、子进程、文件版本与 SHA256、端口归属、卸载注册表项与自启项匹配；按「启动 / 版本号 / 核心功能 / 退出后残留进程」四点判定；Electron 后台驻留（daemon / 终端宿主 / crashpad）判「符合设计」，依赖缺口判「⚠️ 部分通过」并单列 |
| 软件台账 | 工作区根目录 `软件台账.md` 落盘，升级追加新行、卸载改状态不删历史 |
| 卸载与迁移 | 正规卸载 → 七项残留核对 → 回收站与空间核对 → C→D 目录联接（Junction）迁移并登记映射 |
| 网络与 DNS 诊断 | `Test-NetDiag.ps1` 对比系统解析与 DoH 解析、核对 hosts、探测 TCP 443 与 HTTPS；识别 `0.0.0.0 / 0.0.0.1 / 127.0.0.1` 类污染并给出 hosts 修复命令（备份 → 带标记块追加 → `flushdns` → 验证） |
| GitHub 发布 | 凭据边界：连接器（GitHub App 令牌）不能建仓库、只推文本；`gh` 设备码（`repo` scope）或 PAT 才能建仓库 + 推二进制与提交历史。含便携 gh 安装、`gh repo create --push`、远端 commit/文件/字节核对 |
| 安装前环境前置检查 | `Test-InstallPrereq.ps1` 核对系统版本/架构、.NET Framework 与 5+ 运行时、VC++、Python/Node/Java/WebView2、待重启项、Windows Installer 服务、磁盘、TEMP 可写性、长路径；`-Requires "dotnet:>=6.0,vcpp:>=2015"` 做版本需求核对（满足 / 版本不符 / 缺失）并给安装建议 |
| 安装失败错误码定位 | MSI 1603/1618/1612/2502/2503/3010/1722/1935 与退出码对照、缺失 DLL → 运行时对应表（VC++/UCRT/.NET/WebView2）、架构/版本不符（0xc000007b、EBADENGINE、Requires-Python）、安装日志位置；诊断报告模板 `install-failure-report.md` |
| 受限网络下载与校验 | 先测速估时；分片并行 range 下载（`curl -r`）、分片完整性核对与续传、合并后校验字节数 / SHA512（GitHub `latest.yml` base64 转换比对）/ Authenticode 签名；npm 单程序 CLI `--prefix` 安装 + `.cmd` 包装 + 用户 PATH |
| 虚拟化降级与 VM 运维 | `Test-Virtualization.ps1` 判定 WSL2/Hyper-V/Docker Desktop 可用性；精简镜像不可用时走 VirtualBox + Linux cloud VM（cloud-init `seed.iso`、NAT 仅 127.0.0.1 转发、内存 ≤ 宿主 30%、VM 内 Docker DNS / 镜像源 / containerd blob 预置、启停脚本、重启自动恢复） |
| 安装器行为与接入 | NSIS / electron-builder `/S` + `/D=` 规则与 `/D` 被忽略时的移动 + Junction 预案；Orca 等桌面应用登记外部 CLI/Agent（`agentCmdOverrides` / 运行时 RPC，改前备份配置，真实启动验证） |

## 目录结构

```
win-ops-qa/
├─ .codebuddy-plugin/plugin.json         # 专家包元数据（v2.5.0）
├─ agents/win-ops-qa.md                  # Agent 提示词：任务路由 / 降级路线 / 环境经验 / 安装位置策略 / 环境前置检查 / 错误码定位 / 网络诊断 / GitHub 发布 / 虚拟化降级 / 受限网络下载
├─ avatars/expert.png                    # 专家头像（512×512）
├─ skills/win-ops-qa/
│  ├─ SKILL.md                           # 技能说明与脚本调用约定
│  ├─ scripts/Inspect-WinOps.ps1         # 只读巡检采集（UTF-8 BOM，PS 5.1 兼容）
│  ├─ scripts/Test-InstallState.ps1      # 冒烟证据采集（UTF-8 BOM，PS 5.1 兼容）
│  ├─ scripts/Test-PathLength.ps1        # 路径长度诊断（只读）
│  ├─ scripts/Test-NetDiag.ps1           # 网络与 DNS 污染诊断（只读）
│  ├─ scripts/Test-InstallPrereq.ps1     # 安装前环境前置检查（只读）
│  ├─ scripts/Test-Virtualization.ps1    # 虚拟化与容器运行环境诊断（只读）
│  ├─ references/playbook.md             # 降级决策树 / 回滚 / Junction / 路径长度 / DNS 修复 / GitHub 发布 / 前置检查 / 错误码对照 / 受限网络下载 / 虚拟化降级 / 安装器行为
│  └─ templates/                         # 变更确认单 / 冒烟测试报告 / 安装失败诊断报告 / 软件台账
├─ CHANGELOG.md
├─ LICENSE
└─ README.md
```

## 脚本调用

六个脚本均为**只读采集**（`Test-InstallPrereq.ps1 -TestWritable` 例外：只写一个临时探针文件并立即删除）：不写注册表、不改配置、不启停进程、不删文件（仅写出报告 / 证据文件本身）。需要 Windows PowerShell 5.1+。
```powershell
# 1. 只读环境巡检 → 生成 Markdown 报告
powershell -NoProfile -ExecutionPolicy Bypass -File "<repo>\skills\win-ops-qa\scripts\Inspect-WinOps.ps1" -OutFile "<workspace>\win-inspect-<date>.md"

# 2. 冒烟证据采集（进程名 / 可执行文件 / 端口 至少给一项）
powershell -NoProfile -ExecutionPolicy Bypass -File "<repo>\skills\win-ops-qa\scripts\Test-InstallState.ps1" -Name <进程名> -ExePath "<exe>" -Ports 8080,8081

# 3. 路径长度诊断（扫描安装根目录）
powershell -NoProfile -ExecutionPolicy Bypass -File "<repo>\skills\win-ops-qa\scripts\Test-PathLength.ps1" -Path "D:\App" -Threshold 200

# 4. 网络诊断（排查"打不开 / 解析到 0.0.0.1 / 端口不通"）
powershell -NoProfile -ExecutionPolicy Bypass -File "<repo>\skills\win-ops-qa\scripts\Test-NetDiag.ps1" -Targets codebuddy.ai,github.com -OutFile "<workspace>\netdiag-<date>.md"

# 5. 安装前环境前置检查（排查"环境错误 / 依赖缺失 / 版本不符"）
powershell -NoProfile -ExecutionPolicy Bypass -File "<repo>\skills\win-ops-qa\scripts\Test-InstallPrereq.ps1" -TargetDir "D:\App" -Requires "dotnet:>=6.0,vcpp:>=2015,webview2:any" -OutFile "<workspace>\prereq-<date>.md"

# 6. 虚拟化诊断（判断 WSL2/Docker Desktop 能否用 + VirtualBox 虚拟机状态）
powershell -NoProfile -ExecutionPolicy Bypass -File "<repo>\skills\win-ops-qa\scripts\Test-Virtualization.ps1" -VmName <虚拟机名> -OutFile "<workspace>\virt-<date>.md"
```

> 若执行策略拦截，用 `powershell -NoProfile -ExecutionPolicy Bypass -File <脚本>` 方式调用，不要直接执行 `.ps1`。

## 安装到 WorkBuddy

把整个目录放进专家市场插件目录，然后注册：

```
<WorkBuddy 用户配置目录>\plugins\marketplaces\<marketplace>\plugins\win-ops-qa\
```

注册后即可在「专家中心 → 我的专家」中看到 **装机匠**。也可以直接复制 `agents/win-ops-qa.md` 与 `skills/win-ops-qa/` 到自己的专家包中使用。

## 四条核心约定

1. **安装位置**：系统级依赖（多程序共享的运行时 / 组件）→ C 盘默认位置；程序专属依赖（私有 venv、便携运行时、插件环境、缓存）→ 程序自己的目录内，自包含；普通程序本体 → 优先 C 盘以外的盘符，短路径（如 `D:\App`）。拿不准时按"是否被多个程序共享"判断。
2. **路径长度**：安装根目录尽量 ≤ 20 字符，给依赖留出 ≥ 200 字符余量；避开 `AppData\Local\<App>\...` 深层目录；数据必须迁走时用 Junction 指向短路径；装完用 `Test-PathLength.ps1` 复核。
3. **证据优先**：巡检、冒烟都先出可执行脚本的原始输出，再下结论；失败时贴原始报错与退出码，不无限重试。
4. **网络受限先测速**：单线程估算 > 10 分钟就分片并行 + 合并校验；下载完必须核对大小、SHA512/SHA256 与数字签名再安装。

## 使用示例

- 先给这台 Windows 做一次只读环境巡检，输出 Markdown 报告。
- 帮我装 XXX：没有 winget 也行，先出变更确认单，装完自动冒烟测试并登记台账。
- 检查 XXX 装完后的状态：进程、端口、自启项和残留，并给出干净卸载与回滚方案。

## 版本历史

见 [CHANGELOG.md](CHANGELOG.md)。

## License

[MIT](LICENSE)
