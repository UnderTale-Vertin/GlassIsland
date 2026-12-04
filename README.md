# GlassIsland

> [!IMPORTANT]
> 本项目是 [Wang060919/ObsidianGlassTasks](https://github.com/Wang060919/ObsidianGlassTasks) 的 **macOS 移植版**。任务提取脚本（`Resources/vendor/tasks.js`，改自 `resources/ui/tasks.mjs`）、界面设计与中文文案均来自该项目，特此引用与致谢；第三方组件许可见 [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md)。

把 ObsidianGlassTasks 的「液态玻璃 Obsidian 待办」移植到 macOS，并以**灵动岛**形态呈现：屏幕顶部（刘海位）的黑色玻璃胶囊，悬停即展开任务面板，点击固定、再点消失。

- macOS 14+（macOS 26 使用系统原生 Liquid Glass 与胶囊↔面板形变动画；旧系统回退 `.ultraThinMaterial`）
- 纯原生 Swift（AppKit 壳 + SwiftUI 内容层 + JavaScriptCore），无第三方依赖
- 任务提取逻辑直接复用原仓库的 markdown-it 脚本，与 Windows 版**逐字节同语义**

## 它能做什么

与原版一致：读取一篇 Markdown 笔记，把未完成的 `- [ ]` 任务显示在玻璃面板上；勾选后只翻转原文件中那一个字节写回（保留 BOM、换行与一切其他内容）；支持撤销最近一次完成、`[[双链]]` 跳转 Obsidian、行内 Markdown（粗体/斜体/代码/删除线/链接）、隐藏 `#todo` 标签、约 2 秒自动同步。

相比 Windows 版的差异：

| 原版（Windows） | GlassIsland（macOS） |
| --- | --- |
| D3D11 + Desktop Duplication 采集桌面做折射 | 系统 Liquid Glass 材质（无屏幕采集，天然省电） |
| WebView2 渲染 UI | SwiftUI 原生渲染 |
| PowerShell 7 写回 | Swift `FileHandle` 原位单字节写回（语义相同，已移植原版测试用例） |
| 桌面浮窗 | 灵动岛胶囊（默认）+ 可切换的桌面浮窗模式 |

## 构建与运行

需要 Xcode（Swift 6 / macOS 26 SDK）：

```bash
cd GlassIsland
scripts/build-app.sh          # swift build -c release 并组装 build/GlassIsland.app
open build/GlassIsland.app
```

测试：

```bash
swift test                    # 53 个用例：提取 / 写回 / 状态机 / 选源 / 文件夹监听 / 勾选→撤销端到端 / 面板布局 / 点击固定
```

## 配置

首次启动会引导选择一篇 Markdown 笔记（只用这一篇）。配置保存在：

```
~/Library/Application Support/GlassIsland/config.json
```

```json
{
  "vault": "MyVault",
  "sourcePath": "/Users/you/Notes/MyVault/Inbox/Tasks.md",
  "noteFile": "Inbox/Tasks.md",
  "mode": "island"
}
```

- `vault`：Obsidian 笔记库名，用于生成 `obsidian://` 跳转链接
- `sourcePath`：笔记绝对路径（文件需已存在）
- `noteFile`：同一文件相对笔记库的路径
- `mode`：`island`（灵动岛，默认隐藏）或 `floating`（桌面浮窗，常驻）

应用自带一篇示例笔记（`~/Library/Application Support/GlassIsland/sample/Tasks.md`），首次体验可直接用；换成自己的笔记走菜单栏「选择任务笔记…」。改配置后从菜单栏重新加载，或重启应用。

## 使用

平时屏幕上**什么都不显示**（屏幕顶边有一条隐形的感应区）：

| 操作 | 方式 |
| --- | --- |
| 唤出灵动岛 | 鼠标移到**屏幕顶边中央**（菜单栏下缘附近），玻璃胶囊浮现；隐藏时屏幕上无任何可见元素 |
| 固定显示 | **在面板上点一下**——除按钮（↗、…、刷新、选项行、撤销）、任务完成圆圈和任务里的链接以外，任何位置都可以：展开并固定，移开鼠标、点击其他任何地方都不会消失。面板会接住这次点击，不会碰到面板后面的内容。**固定后标题旁会出现一个小图钉**（只是状态显示，不是按钮）：纯悬停展开和固定后的面板长得一模一样，没有它就看不出这一下点没点生效 |
| 消失 | **再在面板上点一下**；或按 `Esc`（先收选项区，再收面板） |
| 临时查看 | 不点击、纯悬停展开时，移开鼠标自动收回；只唤出胶囊而没有碰到它（例如鼠标一直顶进刘海）时，离开顶边感应区约 1.5 秒后胶囊自行收起 |
| 完成任务 | 点击任务左侧圆圈；底部「撤销」恢复最近一次 |
| 打开笔记 / 双链 | 点击标题旁 ↗ 图标或任务里的链接（仅允许 http/https/obsidian 且属于当前 vault）。当前是示例笔记时，点 ↗ 会直接弹出真实笔记库的选择框，一步切换 |
| 选项 | 标题旁 `…` 或**右键胶囊/标题**：立即刷新 / 在 Obsidian 中打开 / 从 Obsidian 选择当前笔记 / 选择文件夹 / 切换模式 / 选择单篇笔记 / 退出。（菜单栏 ☑ 图标可能被刘海挤掉，以上入口为完整替代） |
| 桌面浮窗模式 | `…` 或菜单栏切换；浮窗可拖动、可选置顶，位置自动记忆，常驻显示 |
| 选择任务源 | 三选一：**从 Obsidian 选择当前笔记**（直接读取 Obsidian 自己保存的布局，通常一键生效，全程不需要任何系统授权；读不到时才退回「切到 Obsidian 打开目标笔记 → 回面板点完成」，再不行弹出库内选择框）、**选择文件夹**（监控其中全部 .md 含子文件夹，勾选写回各自所属文件；文件夹在已注册的笔记库内时自动归属该库）、**选择单篇笔记…**（笔记在已注册的笔记库内时自动填好库名与相对路径，无需再手动填写） |
| 刷新 | 面板右下角或菜单栏（单篇：文件/目录监视 + 2s 轮询兜底，兼容 Obsidian 原子保存；文件夹：每 2s 比对全部笔记的大小/修改时间，子文件夹改动同样生效，`.obsidian` 与附件变化不触发重载） |

胶囊状态：`☑ N` 显示未完成任务数；`…` 表示尚未选择笔记。显示期间窗口层级为 statusBar（系统最上层）；完全隐藏时无任何可见元素。

### 交互架构说明（重要）

面板内容为**全量 AppKit**（原生按钮/文本/滚动），SwiftUI 仅渲染**不可交互**的玻璃背景（胶囊↔面板 Liquid Glass morph）。此前交互控件放在 SwiftUI 玻璃层内时，坐标上报与手势派发在多处不可靠（详见 git 历史），最终架构中 AppKit 控件的 hitTest/事件是系统标准行为。窗口根图层带一层 1% 的黑色底色（肉眼不可见）：系统按像素判定这类窗口的点击，液态玻璃不算在内，没有这层底色时面板上只有文字和图标接得到点击，其余位置会点穿到后面的窗口。所有点击/动作/写回记录在 `~/Library/Application Support/GlassIsland/diag.log`（含落在灵动岛范围内、却到达了其他应用的点击坐标），可用于功能完整性审计。

## 隐私

无网络访问、无遥测、无监听端口，也不需要任何系统授权（自动化 / 辅助功能 / 屏幕录制）：Obsidian 的当前笔记直接从它自己落盘的 `<笔记库>/.obsidian/workspace.json` 读取。仅读写你在配置里指定的任务源；配置与窗口状态存于本机 `~/Library/Application Support/GlassIsland/`。

## 许可

本项目跟随上游项目交付，第三方组件见 [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md)（markdown-it MIT、Parisienne 字体 OFL 1.1）。
