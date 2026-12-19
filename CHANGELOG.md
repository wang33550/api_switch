# Changelog

## [1.3.1] - 2026-12-19

- 根据分组状态显示「切换线路」「保存并切换」「应用更改」或「重启并自检」。切换成功后恢复重启选择，默认仅修改配置。
- 统一浅色、深色弹窗。自检先显示摘要，详细报告可展开。检测到进程未退出或桌面版未恢复时会给出提示。

## [1.3.0] - 2026-12-14

- 新增「保存并应用」、撤销、未保存提醒和对过期编辑的保护。保留单独保存、重新应用和手动重启选项。
- 合并新增入口，移入右键及「更多」菜单的操作包括诊断、重启和删除。测试结果改为内联摘要和按需查看的详情。
- 支持搜索、收藏置顶、切回上一条线路、深色模式、最近 12 次成功响应时间和窗口布局记忆。
- 默认关闭窗口后驻留托盘，可从「设置」关闭。启动、刷新和普通 CLI 命令不再自动补录线路。请用「新增 → 导入当前配置」或 `-ImportCurrent`。
- 增加界面状态、历史记录、存档变更与应用失败的回归用例，使用进程内用户变量替身验证实际窗口的成功切换。

## [1.2.0] - 2026-12-14

### 变更
- 主窗口改用深色线路栏和浅色详情区，分别显示已写入的配置、当前选项和最近测试。新增空列表引导、窄窗口滚动以及托盘隐藏密钥。界面源码位于 `src/Desktop.cs`。
- 将入口脚本拆分为七个职责独立的脚本，保留原命令行、托盘和 WinForms 启动方式。更新时请同步复制 `src` 目录。
- 分组按应用和标识匹配，重复地址和相同凭据不再触发多余补录。过期的探测、切换及重启请求会被拒绝。
- 支持更新与删除中转站时的异常回滚。删除分组保留同目录的用户文件。发生断电或进程被强制终止时，多文件变更仍可能不完整。
- 单独记录测速结果和最近一次成功的模型列表。明确拒绝访问时保留当前线路。分开计算每条请求的延迟，改进版本及日期排序。
- Codex 使用用户环境变量，交互终端新增分组时可省略 `-ApiKey`。自检隐藏密钥内容。重启仍可能强制停止命中的进程树。

### 测试
- 扩展界面测试，覆盖首次添加入口、两款工具的模型输入框、密钥可见性重置及成功和失败的测试详情。
- 各用例使用独立临时目录。加载业务代码后覆盖用户环境读写并检查函数来源。增加切换竞态、重复分组、回滚和旧回复处理的回归测试。
- CI 运行 PowerShell 7、Windows PowerShell 5.1 逻辑测试以及独立的界面冒烟任务。

## [1.1.2] - 2026-11-30

### Fixed
- **修复点击「缩到托盘」或 `-Tray` 启动后程序直接退出的严重缺陷**：将主界面消息循环从模态 `Form.ShowDialog()` 改为 `Application.Run(ApplicationContext)`，避免隐藏窗口（`$form.Hide()`）触发 `DialogResult.Cancel` 导致进程销毁托盘图标并退出。
- **托盘图标保底回退**：`$trayIcon.Icon` 在自定义 GDI 图标不可用时自动回退至 `[Drawing.SystemIcons]::Application`，避免托盘图标不可见。
- **补充托盘驻留与单实例唤醒自动化测试**：`tests/ui-smoke.ps1` 新增点击「缩到托盘」后校验进程保持常驻，以及二次启动同一配置目录时自动唤醒原窗口的端到端回归测试。

## [1.1.1] - 2026-11-30

### Fixed
- **修复 PowerShell 7.6（.NET 10）下 WinForms 启动 GDI+ 崩溃**：使用 `Panel` + `Splitter` 替代 `System.Windows.Forms.SplitContainer`，消除 `SplitContainer.RepaintSplitterRect()` 在 `OnVisibleChanged` 阶段抛出的 `A generic error occurred in GDI+` 异常，同时保留可拖拽调整的双栏布局。
- **提升 UI 冒烟测试弹窗关闭稳定性**：`tests/ui-smoke.ps1` 改用 Win32 `GetDlgItem`（`IDOK`/`IDYES`/`IDNO`/`IDCANCEL`）+ `BM_CLICK` 直接点击弹窗按钮，避免受限会话下 `SendKeys.SendWait` 触发 `Access is denied`。

## [1.1.0] - 2026-11-30

### Added
- **CLI `-Version` / `-Help` 参数**：无需加载配置或弹窗即可快速查看版本号与命令行帮助。
- **单实例防重复托盘与唤醒**：同一配置目录（`CodexHome`）下仅允许运行一个 UI / 托盘实例；在托盘常驻时再次启动主界面会自动唤醒原有窗口。
- **编辑已有 Key 时直接测试未保存的新 Key**：在 Key 详情页输入框填写新 Key 后，点击「测试」可直接探测新填 Key，无需先覆盖保存。
- **GitHub Actions CI**：每次推送与 PR 在 `windows-latest` 上自动校验 `.ps1` 语法、UTF-8 BOM 编码、PowerShell 7 与 Windows PowerShell 5.1 逻辑测试以及 `.exe` 启动器编译。
- **`.gitignore` 加固**：补充排除 `*.exe`、`*.msi`、`build/`、`dist/`、`config.json`、`.env*`、`auth.json`、`settings.json`、`config.toml` 等本地敏感/构建产物。

### Fixed
- **TOML 顶层键作用域与特殊字符转义**：`Get-TomlTopString` / `Set-TomlTopString` / `Remove-TomlTopKey` 及 `Read-CodexCurrent` 严格限定在首个 `[table]` 之前解析与替换顶层键，防止误读或误改 `[profiles.*]` 内的同名字段，并修复 `$1` / `$&` 与反斜杠引号的往返转义问题。
- **原子落盘临时文件清理**：`Write-TextUtf8NoBom` 使用带随机后缀的临时文件名并在 `finally` 中确保残余 `.tmp` 清理。
- **HttpClient 资源释放与并发取消处理**：`Invoke-ProbeBatch` 完整释放 `HttpRequestMessage` / `HttpResponseMessage`，并在取消账单探测任务时安全观测未完成的 `UsageTask`。
- **GDI `HICON` 句柄泄漏修复**：`New-AppTrayIcon` 在克隆托管 `Icon` 后显式调用 `DestroyIcon` 释放原生句柄。
- **Claude Code 自检覆盖率提升**：`Invoke-ApiSwitchSelfCheck` 补充检查用户级 `ANTHROPIC_BASE_URL` 与 `ANTHROPIC_MODEL` 残留环境变量。
- **PowerShell 7 探测增强**：`src/Launcher.cs` 与 `启动托盘常驻.vbs` 补充探测 `ProgramFiles(x86)` 与 `PATH` 中的 `pwsh.exe`，启动器同时支持 `-Tray` / `--tray` / `/tray`。

## [1.0.0] - 2026-11-29

### Added
- 初始开源版本（`f042a17`）：三层树形管理（工具 → 中转站 → 分组 Key）、Windows DPAPI 本地加密、Codex 最新模型自动探测、Claude Code 稳定别名映射（`opus` / `fable` / `sonnet` / `haiku`）、系统托盘快捷切换（`-Tray`）、Two-phase 并发测活与 OneAPI/NewAPI 余额查询、`happy` 远程及 Codex 桌面端重启自愈、C# 无黑框启动器源码（`src/Launcher.cs` + `build-launcher.ps1`）及 136 项自动化断言测试。
