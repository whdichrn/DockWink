<p align="center">
  <img src="Sources/DockCounts/Resources/AppIcon.png" width="112" height="112" alt="DockWink 图标">
</p>

<h1 align="center">DockWink</h1>

<p align="center"><strong>Your Dock, with better window control.</strong></p>

<p align="center">
  <a href="README.md">English</a> · <a href="README.zh-CN.md">简体中文</a>
</p>

<p align="center">
  在 Dock 查看窗口数量，点按图标选择窗口，用 <code>⌘Tab</code> 恢复最小化的窗口。
</p>

<p align="center">
  <img src="assets/showcase.zh-CN.png" width="800" alt="浅色备忘录菜单显示单个窗口的操作，深色预览菜单显示批量操作。角标分别为 4↓1 和 4↓2。">
</p>

---

## 四个独立开关

菜单栏和设置页共用以下开关。暂停 DockWink 或单独关闭某项功能后，之前的选项都会保留。

| 功能 | 设置位置 | 行为 |
| --- | --- | --- |
| **Dock 角标** | Dock | 查看总窗口数和已最小化数量。可选择统计当前桌面、当前显示器或所有窗口。 |
| **Dock 点按** | Dock | 点按图标显示窗口菜单。可独立开启前台单窗口最小化，即使关闭菜单也能使用。 |
| **固定 Dock** | Dock | 多显示器下将底部 Dock 固定在指定屏幕，防止误触跳屏。按住 `⌥` 移至其他屏幕底部可切换并重新固定。 |
| **⌘Tab 切换** | ⌘Tab | 当窗口全部最小化时，恢复唯一窗口。有多个窗口时，可显示居中的窗口菜单或恢复最近的窗口。还可单独选择在没有窗口时让应用新建窗口。 |

## 窗口菜单

Dock 点按和 ⌘Tab 切换共用同一个窗口菜单。点按 Dock 图标时，默认仅在应用有多个窗口时显示，也可选择「任意窗口」。菜单打开时再次点按同一图标，可执行系统默认操作或仅收起菜单。

- 按方向键和回车键或直接按 `1–9` 选择窗口。✓ 表示主窗口，◇ 表示已最小化。
- 悬停窗口行可最小化、恢复或关闭。悬停应用名称可展示全部、全部最小化或全部关闭。全部关闭前需要确认，遇到需处理的窗口时会停止。
- 在 **外观** 页预览窗口菜单和 Dock 角标。DockWink、窗口菜单和 Dock 角标可分别跟随系统或使用浅色、深色。

## 读懂角标

图中「备忘录」的 `4↓1` 表示共 4 个窗口，其中 1 个已最小化。「预览」的 `4↓2` 表示 4 个窗口中有 2 个已最小化。有最小化窗口时始终显示其数量。总窗口数可选择「自动」「始终显示」或「不显示」。默认的「自动」在全部最小化时只显示 `↓4`。角标风格、尺寸和背景不透明度可在 **外观** 页调整。

## 下载与安装

**从 DockCounts 升级** 请先退出旧版，将 `/Applications/DockCounts.app` 改名为 `DockWink.app`，再用新版覆盖。两者共用应用标识和设置，请仅保留一份。升级后请检查辅助功能权限和登录项。

1. 前往 [GitHub Releases](https://github.com/whdichrn/DockWink/releases/latest) 下载最新通用版 ZIP 压缩包（支持 Apple Silicon 与 Intel，系统要求 macOS 15+）。
2. 解压后将 `DockWink.app` 拖入 `/Applications`（应用程序）目录并启动。
3. 在 **系统设置 → 隐私与安全性 → 辅助功能** 中允许 `DockWink`。
   > **提示**：公开下载包使用 ad-hoc 签名，跨版本覆盖升级后若系统提示未授权，请在辅助功能列表中移除旧记录并重新勾选 `/Applications/DockWink.app`。从源码本地构建时脚本会自动使用本机开发证书签名，后续更新无需重复授权。
4. 可按需在 **系统设置 → 桌面与程序坞** 中开启「将窗口最小化至应用程序图标」。

## 构建与测试

环境要求：macOS 15+、Xcode 16 或更新版本（Swift 6 工具链）。修改 SVG 后重新生成图标资源需安装 `librsvg`（`rsvg-convert`）。

```sh
# 1. 运行单元测试（无需桌面交互权限）
swift test

# 2. 构建本机架构 .app
scripts/build-app.sh

# 或构建 Apple Silicon + Intel 通用版本
DOCKCOUNTS_UNIVERSAL=1 scripts/build-app.sh
scripts/verify-universal.sh

# 3. 从 Artwork/*.svg 重新生成图标与菜单栏 PDF 资源（需 librsvg）
scripts/generate-icons.sh
```

集成测试需要辅助功能权限。先退出 DockWink，切回普通桌面，并让 Dock 保持可见。

```sh
DOCKCOUNTS_TEST_MENU=1 scripts/test-live.sh
```

## 实现与权限边界

- DockWink 不截屏，不收集遥测数据，不在后台联网。手动点击「检查更新」时才会查询 GitHub Releases。
- Dock 点按保留系统的右键、修饰键点按和拖动操作。⌘Tab 切换会检查桌面切换和窗口可见状态，降低意外新建窗口的概率。
- 固定 Dock 仅在多显示器且 Dock 位于底部时运行轻量的鼠标移动监听线程，单屏或左/右侧 Dock 时自动休眠，并保留上下堆叠屏幕交界处的跨屏移动。
- Apple 的 `NSDockTile` 仅适用于本应用自身图标，无法为其他应用写入角标；角标层使用忽略鼠标事件的透明 `NSPanel` 跟随辅助功能 API 暴露的 Dock 图标坐标。
- 在 **Dock → Dock 角标 → 统计范围** 里选择所需范围。**当前桌面**以 Dock 所在显示器的活动桌面为准，共用桌面时覆盖整个活动桌面。**当前显示器**也包含该显示器上的其他桌面。默认的 **所有窗口**覆盖全部显示器和桌面。
- 角标统计使用辅助功能接口和只读的 WindowServer 元数据。macOS 私有 Spaces 接口不可用时，角标统计各应用通过辅助功能报告的窗口。部分应用提供的窗口信息有限，跨桌面统计可能不完整。
- `scripts/build-app.sh` 会优先自动使用本机钥匙串中可用的 `Developer ID Application` / `Apple Development` / `DockCounts` 代码签名证书（也可通过 `DOCKCOUNTS_SIGN_IDENTITY` 指定，传 `-` 强制 ad-hoc）；CI 与无证书环境自动回退到 ad-hoc 签名。
- 在 **通用 → 诊断** 中可开启本机日志。记录应用标识、进程号、计数和操作结果，省略窗口标题、文档路径与内容。日志位于 `~/Library/Logs/DockWink`，最多保留 7 个 UTC 自然日和 20 MB，可从设置中打开目录或清除日志。

## License

基于 [MIT License](LICENSE) 开源。
