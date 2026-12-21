# win-ops-qa Playbook（桌面运维与测试实操手册）

本手册是装机匠的参考底稿：Agent 提示词里只放高频结论，细节命令与决策树放这里。

---

## 1. 无包管理器降级决策树

探测（只读）：

```powershell
foreach ($c in 'winget','scoop','choco','docker','git','uv','node','npm','python','py','dotnet','java','curl','tar') {
  $cmd = Get-Command $c -ErrorAction SilentlyContinue
  if ($cmd) { "{0} -> {1}" -f $c, $cmd.Source } else { "{0} -> 缺失" -f $c }
}
```

判定：
- 至少一个包管理器可用 → 走包管理器（winget → scoop → choco）。
- 全部缺失 → 按下面顺序给用户 2~3 个选项，标注推荐项：

| 顺序 | 路线 | 适用 | 要点 |
|---|---|---|---|
| 1 | 便携版 / 官方压缩包 | 绿色软件、CLI 工具、部分桌面应用 | 下载 → SHA256 校验 → 解压到独立目录（大软件放 D 盘）→ 用户级 PATH 或快捷方式 |
| 2 | 官方安装包静默安装 | 只提供 exe/msi 的桌面软件 | `/S` `/silent` `/VERYSILENT` `/quiet` `/qn` 等**以官方文档为准**；先记录默认安装路径与相关注册表 |
| 3 | 运行时包管理器 | Python/Node/Go 生态工具 | `uv tool install` / `pip install --user` / `npm i -g` / `go install`；先探测运行时是否存在 |
| 4 | 源码构建 | 仅前三种不可行且用户同意 | 需要编译器/构建工具，提前说明耗时与依赖 |
| 5 | 手动安装指引 | 都不行 | 如实说明原因，给出可照做的分步指引 |

### 下载与校验

```powershell
Invoke-WebRequest -Uri "<url>" -OutFile "<file>" -UseBasicParsing
Get-FileHash "<file>" -Algorithm SHA256
Get-AuthenticodeSignature "<file>" | Select-Object Status, SignerCertificate
```

- 优先官方下载地址与官方校验值；来源不明 → 停下来问用户。
- 大文件下载失败先看已下载大小/临时文件，再决定续传或重下。

### 镜像源与超时（仅示例，以工具文档为准）

- PyPI：`--index-url https://mirrors.aliyun.com/pypi/simple` 或清华源；uv 可设环境变量 `UV_HTTP_TIMEOUT`、`UV_DEFAULT_INDEX`。
- npm：`--registry https://registry.npmmirror.com`。
- 长任务：先给足超时（如 30~40 分钟），记录耗时；超时后先判断卡在网络（下载/解析）还是编译，再换源 / 放大超时 / 分段执行，**不要无限重试**。

---

## 2. 变更确认单要素

固定五段：做什么 / 具体命令 / 影响范围 / 回滚方案 / 需要你确认的点。影响范围至少覆盖：

- 安装路径与占用空间（目标盘剩余 ≥ 安装体积 × 3）
- 是否写入注册表 / 服务 / 计划任务 / 开机自启
- 是否修改环境变量 PATH
- 是否占用端口（装前 `Get-NetTCPConnection -LocalPort <port> -State Listen` 检查）
- 是否需要管理员权限、是否需要重启
- 是否会产生常驻进程

---

## 3. 回滚手段

| 变更类型 | 回滚方式 |
|---|---|
| winget 安装 | `winget uninstall --id <ID> -e` |
| 官方安装包 | 控制面板/设置卸载，或安装目录下 `uninstall.exe`；静默卸载参数以官方文档为准 |
| 便携包 | 删除解压目录 + 移除 PATH/快捷方式（删前确认目录就是解压目录） |
| 环境变量 | 改前备份原值（`[Environment]::GetEnvironmentVariable(name,'User')`），回滚写回原值 |
| 注册表 | 改前 `reg export` 或 `Export-Clixml` 备份对应键；回滚导入 |
| 自启项 | 改前记录原值（`Get-ItemProperty`），回滚写回或删除新建值 |
| 目录迁移（Junction） | 删联接 → 把数据复制回原路径 → 核对后删除新位置副本（**不要直接删联接**） |

回滚执行后必须在收尾报告里记录：执行了哪些步骤、结果如何、是否有残留。

---

## 4. C→D 迁移与目录联接（Junction）

适用：应用把数据/缓存/虚拟环境写在 C 盘用户目录，C 盘紧张。

步骤：
1. 退出应用并确认进程全部退出（含子进程）。
2. 复制原目录到目标位置：`robocopy "<src>" "<dst>" /E /COPYALL /R:1 /W:1`（robocopy 退出码 0~7 都算成功）。
3. 校验文件数与总大小一致。
4. 删除原目录（进回收站，必要时之后清空回收站）。
5. 建联接：`New-Item -ItemType Junction -Path "<原路径>" -Target "<新路径>"`。
6. 验证：`Get-Item "<原路径>" | Select-Object FullName, LinkType, Target`；启动应用确认正常。
7. 在台账/报告登记映射关系。

注意：
- 大量 .exe/脚本可能硬编码原路径（虚拟环境里的入口脚本尤甚），所以**联接必须保留**，不能用"改配置指向新目录"替代联接，除非应用明确支持。
- 应用自带"更改数据目录/存储位置"设置时，优先用应用自带设置。

---

## 5. 回收站与空间核对

```powershell
# 只读：查看回收站条目数与体积
$rb = (New-Object -ComObject Shell.Application).NameSpace(10)
$items = $rb.Items()
"回收站条目数: {0}" -f $items.Count
"回收站体积(MB): {0:N1}" -f (($items | Measure-Object -Property Size -Sum).Sum / 1MB)

# 只读：核对磁盘剩余
Get-CimInstance Win32_LogicalDisk -Filter "DriveType=3" | Select-Object DeviceID, @{n='TotalGB';e={[math]::Round($_.Size/1GB,1)}}, @{n='FreeGB';e={[math]::Round($_.FreeSpace/1GB,1)}}
```

- "删了但空间没变" → 大概率在回收站。
- **清空回收站是破坏性操作**：必须单独确认；不要用会误删其他文件的方式，只清理与本次任务相关的条目或经用户明确同意后再整体清空。

---

## 6. 进程、端口与自启核对

```powershell
# 进程与路径
Get-Process -Name <name> -ErrorAction SilentlyContinue | Select-Object Name, Id, Path, StartTime
# 子进程 / 孤儿进程
Get-CimInstance Win32_Process | Where-Object { $_.ParentProcessId -eq <pid> } | Select-Object Name, ProcessId, CommandLine
# 端口归属
Get-NetTCPConnection -LocalPort <port> -State Listen | Select-Object LocalAddress, LocalPort, OwningProcess
# 自启（HKCU/HKLM Run + 启动文件夹）
Get-ItemProperty "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run" -ErrorAction SilentlyContinue
Get-ItemProperty "HKLM:\Software\Microsoft\Windows\CurrentVersion\Run" -ErrorAction SilentlyContinue
Get-ChildItem ([Environment]::GetFolderPath('Startup')) -ErrorAction SilentlyContinue
```

- 用 `Start-Process` 在工具会话里启动的 GUI 可能随会话结束被回收：验证"用户双击能否存活"用 `explorer.exe "<exe>"` 启动，再另起命令查进程。
- 卸载/停服务后必须按进程树检查残留，孤儿进程常见于主进程退出但工作进程未退。

---

## 7. 冒烟测试判定基线

| 测试项 | 通过标准 |
|---|---|
| 启动 | 进程存活 ≥ 10 秒且路径正确（GUI 需出现主窗口） |
| 版本号 | `VersionInfo` 或 `--version` 输出与目标版本一致 |
| 核心功能 | 按类型选最小真实操作：CLI 跑一条真实命令；GUI 打开主界面；服务/Web 端口监听且健康接口 200；插件/机器人日志出现连接成功 |
| 退出后残留进程 | 正常退出后主进程与子进程均退出，无孤儿进程 |
| 健康检查（服务/Web 追加） | 端口监听 + HTTP 200 + 日志首屏无 ERROR/Exception |

失败时定位顺序：进程是否存活 → 日志最后 30 行 → 端口/权限/依赖 → 配置项 → 网络/镜像源。失败项必须附原始报错，并给 2 个备选方案。

---

## 8. 本机实测坑位速记

- 本机（Windows 10 Pro 21H2 / Build 19044）实测：无 winget / scoop / choco / docker；`python` 为 WindowsApps 0 字节占位（工具链自带 Python 可用）；无 WSL/Hyper-V；Windows Update 被禁用。
- git 可用（WorkBuddy 自带 PortableGit）；gh 便携版装在 `C:\Tools\gh\bin`（已入用户 PATH）；凭据在 `%APPDATA%\GitHub CLI\hosts.yml`。
- 执行策略/安全策略可能拦截 `iex`、直接执行 `.ps1`、`reg.exe`、`cmd.exe`：先落地脚本再 `powershell -NoProfile -ExecutionPolicy Bypass -File`。
- 工具会话结束会回收其启动的 GUI 子进程；用 `explorer.exe` 启动可稳定存活。
- 系统删除文件默认进回收站，"删完 C 盘没释放"先查回收站。
- 通过 Junction 把用户目录迁到 D 盘后，联接必须保留；桌面版应用自动更新时可能重建目录/触发重装，迁移后要观察一次升级流程是否破坏联接。
- 自启项不继承当前会话临时环境变量（如遥测开关），需要写进用户环境变量或启动脚本。

---

## 9. 路径长度限制（MAX_PATH 260）与规避

**本机实测首要安装失败原因**：完整路径超过 260 字符时，未感知长路径的工具（部分旧工具链、脚本、解压器）会安装中途失败，报错常是 `exit status 1` / "找不到文件" / 无明确原因的失败，**不一定**出现"路径太长"字样。

### 检查

```powershell
# 长路径开关（只读）
(Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' -Name LongPathsEnabled).LongPathsEnabled
# 关键路径长度（只读）
$env:USERPROFILE.Length; $env:LOCALAPPDATA.Length; $env:TEMP.Length; $env:PATH.Length
# 扫描安装根目录下最长路径（只读，技能脚本）
powershell -NoProfile -ExecutionPolicy Bypass -File "<expert-dir>\skills\win-ops-qa\scripts\Test-PathLength.ps1" -Path "D:\App" -Threshold 200
```

判定参考：
- 完整路径 ≥ 200 字符：偏长，后续升级/插件/依赖嵌套可能把它推过 260；
- 完整路径 ≥ 260 字符：超限，工具不感知长路径时必坏；
- `LongPathsEnabled=0` 且 `USERPROFILE` 较长（≥ 45 字符）：风险显著升高。

### 典型深路径来源（实测）

- Python 虚拟环境：`...\instances\<实例>\venvs\<版本>\Lib\site-packages\<包>\...`
- 插件运行时环境：`...\data\plugin-runtime\environments\sha256\<64位哈希>.<8位随机>\site-packages\<包>\<资源目录>\...`
- `node_modules\<包>\node_modules\...`、Electron / 浏览器缓存、`uv` 缓存
- 实测：同一份 LangBot 数据在 `D:\LangBot` 下最长 254 字符；若放回 `C:\Users\Administrator\AppData\Local\LangBot`（+29 字符）即约 283 字符 → 超限，正是当时桌面版在 C 盘装不上的原因。

### 规避（按优先级）

1. **短安装根路径**：`D:\LangBot`、`D:\App`、`C:\Tools` 这类；整条根路径 ≤ 20 字符，给依赖留 ≥ 200 字符余量。
2. **数据目录也用短路径**：应用数据目录/缓存目录迁到 `D:\<短名>\data` 并用目录联接（Junction）挂回原路径，见第 4 节。
3. **不要装在 `C:\Users\<用户>\AppData\Local\<App>\...` 深层目录**；`USERPROFILE` 本身很长时更要注意。
4. **临时/缓存目录**：给工具设短缓存目录，如 `UV_CACHE_DIR=D:\uc`、`PIP_CACHE_DIR=D:\pc`、`npm_config_cache=D:\nc`。
5. **开启系统长路径**（`LongPathsEnabled=1`，DWORD，位于 `HKLM\SYSTEM\CurrentControlSet\Control\FileSystem`）：需管理员权限 + 重启，且只是让"感知长路径"的程序受益，旧工具仍按 260 截断；属于系统级变更，**必须出确认单并经用户确认**。
6. **`\\?\` 前缀**：脚本里访问超长路径时用 `\\?\C:\...`（只对 Win32 API 有效，路径需为绝对路径且用反斜杠）。
7. **robocopy 搬运**：robocopy 支持长路径，复制深层目录时用它而不是资源管理器。

### 变更确认单里要写清

- 安装根路径 + 字符数；预计最长子路径（用 `Test-PathLength.ps1` 的同类估算）；长路径开关现状；是否需要开启长路径（需管理员 + 重启）。

---

## 10. 回滚与收尾检查清单

- [ ] 变更前备份已就位（注册表导出 / 配置复制 / 目录复制校验）
- [ ] 回滚步骤已写入确认单且可执行
- [ ] 冒烟测试四点 + 健康检查（服务/Web）已记录，失败项附原始报错
- [ ] `软件台账.md` 已登记（升级追加新行 / 卸载改状态不删历史）
- [ ] 收尾报告已落盘（做了什么 / 测试结果 / 遗留问题 / 下一步建议），告知用户路径

---

## 11. 安装位置策略（用户约定）

| 类别 | 安装位置 | 判断标准 | 典型例子 | 反例（不要这样做） |
|---|---|---|---|---|
| 系统级依赖环境 | **C 盘**默认系统位置 | 多个程序共享、需要全局可见 | 全局 Python/Node/.NET/Java 运行时、VC++ Redistributable、全局 CLI 工具（uv/pipx/volta 全局）、系统服务组件 | 把共享运行时塞进某个程序目录导致其他程序找不到 |
| 程序专属依赖 | **该程序自己的目录内** | 只服务单一程序，应随程序整体迁移/卸载 | 私有 venv、便携运行时、插件运行时环境（如 `D:\LangBot\data\...`）、私有 `node_modules`、模型/缓存 | 散落到 `AppData\Local` 或系统目录，卸载后留一堆残留 |
| 普通程序本体 | **C 盘以外的盘符**（本机 D 盘，短路径） | 独立应用，不需要放系统盘 | `D:\App`、`D:\LangBot`、`D:\Tools\xxx` | 默认一路下一步装到 `C:\Program Files\...` 或 `AppData\Local\...` |

决策流程（安装前 30 秒）：

1. 这东西是不是被多个程序/系统共享？是 → 系统级依赖 → **C 盘**。
2. 不是共享，只是某个程序自己要用的运行环境/依赖？→ **装进该程序目录内**（自包含）。
3. 都不是，是要装的软件本体？→ **非 C 盘短路径**（`D:\<短名>`，根路径 ≤ 20 字符）。
4. 拿不准 → 看官方安装器默认行为与程序是否支持自定义目录；在确认单里说明判断依据让用户拍板。

示例命令（仅示意，参数以官方文档为准）：

```powershell
# 普通程序本体 → D 盘短路径（官方安装包）
# 以官方静默参数 + 目标目录参数为准，例如 NSIS 系 /D=D:\App
# 便携包 → 直接解压到 D:\App

# 程序专属依赖 → 程序目录内
uv venv "D:\App\venv"                    # 虚拟环境放程序目录
$env:UV_CACHE_DIR = "D:\App\cache\uv"    # 缓存也放程序目录内（同时规避 MAX_PATH）

# 系统级依赖 → C 盘默认位置
winget install --id Python.Python.3.12 -e    # 全局运行时（若 winget 可用）
# 或官方安装包默认路径安装到 C:\ 下系统位置
```

与路径长度的配合：普通程序放 D 盘短根（`D:\LangBot`）+ 专属依赖放程序目录内，天然把完整路径压在 260 字符以内；若某程序强制把依赖装到 `AppData\Local\<App>` 深层目录，用目录联接（Junction）把它指到 D 盘短路径（见第 4 节）。

变更确认单「影响范围」里必须写明：本次安装属于哪一类、为什么、目标盘符与路径、预计占用空间。

---

## 12. 域名解析异常（0.0.0.0 / 0.0.0.1）诊断与 hosts 修复

**现象**：浏览器报 `ERR_ADDRESS_UNREACHABLE` / 连接被拒 / OAuth 回调页打不开 / 接口连不上，但网络本身是通的（其它网站正常）。

**原因**：域名被本地网络或上游 DNS 污染，解析成 `0.0.0.0`、`0.0.0.1`、`127.0.0.1` 这类不可达地址；普通 UDP 53 查询换 223.5.5.5 / 8.8.8.8 也照样返回假地址，而 DoH（加密 DNS）能拿到真实边缘 IP。

### 30 秒判定（全部只读）

```powershell
# 一键诊断（推荐）：系统解析 vs DoH 解析 vs hosts 配置 vs TCP 443 vs HTTPS
powershell -NoProfile -ExecutionPolicy Bypass -File "<expert-dir>\skills\win-ops-qa\scripts\Test-NetDiag.ps1" -Targets <域名1,域名2> -OutFile "<workspace>\netdiag-<date>.md"

# 手工对照
Resolve-DnsName <域名> -Type A | Where-Object Type -eq 'A' | Select-Object Name, IPAddress   # 读 hosts 的真实结果
nslookup <域名> 223.5.5.5                                                                   # 注意：nslookup 不读 hosts
curl.exe -sS "https://dns.alidns.com/resolve?name=<域名>&type=A"                            # DoH 真实 IP
curl.exe -sS --noproxy "*" -o NUL -w "%{http_code} %{remote_ip}`n" "https://<域名>/"          # 绕过代理直连测试
```

判定表：

| 系统解析 | DoH 解析 | 判定 | 处理 |
|---|---|---|---|
| `0.0.0.0` / `0.0.0.1` / `127.0.0.1` | 真实公网 IP | **DNS 污染/被拦截** | 走下面 hosts 修复 |
| 真实公网 IP | 任意 | 解析正常 | 测 TCP 443 / HTTPS：不通查代理、防火墙、安全软件；通则问题在应用层 |
| 解析失败 | 真实公网 IP | 本地解析失败或被 hosts 拦 | 查 DNS 服务器设置与 hosts 条目 |
| 无 A 记录 | 无 A 记录 | 域名不存在/已下线 | 核对域名拼写与产品配置 |

### 修复步骤（hosts 是系统文件，先出确认单 + 备份）

```powershell
# 1) 备份 hosts 到工作区
Copy-Item "$env:SystemRoot\System32\drivers\etc\hosts" "<workspace>\backup\hosts.before-<tag>.bak"

# 2) 追加带标记块的真实 IP（IP 取 DoH 返回的前两个；需管理员）
$hp = "$env:SystemRoot\System32\drivers\etc\hosts"
$block = "`r`n# --- fix <tag> (<date>): <域名> 被本地 DNS 指向 0.0.0.1 ---`r`n<ip1> <域名>`r`n<ip2> <域名>`r`n# --- end ---`r`n"
[IO.File]::AppendAllText($hp, $block, (New-Object System.Text.UTF8Encoding($false)))

# 3) 刷新并验证（Resolve-DnsName / curl 直连；不要用 nslookup 验收）
ipconfig /flushdns
Resolve-DnsName <域名> -Type A | Where-Object Type -eq 'A' | Select-Object Name, IPAddress
curl.exe -sS --noproxy "*" -o NUL -w "%{http_code} %{remote_ip}`n" "https://<域名>/"
```

回滚：删掉 hosts 里 `# --- fix <tag> ...` 到 `# --- end ---` 之间的行 → `ipconfig /flushdns`。

### 注意

- **`nslookup` 不读 hosts**：加了 hosts 它仍然返回 0.0.0.1，别拿它当验收依据；用 `Resolve-DnsName` 或 `curl --noproxy "*"`。
- **浏览器安全 DNS（DoH）会绕过 hosts**：Edge/Chrome 开了"使用安全 DNS"时仍可能解析失败，需要在浏览器设置里关闭，或用 `chrome://net-internals/#dns` / `edge://net-internals/#dns` 清缓存。
- **边缘 IP 会变**：hosts 是临时修复；失效时重新用 DoH 查 IP 替换（命令见上）。IPv6 污染可再查 `type=AAAA`。
- **本机实测**：`codebuddy.ai` / `www.codebuddy.ai` 被解析到 `0.0.0.1`（路由器 DNS 与直连 223.5.5.5 / 119.29.29.29 / 8.8.8.8 都是），DoH 返回 `43.168.22.113` / `43.168.20.186`；写 hosts + `flushdns` 后 OAuth 端点立即恢复 302。

---

## 13. GitHub 发布与凭据选择

### 三条路线对比（本机实测）

| 路线 | 凭证 | 能建仓库 | 能推二进制 | 能推提交历史 | 适用 |
|---|---|---|---|---|---|
| WorkBuddy GitHub 连接器 | 服务端 GitHub App 令牌 | ❌ 403 `Resource not accessible by integration` | ❌ 仅文本 | ❌ 逐文件 API | 对**已有**仓库读文件、提 PR、看 issue |
| **gh CLI + 设备码**（推荐） | gh OAuth 用户令牌（`repo` scope） | ✅ | ✅ | ✅ | 建仓库 + 完整 `git push`，不暴露 token |
| 经典 PAT（勾 `repo`） | 用户令牌 | ✅ | ✅ | ✅ | 同上；token 需在对话里粘贴，用完建议吊销 |
| fine-grained PAT | 细粒度令牌 | ✅（需 `Administration: R/W` + `Contents: R/W`，All repositories） | ✅ | ✅ | 权限最小但配置繁琐 |

**连接器边界**：连接器的 `create_repository` 返回 403 是令牌类型决定的，重新授权无效；`push_files` 只接受文本内容，PNG 等二进制无法正确上传。要"建仓库 + 完整推送"必须走本地 `gh` / `git` + 用户令牌。

### gh 便携版安装（不依赖 winget）

```powershell
# 1) 查最新版本与 Windows 包
curl.exe -sS https://api.github.com/repos/cli/cli/releases/latest   # 看 tag_name 与 gh_<ver>_windows_amd64.zip
# 2) 下载（中断用 -C - 续传；解压前校验 zip 完整）
curl.exe -sSL -o "%TEMP%\gh.zip" "https://github.com/cli/cli/releases/download/v<ver>/gh_<ver>_windows_amd64.zip"
# 3) 解压到 C:\Tools\gh（全局 CLI → C 盘；目录短，规避 MAX_PATH）
# 4) 加入用户 PATH
$p = [Environment]::GetEnvironmentVariable('Path','User')
if ($p -notlike '*C:\Tools\gh\bin*') { [Environment]::SetEnvironmentVariable('Path', ($p.TrimEnd(';') + ';C:\Tools\gh\bin'), 'User') }
```

### 设备码授权（推荐，不暴露 token）

1. 打开 `https://github.com/login/device`，输入一次性 8 位码（如 `8591-16B1`，15 分钟内有效）。
2. 授权后 `gh` 拿到 `repo` scope 令牌，写入 `%APPDATA%\GitHub CLI\hosts.yml`（Windows 下 gh 配置在 **`%APPDATA%\GitHub CLI\`**，不是 `~/.config/gh`）。
3. `gh auth setup-git` 把 `credential.https://github.com.helper` 写进全局 git 配置，之后 `git push` 免密。

**坑**：
- `gh auth login --with-token` 要求令牌同时带 `read:org`；只有 `repo` 会报 `error validating token: missing required scope 'read:org'`。解决：用 gh 自带设备码流程；或手写 `hosts.yml`（`users:` 下用 `<login>: {}`，写成 `<login>:` 会 invalid yaml），之后 `gh` 仍可用（`auth status` 会警告缺 `read:org`，不影响仓库操作）。
- 设备码流程的令牌是 `gho_` 开头；`gh auth status` 会提示 `Missing required token scopes: 'read:org'`，想消掉可 `gh auth refresh -h github.com -s read:org` 再授权一次。

### 仓库文件准备

- `.gitattributes`：`*.ps1 -text`（原样保存 UTF-8 BOM + CRLF；`working-tree-encoding=UTF-8-BOM` 在本机 git 会报 `failed to encode`）；`*.md text eol=lf`、`*.json text eol=lf`、`*.png binary`。
- `.gitignore`：排除巡检/冒烟/诊断报告与临时文件。
- `README.md`（面向访客：是什么、能力、目录结构、用法、安装）、`CHANGELOG.md`、`LICENSE`。
- 本地：`git init -b main` → `git add -A` → `git commit`；克隆到临时目录自检脚本字节（BOM / CRLF 数 / PNG 哈希）一致。

### 建仓 + 推送 + 核对

```powershell
cd <repo-dir>
gh repo create <name> --public --source=. --remote=origin --push --description "<描述>"
# 核对
git ls-remote origin                                  # HEAD 与本地 git rev-parse HEAD 一致
gh api "repos/<owner>/<repo>/git/trees/main?recursive=1" --jq '.tree[] | "\(.type) \(.size // 0)\t\(.path)"'
gh api -H "Accept: application/vnd.github.raw" "repos/<owner>/<repo>/contents/<path>?ref=main"   # 抽检字节/BOM
```

**安全收尾**：临时令牌文件（轮询脚本、token 文件）立即删除；token 不写入仓库、git 配置、报告；报告里只写仓库地址、commit SHA、文件清单。

**常见报错对照**：

| 报错 | 原因 | 处理 |
|---|---|---|
| `403 Resource not accessible by integration` | 用的是连接器/GitHub App 令牌 | 换 gh 设备码或 PAT |
| `missing required scope 'read:org'` | `gh auth login --with-token` 校验 | 用设备码流程 / 手写 hosts.yml / 补 `gh auth refresh` |
| `invalid yaml`（hosts.yml） | 换行被写成字面量或 `<login>:` 空值 | 逐行拼接写文件，`<login>: {}` |
| `failed to encode ... from UTF-8-BOM to UTF-8` | `.gitattributes` 用了 `working-tree-encoding` | 改 `*.ps1 -text` |
| `ERR_ADDRESS_UNREACHABLE`（OAuth 页） | 域名被 DNS 污染成 0.0.0.1 | 见第 12 节 |

---

## 14. 便携 CLI 工具安装与 PATH（通用）

适用：没有 winget/scoop/choco 时安装单个 CLI 工具（gh、jq、rg、uv 等）。

1. 查官方 release 的最新版本与 Windows 资产名（`api.github.com/repos/<owner>/<repo>/releases/latest`）。
2. 下载到 `%TEMP%`；超时中断先看文件大小，用 `curl -C -` 续传；解压前校验 zip 完整性/哈希。
3. 解压到短路径：全局 CLI → `C:\Tools\<tool>\bin`（按安装位置策略，系统级/全局 CLI 放 C 盘）；程序专属工具 → 程序目录内。
4. 用户级 PATH 追加（免管理员）：`[Environment]::SetEnvironmentVariable('Path', $old.TrimEnd(';') + ';C:\Tools\<tool>\bin', 'User')`；当前会话立即生效要重新读取 Machine+User 拼接。
5. 验证：`<tool> --version`；登记台账；记录回滚（删目录 + 去掉 PATH 条目）。

---

## 15. 安装前环境前置检查（依赖 / 版本 / 权限）

安装类失败里占比最高的三类：**环境错误**（权限、待重启、Installer 服务、TEMP 不可写、路径过长）、**依赖缺失**（.NET、VC++、WebView2、Java、Python/Node）、**版本不符**（系统 Build、运行时大版本、架构、pip/npm engine）。装之前用只读脚本一次性核对：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "<expert-dir>\skills\win-ops-qa\scripts\Test-InstallPrereq.ps1" -TargetDir "<安装目录>" -Requires "dotnet:>=6.0,vcpp:>=2015,webview2:any" -OutFile "<workspace>\prereq-<date>.md"
# MSI 报 1603/2503 时追加 -TestWritable 验证 TEMP 可写（写一个临时文件后立即删除）
```

### 检查清单与判定

| 类别 | 检查项 | 不满足的后果 | 处理 |
|---|---|---|---|
| 系统 | OS Build / 架构 | 低于要求直接拒绝安装；x64 包装不进 x86 系统 | 换匹配版本或换安装包 |
| 待重启 | CBS RebootPending / WindowsUpdate RebootRequired / PendingFileRenameOperations | MSI 报 1618 / 3010 / 1603 | 先重启再装 |
| 服务 | `msiserver` 被 Disabled 或缺失 | MSI 报 1601 / 1618 / 1722 | 改回手动/自动并启动 |
| 磁盘 | 目标盘剩余 < 安装体积 × 3 | 解压/复制中途失败、0x8007000e | 清理或换盘 |
| 路径 | 目标目录 ≥ 200 字符 / 长路径未开 | 依赖安装、解压时 `exit status 1` | 换短路径（`D:\App`），见第 9 节 |
| 临时目录 | TEMP 不可写 | MSI 1603 / 2502 / 2503 | 修权限或把 TEMP 指到可写短路径 |
| 运行时 | .NET Framework / .NET 5+ / VC++ / WebView2 / Java / Python / Node | 缺 DLL、启动闪退、安装器先决条件失败 | 装对应运行时（共享 → C 盘），见下表 |
| 版本 | 运行时大版本、Python/Node 版本、架构 | "需要 .NET 8.0"、"EBADENGINE"、"Requires-Python" | 升级/切换版本；确认命中哪个 exe |
| 权限 | 是否需管理员；UAC 被关时提权提示可能不出现 | 0x80070005、2502/2503 | 以管理员运行安装程序 |

### 依赖 → 安装动作对照

| 缺失提示 / 场景 | 需要安装 | 备注 |
|---|---|---|
| `MSVCP140.dll` / `VCRUNTIME140.dll` / `VCRUNTIME140_1.dll` | VC++ 2015-2022 Redistributable | x64 程序装 x64，x86 程序装 x86；不确定两个都装 |
| `msvcr120.dll` / `ucrtbase.dll` | VC++ 2013 及更早 / UCRT | 老软件常见 |
| `api-ms-win-crt-*.dll` | UCRT（Win10 自带） | 缺失多见于精简系统 |
| "To run this application, you must install .NET" | .NET 运行时（Desktop Runtime / ASP.NET Core Runtime） | 按提示的大版本（6.0 / 8.0）装，架构一致 |
| 空白窗口 / `WebView2Loader.dll` 缺失 | WebView2 Runtime（Evergreen） | Electron / 现代桌面应用 |
| "This app can't run on your PC" / `0xc000007b` | 无（架构不匹配） | 换 x64/x86/arm64 对应安装包；或 DLL 混用 |
| `java` 不是命令 / `UnsupportedClassVersionError` | 对应大版本 JDK/JRE | 核对 JAVA_HOME 与 PATH |
| `pip` "No matching distribution" / `Requires-Python` | 换 Python 版本或换 wheel | 确认解释器路径（Store 占位 vs 真实 Python） |
| `npm` `EBADENGINE` | 换 Node 版本（nvm / LTS） | 看 `package.json` engines |
| `ERROR: Microsoft Visual C++ 14.0 or greater is required` | VC++ Build Tools 或 prebuilt wheel | 优先换带预编译 wheel 的版本 |

> 运行时属于**系统级依赖**，按安装位置策略装 C 盘默认位置；装完当前会话 PATH 可能不刷新，验证要用新进程或重新读取 PATH。

---

## 16. 安装失败错误码与症状对照（先查表，再动手）

### MSI 错误码（`msiexec` 退出码 / 弹窗错误码）

| 码 | 含义 | 首选动作 |
|---|---|---|
| 1603 | 致命错误（通用） | 看 `MSI*.LOG` 找第一个 `Return value 3` 上下的真实原因：权限 / 文件占用 / 依赖缺失 / 磁盘 |
| 1618 | 另一个安装正在进行 | 等 `msiexec` 结束（任务管理器看 `msiexec.exe`），或重启 |
| 1612 | 安装源不可用 | 安装包被删/网络源断；重新获取安装包 |
| 1619 | 无法打开安装包 | 包损坏或下载不完整 → 重新下载并校验 SHA256 |
| 1638 | 已安装另一版本 | 先卸载旧版或升级安装 |
| 1641 / 3010 | 安装成功，需要重启 | 提示用户重启，重启后再冒烟 |
| 2502 / 2503 | 每用户安装失败（常伴随 TEMP 不可写/权限） | 修 `%TEMP%` 权限、以管理员运行、检查系统盘权限 |
| 1722 | RPC 服务不可用 | `msiserver` 异常：`net start msiserver`；仍失败查服务/重启 |
| 1935 | 程序集安装失败（依赖/VC++/注册表） | 装 VC++ 可再发行组件，检查事件日志 |
| 1335 | CAB 文件损坏 | 安装包损坏 → 重新下载 |
| 2753 / 2755 | 服务器返回意外错误（权限/临时目录） | 以管理员运行；检查 TEMP 与安装目录 ACL |

### 常见退出码 / 弹窗

| 症状 | 可能原因 | 处理 |
|---|---|---|
| `0x80070005` 拒绝访问 | 权限不足 / 杀软拦截 / 文件被占用 | 提权、暂停杀软仅作提示、关闭占用进程 |
| `0x80070643` 安装失败 | 通用安装失败 | 看日志（MSI / setup / 事件查看器） |
| `0x80070570` 文件或目录损坏 | 下载不完整 / 磁盘问题 | 重新下载 + `chkdsk` |
| `0x8007000e` 内存不足 | 磁盘/TEMP 不足或并发安装 | 清理空间、关闭占用 |
| `0xc000007b` / "无法正常启动" | 32/64 位 DLL 混用或架构不匹配 | 装对应架构运行时；重装 x64/x86 版本 |
| "This app can't run on your PC" | 架构/系统版本不符 | 换安装包 |
| "缺少 MSVCP140.dll / VCRUNTIME140.dll" | 缺 VC++ 2015-2022 | 装对应架构 VC++ |
| "需要安装 .NET 桌面运行时 x.x" | 缺 .NET 运行时 | 装对应大版本 Desktop Runtime |
| 空白窗口 / 界面不渲染 | 缺 WebView2 Runtime | 装 Evergreen Runtime |
| "不是内部或外部命令"（刚装完） | 当前会话 PATH 未刷新 / 未加入 PATH | 新开进程；检查 PATH 与 `Get-Command` 命中路径 |
| "另一个程序正在使用此文件" / `os error 32` | 文件被占用 | 关进程 / 重启后再装 |
| 安装中途卡住无进度 | 下载源慢 / 代理 / 被墙 | 换镜像源、放大超时、测 DNS（第 12 节） |
| `exit status 1` 且无明确报错 | 多为路径超 260 / 权限 / 磁盘满 | `Test-PathLength.ps1` + 磁盘 + TEMP |

### 判定原则

1. 先拿到**退出码 + 日志关键行 + 环境检查结果**三件证据，再下结论。
2. 一次只改一个变量（比如先只补 VC++ 再重试），避免归因不清。
3. 每个结论必须能对应到错误码或日志行；没有证据的写「未确认」。
4. 不通过关闭杀毒/防火墙/跳过签名校验来"让它装上去"。

---

## 17. 安装日志与证据位置

| 来源 | 位置 / 命令 |
|---|---|
| MSI 默认日志 | `%TEMP%\MSI*.LOG`（按修改时间倒序看最新） |
| MSI 详细日志 | `msiexec /i "<msi>" /L*v "%TEMP%\install-<name>.log"`（装完/失败后搜 `Return value 3`） |
| EXE 安装器日志 | `%TEMP%` 下 `setup*.log`、`*install*.log`；或 `setup.exe /LOG="<path>"`（以官方为准） |
| winget 日志 | `%LOCALAPPDATA%\Packages\Microsoft.DesktopAppInstaller_8wekyb3d8bbwe\LocalState\DiagOutputDir` |
| 事件查看器 | `Application` 日志，源 `MsiInstaller` / `Application Error`（`Get-WinEvent -FilterHashtable @{LogName='Application'; ProviderName='MsiInstaller'} -MaxEvents 20`） |
| pip / uv | `pip install -v`；uv 失败时加 `-v` 看解析/下载阶段 |
| npm | `npm install --loglevel=verbose`；`%LOCALAPPDATA%\npm-cache\_logs\` |

诊断报告里只贴关键行（首个错误、`Return value 3` 上下文、缺失 DLL 名），并注明日志文件路径，不整段粘贴。
---

## 18. 受限网络下的大文件下载与校验（慢速 / 易断）

**先测速再决定策略**（只读）：

```bash
curl -sSL --max-time 40 -o /dev/null -w "http=%{http_code} bytes=%{size_download} speed=%{speed_download} B/s time=%{time_total}s\n" -r 0-8388607 "<url>"
```

- 估算时间 = 文件大小 ÷ 速度。单线程 > 10 分钟就上分片并发（本机实测单线程 ~100 KB/s，223MB 要 35 分钟；12 并发约 6 分钟）。
- 下载前先拿到官方字节数与校验值（GitHub Release 的 `latest.yml` 里有 base64 编码的 SHA512；Release 页/官方文档有 SHA256）。

**分片并行 + 合并 + 校验（bash / Git Bash 模板）**：

```bash
mkdir -p parts && cd parts
URL="https://.../app-setup.exe"; SIZE=223539880; N=12
CHUNK=$(( (SIZE + N - 1) / N ))
for i in $(seq 0 $((N-1))); do
  s=$((i*CHUNK)); e=$((s+CHUNK-1)); [ $e -ge $SIZE ] && e=$((SIZE-1))
  curl -sSL --retry 8 --retry-delay 3 --max-time 2400 -r "$s-$e" -o "part.$(printf '%02d' $i)" "$URL" &
done
wait
ls -l part.* | awk '{s+=$5} END {print "TOTAL="s}'
cat part.* > ../app-setup.exe
```

- **分片完整性检查**：除最后一片外每片应恰好 `CHUNK` 字节；某片短了/0 字节 → 只补该片：整片重下用 `-o`，续传用 `-r <已有字节>-<end>` **追加**（`>> part.NN`）。
- **`-r` 与 `-C -` 不能同时用**（curl 报 `option -r: is badly used here`）；分片续传就是「range 起点 = 已有字节数 + 追加写」。
- 合并后必须校验：字节数 + SHA256/SHA512 + 数字签名；全部一致再安装，不一致删掉重下。

**PowerShell 校验（GitHub `latest.yml` 的 base64 SHA512 对比）**：

```powershell
$f = "D:\Downloads\<app>\app-setup.exe"
$hex = (Get-FileHash -Path $f -Algorithm SHA512).Hash
$b64 = [Convert]::ToBase64String([byte[]]($hex -split '(?<=\G..)(?=.)' | ForEach-Object { [Convert]::ToByte($_,16) }))
"size=$((Get-Item $f).Length) sha512_b64=$b64"
(Get-AuthenticodeSignature -FilePath $f) | Select-Object Status, @{n='Signer';e={$_.SignerCertificate.Subject}}, @{n='Issuer';e={$_.SignerCertificate.Issuer}}
```

- 校验记录写入下载目录 `SHA512SUMS.<name>.txt`（含来源 URL、大小、哈希、签名、日期），清理分片目录。
- **慢网络下的其它替代**：npm 包安装到独立目录（`npm install --prefix D:\App\<tool> <pkg>@<ver>` → 生成 `<tool>.cmd` 包装脚本调用 `node_modules\<pkg>\...`，Node 写工具链自带 `node.exe` 并留 `node` 兜底 → 用户 PATH 追加该目录 → `<tool> --version` 验证）；GitHub 源码在宿主下 `codeload.github.com/<owner>/<repo>/tar.gz/refs/heads/main` 再 `scp` 进 VM/目标机（VM 内 `git clone` 常见 `GnuTLS recv error`）。

---

## 19. 虚拟化与容器降级路线（精简系统 / 无 WSL2 / Docker Desktop 装不上）

### 何时走这条路线

需要 Docker Desktop / WSL2 / Linux 容器，但本机探测显示不可行（先跑 `Test-Virtualization.ps1`）：

- `Get-WindowsOptionalFeature` / `dism` 对 `VirtualMachinePlatform`、`Microsoft-Hyper-V-All` 返回空或 Feature unknown（精简/改造镜像）；
- `wsl.exe` 不存在、`vmcompute` 服务不存在；
- 此时 **Docker Desktop 路线直接放弃**，给用户 2~3 个选项（标注推荐）：① **VirtualBox + Linux VM + Docker Compose**（本机实测可行）；② 远端托管/云主机；③ 放弃。

### VirtualBox 安装（本机实测）

- 官方安装包静默安装到**默认 C 盘路径** `C:\Program Files\Oracle\VirtualBox`；虚拟化平台驱动/服务属系统级组件，按安装位置策略作例外并在台账写明原因。
- 坑：`INSTALLDIR=D:\App\VirtualBox`（或 `D:\VirtualBox`）静默安装报 **1603**，安装日志里是 `VBoxInstallHelper: CheckTargetDir: Checking failed with VERR_INVALID_NAME` → 别在非默认路径上死磕，直接用默认路径。
- 装完核对：`VBoxManage --version`、服务 `VBoxSup` 为 Running、`Test-Virtualization.ps1` 能列出 VM。

### 建 VM（Ubuntu cloud image + cloud-init）

```powershell
$vb = "C:\Program Files\Oracle\VirtualBox\VBoxManage.exe"
& $vb createvm --name bytebot --ostype Ubuntu_64 --register
& $vb modifyvm bytebot --memory 4096 --cpus 4 --graphicscontroller vmsvga --nic1 nat
& $vb createmedium disk --filename "D:\VMs\bytebot\bytebot.vdi" --size 40960
& $vb storagectl bytebot --name SATA --add sata --controller IntelAhci
& $vb storageattach bytebot --storagectl SATA --port 0 --device 0 --type hdd --medium "D:\VMs\bytebot\bytebot.vdi"
& $vb storageattach bytebot --storagectl SATA --port 1 --device 0 --type dvddrive --medium "D:\VMs\bytebot\seed\seed.iso"
& $vb modifyvm bytebot --natpf1 "ssh,tcp,127.0.0.1,2222,,22" --natpf1 "ui,tcp,127.0.0.1,9992,,9992"
```

- **镜像**：Ubuntu cloud image 的 `.vmdk`（`cloud-images.ubuntu.com`，如 `noble-server-cloudimg-amd64.vmdk`）可直接挂；也可 `clonemedium --format VDI` 转换后 `modifymedium --resize 40960` 扩盘。`minimal` 镜像是 qcow2 格式，不能直接给 VirtualBox 用。云镜像默认无密码，靠 cloud-init 建用户 + SSH 公钥。
- **cloud-init NoCloud seed.iso**：卷标必须是 `cidata`，内含 `user-data`（`#cloud-config`：users + ssh_authorized_keys + NOPASSWD sudo + packages + runcmd）与 `meta-data`（instance-id、local-hostname）。用 Python `pycdlib` 生成时开 Rock Ridge + Joliet，ISO9660 名必须是 8.3（`/USER_DAT.;1`、`/META_DAT.;1`，写 `/USER-DATA;1` 会报文件名非法）。验证：VM 内出现 `/var/lib/cloud/instance/` 或 runcmd 写的标记文件。
- **内存规划**：VM 内存 ≤ 宿主物理内存 25%~30%（本机 16GB → 4GB；实测给 6GB 时宿主只剩 1.2GB 空闲，4GB 后宿主空闲 5.12GB）。改内存：`controlvm <vm> acpipowerbutton` 关机 → `modifyvm <vm> --memory 4096` → 再启动。
- **端口转发只绑 127.0.0.1**：`--natpf1 "名称,tcp,127.0.0.1,宿主端口,,客机端口"`，安全靠回环绑定，不要写 0.0.0.0。
- **启停与登录**：`startvm <vm> --type headless`；`controlvm <vm> acpipowerbutton`（ACPI 优雅关机）；`showvminfo <vm> --machinereadable | findstr VMState`；SSH `ssh -i <key> -p 2222 -o StrictHostKeyChecking=no -o UserKnownHostsFile=<file> ubuntu@127.0.0.1`，`scp -P 2222`（注意 scp 用大写 `-P`）。给用户在工作目录留 `start/stop/status/ssh-<vm>.cmd` 便捷脚本。
- **重启恢复**：容器用 `restart: unless-stopped`，VM 重启后容器栈自动恢复（实测重启 VM 后 4 个容器自动 Up）。

### VM 内 Docker 踩坑（本机实测）

| 症状 | 原因 | 处理 |
|---|---|---|
| `docker pull` 卡住；日志 `lookup production.cloudfront.docker.com on 127.0.0.53:53: server misbehaving` | 系统解析器（127.0.0.53）不可用 | `/etc/docker/daemon.json` 加 `"dns":["223.5.5.5","119.29.29.29"]`（可同时加 `log-driver`/`log-opts`），`sudo systemctl restart docker` |
| Docker Hub 镜像拉不动 | 网络到 Docker Hub 受限 | `docker pull mirror.gcr.io/library/<img>:<tag>` 或 `public.ecr.aws/docker/library/<img>:<tag>` → `docker tag <mirror>/... <img>:<tag>` → `docker rmi` 别名 |
| GHCR 大层（GB 级）反复中断/回退 | 单连接慢且易断 | 先 `docker pull` 一次让小层与 manifest 落盘；再按 manifest 取各层 digest+size，range 分片并行 + 断点追加下载到 `/tmp/blob-<hex>`，`sha256sum` 校验后 `sudo install -o root -g root -m 644 /tmp/blob-<hex> /var/lib/containerd/io.containerd.content.v1.content/blobs/sha256/<hex>`；再 `docker pull` 会显示 "Already exists" 秒级完成 |
| VM 内 `git clone` 报 `GnuTLS recv error` | VM 直连 GitHub 不稳 | 宿主下 `codeload.github.com/.../tar.gz/refs/heads/main` → `scp` 进 VM 解压 |
| SSH 批量杀进程杀不掉/命令空输出 | `pkill -f` 匹配到自己的 ssh 命令行 | 用字符类模式 `pkill -f "[f]etch-blob"` 或数字 PID |

> 宿主可能走本地代理而 VM 的 NAT 直连不走代理，两边速度要分别测；VM 内下载慢同样用第 18 节的分片法。

### 冒烟与回滚

- 冒烟：宿主 `curl` 转发端口（Web 200 且 `<title>` 正确、API `/health` 或列表接口 200、桌面类可调截图/状态接口）；`Get-NetTCPConnection -State Listen` 确认只监听 127.0.0.1；`Test-Virtualization.ps1 -VmName <vm>` 确认 `VMState="running"`；重启 VM 后复查服务自动恢复；记录宿主空闲内存与 VM 内 `df -h`。
- 回滚：`controlvm <vm> acpipowerbutton` 关机 → `VBoxManage unregistervm <vm> --delete`（删注册与磁盘）→ 卸载 VirtualBox（控制面板或 `Uninstall.exe`）→ 删 `D:\VMs\<vm>` 与下载缓存。VM 目录里的 `seed/`、`ssh/` 含 SSH 私钥与免密 sudo 配置，提醒用户勿外传。

---

## 20. 安装器行为预判与安装后判定（NSIS/Electron、常驻进程、依赖缺口）

### 安装前先认安装器类型

| 类型 | 识别线索 | 静默 / 目录参数 | 注意 |
|---|---|---|---|
| MSI | `.msi` | `msiexec /i <msi> /qn /L*v <log>` | 错误码看第 16 节；目录属性以官方为准 |
| NSIS（含 electron-builder） | 安装包 `setup.exe`、`/S` 文档；仓库 `electron-builder.config.cjs` | `/S` 静默；`/D=<路径>` **必须放最后且不加引号** | 看 nsis 段：`oneClick` 默认 true → 每用户装到 `%LOCALAPPDATA%\Programs\<App>`，可能忽略 `/D`；`perMachine`/`allowToChangeInstallationDirectory` 决定能否选目录 |
| 其它 EXE 安装器 | 官方文档 | `/silent` `/VERYSILENT` `/quiet`（以官方为准） | 失败先找 `%TEMP%` 下安装日志 |

- **实测**：electron-builder NSIS 应用（Orca 1.4.316）`orca-windows-setup.exe /S /D=D:\App\Orca` 退出码 0、56 秒，安装器**采纳了 `/D`** 直接落到 D 盘（734MB / 6571 文件），无 C 盘残留、无需 Junction。
- **预案**：若 `/D` 被忽略（装到了 `%LOCALAPPDATA%\Programs\<App>`）：退出应用 → 整体移动到 `D:\App\<App>` → 原路径建 Junction（见第 4 节）→ 登记映射 → 重新启动验证。
- **安装前有 pending reboot**：MSI 容易 1618/1603；NSIS 不一定报错，但稳妥起见先重启再装（重启后核对 `LastBootUpTime`、CBS/WU RebootPending、PendingFileRenameOperations 已清）。用户选择"先下载、重启后再装"时：下载 → 校验 → 落 `SHA512SUMS` 记录 → 等重启。
- 安装后核对清单：安装目录体积与文件数、`VersionInfo`/`--version`、卸载注册表项（HKCU/HKLM/WOW6432Node 三处）、快捷方式（桌面路径用 `[Environment]::GetFolderPath('Desktop')`，本机可能重定向到 D 盘）、用户 PATH 是否新增条目、自启项、监听端口与**绑定地址**（仅 `127.0.0.1` 优于 `0.0.0.0`）。

### 启动与"退出残留"判定（Electron 应用）

- 用 `explorer.exe "<exe>"` 启动（模拟双击），等 10~20 秒再查进程与 `MainWindowTitle`；同时看监听端口归属。
- **后台驻留属设计行为**：Electron 应用关闭主窗口后，渲染/GPU/网络进程退出，但 daemon（保活 Agent 会话）、终端宿主（如 `orca-terminal-host`）、crashpad 会继续驻留。判定「退出残留」前先看残留进程的命令行和自启项：属设计驻留 → 在冒烟表里写「符合设计」并列出驻留进程；否则才是孤儿进程。
- **日志**：`%APPDATA%\<App>\logs\`（如 `daemon.log`、`main.trace.ndjson`）；数 `error/fatal` 行数，搜 `Failure`、`Error:`。日志里的 `git version` / `git clone` Failure 往往直接暴露依赖缺口。
- **依赖缺口单列 ⚠️**：应用能开、版本对，但核心功能依赖外部组件未就绪（如 git 不在 PATH → worktree 不可用；无已登录 CLI Agent → 无法跑 Agent；模型 API Key 未填 → 任务可建但调不了模型）。冒烟结论判「**部分通过**」，报告里写清缺什么、补装命令/配置步骤、补完怎么复测。

### 接入类变更（把外部 CLI / Agent 登记进桌面应用）

- 优先用应用自带 CLI 或设置界面；本机 Orca 实测：`orca agent installed` 列出已识别 Agent（`--json` 更详细），不在 PATH 的 CLI 通过设置 `agentCmdOverrides` 登记（Settings → Agents → Command，或对运行时命名管道发 `settings.mutateAgentLaunch` RPC，参数 `{"type":"command","agent":"<id>","value":"<完整路径>"}`）。
- 改前备份应用配置（如 `%APPDATA%\Orca\profiles\local-default\profile-state.db`）；改后从应用侧读回确认已持久化（`agentCmdOverrides`、默认 Agent）。
- 真实验证：`orca agent launch --agent <id> --surface terminal --json` → `orca terminal read --terminal <id> --screen --json` 看屏幕输出 → `orca terminal close --terminal <id> --tab --json` 清理，并检查无残留进程。
- 路径写规范形式（`C:/...` 或 `C:\...`，别写 `C://...`）；指向工具链内置目录的路径带版本号，工具链升级后会失效，要在报告里提醒；默认参数带 `--yolo`（跳过确认）时提示权限风险。
