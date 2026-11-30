# api_switch

[![CI](https://github.com/wang33550/api_switch/actions/workflows/ci.yml/badge.svg)](https://github.com/wang33550/api_switch/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
![Platform](https://img.shields.io/badge/Platform-Windows%2010%2F11-0078D6)

专为 Windows 打造的**零外部依赖、零广告、纯明文源码可审计**的 **Codex / Claude Code** API 中转站与多分组 Key 切换工具。

不捆绑本地反向代理、不夹带赞助商推广预设、不上传任何遥测数据；使用 Windows 原生 **DPAPI** 加密保存密钥，支持**系统托盘一键切号**、**Claude 模型系列别名自动对齐**、**中转站余额自动探测**以及 **`happy` 远程会话环境自愈重启**。

---

## 为什么做这个小工具？

如果你在 Windows 上高频使用 **Codex** 和 **Claude Code** 并接入多家 API 中转站，通常会遇到这些痛点：

- **同一个中转站开了多个分组 Key**（如 `plus`、`team`、`官转`、`特惠`），中转站一旦换防封域名，传统卡片式工具得逐个改地址；
- **不同中转站的 Claude 模型命名五花八门**（带日期、带 `-high-fast` 等自定义后缀），每次换渠道都要手改模型名；
- **Windows 环境变量继承顽疾**：切完 Codex 配置后，已运行的 Codex 桌面版（`ChatGPT.exe`）、`codex app-server` 以及手机远程控制用的 **`happy daemon`** 仍然抱着旧环境变量不放；
- **安全顾虑**：不想把主力 API Key 填进几十上百 MB、闭源或满屏推广的打包软件里。

`api_switch` 用一个单文件 PowerShell 脚本（配合原生 WinForms 界面 + 命令行 CLI + 系统托盘）把上面几件事干净利落地解决掉。

---

## 核心特性

- **三层树结构（`AI 工具 → 中转站 → 分组 Key`）**
  ```text
  Codex
    relay-a   ✔
      ● plus     ✔ 正常 118ms · 余 $37.50
      team       ✔ 正常 125ms · 无限额度
    relay-b   ⚠ 1/2
      default    ✔ 正常 160ms
      backup     ✘ Key 失效
  Claude Code
    ...
  ```
  `Base URL` 绑定在中转站层，中转站换域名只需改一次，旗下所有分组 Key 自动同步生效。
- **自动对齐最新模型与 Claude 稳定别名**
  - **Codex**：默认自动探测并写入中转站最新主对话模型（自动剔除 embedding / image / compact / auto-review 等非主模型），也支持手动固定模型。
  - **Claude Code**：切换时自动探测该 Key 可用的模型列表，将 `opus`、`fable`、`sonnet`、`haiku` 自动映射到该渠道实际提供的最新同系列模型 ID。日常在 Claude Code 中永远只需输入 `/model fable` 或 `/model opus`，无需记忆各家后缀。
- **系统托盘快捷切换（`-Tray`）**
  支持一键「缩到托盘」或通过 `启动托盘常驻.vbs` 静默常驻右下角托盘；右键托盘菜单即可直接切换 Codex / Claude Code 线路并按需触发后台重启自检。内置同配置目录单实例保护，托盘常驻时再次打开主界面会自动唤醒原有窗口，避免重复图标。
- **两阶段并发测活与余额查询**
  并发请求 `GET /models` 检测连通性（区分 Key 失效、地址不可达/网页劫持、402/429 限流、5xx 故障）；连通正常时顺带查询兼容 OneAPI / NewAPI 的账单接口展示剩余刀数或无限额度，不支持账单接口的站点自动静默忽略。
- **`happy` 远程会话 + Codex 桌面版重启自愈**
  内置进程树扫描与双阶段恢复（`BackgroundRestart` + `HappyResurrect`），确保重启后的 `happy daemon` 与 Codex 桌面端完整继承新线路配置，并对比进程启动时间完成闭环自检。
- **工程与安全细节**
  - **DPAPI 本地加密**：保存的 API Key 使用当前 Windows 账户 DPAPI 加密（`api_key_protected`），编辑已有 Key 时默认留空防误改 / 防肩窥；输入框填入新 Key 时可直接点击「测试」验证后再决定是否保存；
  - **无损配置合并 & 原子落盘**：先写临时文件并 `Flush(true)` 刷盘再 `File.Replace` 原子替换，绝不损坏 `config.toml` / `settings.json` 中的 MCP、插件、权限与自定义项；
  - **极速环境变量广播**：直写 `HKCU\Environment` 并使用 500ms 超时的 `SendMessageTimeout` 广播一次，避开 `.NET SetEnvironmentVariable` 遇到未响应窗口卡死 15 秒的通病；
  - **完整 CLI 与离线测试**：支持纯命令行调用，内置本地并发 Mock 中转站的 **164 项逻辑断言测试**与 UI 自动化冒烟测试，并接入 GitHub Actions 持续集成（PowerShell 7 + Windows PowerShell 5.1）。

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
pwsh -NoProfile -File $s -List                                                        # 树形列出所有 Key、余额与状态
pwsh -NoProfile -File $s -TestAll                                                     # 并行测试全部 Key
pwsh -NoProfile -File $s -App codex -Add -BaseUrl https://api.relay-a.example/v1 -Group plus -ApiKey sk-...
pwsh -NoProfile -File $s -App codex -Use relay-a/plus                                 # 切换线路
pwsh -NoProfile -File $s -App codex -Use relay-a/plus -Restart                        # 切换并后台重启 + 自检
pwsh -NoProfile -File $s -App claudecode -SelfCheck                                   # 运行环境与配置自检
pwsh -NoProfile -STA -File $s -Tray                                                   # 系统托盘常驻模式
pwsh -NoProfile -File $s -Help                                                        # 查看命令行帮助
pwsh -NoProfile -File $s -Version                                                     # 查看当前版本号
```

更多细节说明（配置存储结构、Codex / Claude 写入规则、测试状态含义）请参见 **[使用说明.md](使用说明.md)**，版本更新记录见 **[CHANGELOG.md](CHANGELOG.md)**。

---

## 运行自动化测试

测试全部在临时沙箱目录与本地随机端口 Mock HTTP 服务中执行，**不会读写你的真实配置，也不会访问任何外部网络**：

```powershell
pwsh -NoProfile -File .\tests\run-tests.ps1 -NoUi          # 运行逻辑单元测试（无弹窗）
pwsh -NoProfile -File .\tests\run-tests.ps1 -BothShells    # 同时在 PS 7 和 PS 5.1 跑逻辑测试 + UI 冒烟
pwsh -NoProfile -File .\tests\run-tests.ps1 -UiOnly        # 仅运行 WinForms UI 自动化冒烟测试
pwsh -NoProfile -File .\tests\run-tests.ps1                # 运行逻辑测试 + WinForms UI 自动化冒烟测试
```

---

## 开源协议

[MIT License](LICENSE)
