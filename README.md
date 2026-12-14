# api_switch

[![CI](https://github.com/wang33550/api_switch/actions/workflows/ci.yml/badge.svg)](https://github.com/wang33550/api_switch/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
![Platform](https://img.shields.io/badge/Platform-Windows%2010%2F11-0078D6)

专为 Windows 打造的**零外部依赖、零广告、纯明文源码可审计**的 **Codex / Claude Code** API 中转站与多分组 Key 切换工具。

不捆绑本地反向代理、不夹带赞助商推广预设、不上传任何遥测数据；使用 Windows 原生 **DPAPI** 加密保存密钥，支持**系统托盘一键切号**、**Claude 模型系列别名自动对齐**、**中转站余额自动探测**以及 **`happy` 远程会话环境自愈重启**。

![API Switch 主窗口，截图使用示例线路和模拟测试数据](docs/ui.png)

在左侧搜索线路，右键可收藏或切换。顶部显示 Codex 与 Claude Code 已写入的配置。修改分组后，选「保存」只更新存档，选「保存并切换」还会将线路写入客户端配置。[深色模式预览](docs/dark.png)和上图均使用示例数据。

**从旧版升级** 请退出旧托盘进程并复制完整的 `src` 目录。已保存的分组会保留。启动和刷新时不再自动导入客户端配置。如需补录，打开「新增 → 导入当前配置」或运行 `-ImportCurrent`。

---

## 为什么做这个小工具？

如果你在 Windows 上高频使用 **Codex** 和 **Claude Code** 并接入多家 API 中转站，通常会遇到这些痛点：

- **同一个中转站开了多个分组 Key**（如 `plus`、`team`、`官转`、`特惠`），中转站一旦换防封域名，传统卡片式工具得逐个改地址；
- **不同中转站的 Claude 模型命名五花八门**（带日期、带 `-high-fast` 等自定义后缀），每次换渠道都要手改模型名；
- **Windows 环境变量继承顽疾**：切完 Codex 配置后，已运行的 Codex 桌面版（`ChatGPT.exe`）、`codex app-server` 以及手机远程控制用的 **`happy daemon`** 仍然抱着旧环境变量不放；
- **安全顾虑**：不想把主力 API Key 填进几十上百 MB、闭源或满屏推广的打包软件里。

`api_provider_switcher.ps1` 是命令行、WinForms 和托盘共用的入口。**更新时请连同 `src` 目录一起复制**，并退出旧托盘进程后再启动。入口会按相对路径加载各功能脚本。

---

## 核心特性

- **三层树结构（`AI 工具 → 中转站 → 分组 Key`）**
  ```text
  Codex
    relay-a                     2/2
      plus  ✓                118 ms
      team                   125 ms
    relay-b                     1/2
      default                160 ms
      backup                Key 失效
  Claude Code
    ...
  ```
  `Base URL` 绑定在中转站层，中转站换域名只需改一次，所有分组存档一起更新。已运行客户端需要重新应用线路。
- **准确标记所选分组**：同一地址和同一 Key 下也能区分所选分组。CLI、托盘和后台重启串行修改配置，过期重启请求不会切回旧线路。
- **自动对齐最新模型与 Claude 稳定别名**
  - **Codex**：默认自动探测并写入中转站最新主对话模型（自动剔除 embedding / image / compact / auto-review 等非主模型），也支持手动固定模型。
  - **Claude Code**：切换时自动探测该 Key 可用的模型列表，将 `opus`、`fable`、`sonnet`、`haiku` 自动映射到该渠道实际提供的最新同系列模型 ID。日常在 Claude Code 中永远只需输入 `/model fable` 或 `/model opus`，无需记忆各家后缀。
- **系统托盘快捷切换（`-Tray`）**
  默认关闭窗口后驻留托盘，可在「设置」中关闭。双击托盘图标恢复窗口，右键可切换线路、测试全部或退出。使用 `启动托盘常驻.vbs` 可直接在后台启动。
- **诊断与切换**
  测试结果在窗口内展示，点「详情」查看完整报告。「更多」或线路右键菜单提供重新应用、配置自检和最近使用等选项。
- **切换后选择是否重启**
  主窗口和托盘写入配置后会提示选择「仅修改配置」或「重启并自检」。默认保留现有会话。选中当前分组也可以直接点「重启并自检」。[切换提示](docs/restart-choice.png)和[自检结果](docs/restart-result.png)使用示例数据。
- **两阶段并发测活与余额查询**
  并发请求 `GET /models` 检测连通性（区分 Key 失效、地址不可达、额度限制、服务端故障和没有兼容主模型）；每个地址单独计时。连通正常时顺带查询兼容 OneAPI / NewAPI 的账单接口。不支持账单接口的站点会自动忽略。测速不代表推理成功或上游模型身份。
- **`happy` 远程会话 + Codex 桌面版重启自愈**
  重启会强制停止相关进程及其子进程。请先保存工作。自检通过配置和进程启动时间估算状态，无法确认每个客户端的实际请求。
- **工程与安全细节**
  - **DPAPI 本地加密**：保存的 API Key 使用当前 Windows 账户 DPAPI 加密（`api_key_protected`），编辑已有 Key 时默认留空防误改 / 防肩窥；输入框填入新 Key 时可直接点击「测试」验证后再决定是否保存；
  - **写入保护**。先写临时文件并刷盘，替换失败后停止写入。Codex 提交失败会尝试恢复原来的用户变量和进程变量。多文件操作及意外断电仍有风险。
  - **极速环境变量广播**：直写 `HKCU\Environment` 并使用 500ms 超时的 `SendMessageTimeout` 广播一次，避开 `.NET SetEnvironmentVariable` 遇到未响应窗口卡死 15 秒的通病；
  - **测试**。逻辑用例共享本机模拟服务，每个用例有独立目录和模拟用户变量。CI 检查 PowerShell 7、Windows PowerShell 5.1 和 WinForms UI 冒烟流程。

---

## 快速开始

### 环境要求
- Windows 10 / 11
- PowerShell 7（推荐，`pwsh.exe`）或系统自带 Windows PowerShell 5.1

### 启动方式

1. **直接打开图形界面**：双击 `启动api_switch.cmd`
2. **无窗口常驻系统托盘**：双击 `启动托盘常驻.vbs`
3. **（可选）本地编译 `.exe` 启动器**：
   仓库不直接托管二进制 `.exe`，你可以随时用系统自带的 `.NET Framework csc.exe` 一键本地编译生成 `启动api_switch.exe`（源码见 [`src/Launcher.cs`](src/Launcher.cs)）：
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File .\build-launcher.ps1
   ```

### 命令行（CLI）用法

```powershell
$s = ".\api_provider_switcher.ps1"
pwsh -NoProfile -File $s -ImportCurrent                                             # 按需导入当前配置
pwsh -NoProfile -File $s -List                                                        # 树形列出所有 Key、余额与状态
pwsh -NoProfile -File $s -TestAll                                                     # 并行测试全部 Key
# 新增分组优先使用图形界面。交互 CLI 省略 -ApiKey 时会安全提示输入。
# 非交互 CLI 缺少密钥会失败。避免把密钥写入命令行参数。
pwsh -NoProfile -File $s -App codex -Use relay-a/plus                                 # 切换线路
pwsh -NoProfile -File $s -App codex -Use relay-a/plus -Restart                        # 切换并后台重启 + 自检
pwsh -NoProfile -File $s -App claudecode -SelfCheck                                   # 运行环境与配置自检
pwsh -NoProfile -STA -File $s -Tray                                                   # 系统托盘常驻模式
pwsh -NoProfile -File $s -Help                                                        # 查看命令行帮助
pwsh -NoProfile -File $s -Version                                                     # 查看当前版本号
```

更多细节说明（配置存储结构、Codex / Claude 写入规则、测试状态含义）请参见 **[使用说明.md](使用说明.md)**，版本更新记录见 **[CHANGELOG.md](CHANGELOG.md)**。

---

## 代码结构

| 脚本 | 职责 |
|---|---|
| `src/Runtime.ps1` | 文件写入、互斥和 Windows 环境变量 |
| `src/Profiles.ps1` | 分组存档、版本检查和整站改址或删除的回滚 |
| `src/Providers.ps1` | Codex TOML 与 Claude Code 设置读写 |
| `src/Switching.ps1` | 切换顺序、缓存选择与激活标记 |
| `src/Probes.ps1` | 模型排序、并发测活与额度估算 |
| `src/Restart.ps1` | 自检、重启及 Happy 的延迟恢复 |
| `src/DesktopState.ps1` | 界面偏好、配置状态、保存和应用 |
| `src/Window.ps1` | 界面事件、托盘和后台工作线程 |
| `src/Desktop.cs` | WinForms 主窗口、托盘界面和重启结果弹窗 |

## 运行自动化测试

逻辑测试在临时目录运行，使用本机模拟接口和测试凭据。界面测试会短暂打开窗口。

每个逻辑用例单独创建配置目录。命令行测试使用独立分组目录，避免迁移样例参与“测试全部”。

```powershell
pwsh -NoProfile -File .\tests\run-tests.ps1 -NoUi          # 运行逻辑单元测试（无弹窗）
pwsh -NoProfile -File .\tests\run-tests.ps1 -BothShells    # 同时在 PS 7 和 PS 5.1 跑逻辑测试 + UI 冒烟
pwsh -NoProfile -File .\tests\run-tests.ps1 -UiOnly        # 仅运行 WinForms UI 自动化冒烟测试
pwsh -NoProfile -File .\tests\run-tests.ps1                # 运行逻辑测试 + WinForms UI 自动化冒烟测试
```

---

## 开源协议

[MIT License](LICENSE)
