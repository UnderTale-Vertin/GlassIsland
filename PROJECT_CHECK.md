# GlassIsland 项目检查手册（交接文档）

> 供新一轮会话/检查者使用。本文是项目当前状态的唯一权威快照：路径、架构、功能清单、检查方向、已知坑与审计手段。

## 项目身份

- **项目根**：本机克隆目录下的 `GlassIsland/`（git clone 本仓库即可，路径以实际克隆位置为准）
- **GitHub**：`UnderTale-Vertin/GlassIsland`（main 分支）
- **来源**：[Wang060919/ObsidianGlassTasks](https://github.com/Wang060919/ObsidianGlassTasks) 的 macOS 移植（灵动岛形态），引用与第三方许可见 `README.md` 顶部与 `THIRD-PARTY-NOTICES.md`
- **平台**：macOS 26（Liquid Glass），Swift 6.3 / SDK 26.5，SPM 工程，零第三方 Swift 依赖（markdown-it 走 JavaScriptCore）
- **运行方式**：`scripts/build-app.sh` → `build/GlassIsland.app`；当前用户本机正在运行

## 文件地图

| 文件 | 职责 |
| --- | --- |
| `Package.swift` | SPM：executable `GlassIsland` + 测试 target，macOS 14+ |
| `Sources/GlassIsland/main.swift` | 入口：`.accessory`（无 Dock 图标） |
| `AppDelegate.swift` | 菜单栏 ☑、三种选源流程（Obsidian 当前笔记 / 库内兜底面板 / 文件夹 / 单篇；选到的路径自动归属已注册笔记库）、模式切换、诊断门控 `GLASSISLAND_DIAG=1/2` |
| `IslandController.swift` | **窗口层**：IslandPanel(statusBar 级)、顶边隐形热点条(400×6)、FlippedContainerView 根视图（**根图层带 1% 黑色底色：系统按像素判定 layer-backed 窗口的点击，全透明图层会让点击穿透**，见 E19）、标题点击区 ToggleZoneView（展开态覆盖标题 + 胶囊足迹 x 12–222，悬浮提示随固定状态变化）、refit 布局（**窗口高度跟随 `model.contentHeight`，由 `panelContent.onHeightChanged` 上报，且不超过屏幕可用高度**）、点击审计（面板收到的点击 + **落到其他应用且位置在灵动岛范围内的点击**，附该坐标上的最上层窗口）、诊断日志（热点条/面板悬停进出、show/hide 及窗口 frame、pinned 变化、面板成为/失去键盘焦点）；XCTest 下不把面板真正显示到屏幕上 |
| `GlassBackground.swift` | SwiftUI **纯视觉**玻璃背景：capsule↔panel morph（glassEffectID），`hitTest=nil` 不可交互；旧系统回退 ultraThinMaterial |
| `PanelContentView.swift` | **全量 AppKit 面板内容**：头部(Inbox 花体/计数/**固定状态图钉**/↗/…)、内联选项区、任务列表(NSScrollView，文档为 flipped 容器、重建保留滚动位置)、圆圈勾选、撤销、状态栏、刷新、Esc 处理、高度回调；所有可点控件接受首次点击（acceptsFirstMouse + hitTest 归属自身）；**点击固定面**：`PanelContentView.hitTest` 把非控件位置全部收回自身（`PanelControl` 标记协议区分控件），`mouseDown` 消费点击并切换固定 |
| `InlineText.swift` | markdown-it 行内 HTML → NSAttributedString（a/strong/em/code/s/br + 实体解码） |
| `TaskStore.swift` | 数据协调：读取/提取/勾选写回/撤销/通知；文件夹源聚合（TaskItem.filePath 按文件写回）；示例笔记引导切换；文件夹源「在 Obsidian 中打开」= 打开笔记库本身 |
| `TaskWriter.swift` | **原版 Action.ps1 语义**：原位单字节翻转 `[ ]`↔`[x]`，保 BOM/CRLF；行漂移找唯一同名行、重名/状态不符拒写 |
| `MarkdownBridge.swift` | JavaScriptCore 跑 `Resources/vendor/markdown-it.min.js` + `tasks.js`（原仓库 tasks.mjs 适配），提取与 Windows 版逐字节同语义 |
| `NoteWatcher.swift` | 单篇：目录级 DispatchSource（防原子保存孤儿 fd）+ 按路径重开 + 2s stat 轮询 + 自写回静默；**文件夹：每 2s 比对全部笔记(含子文件夹)的 size/mtime 签名**，`.obsidian`/附件变化不触发 |
| `ObsidianSupport.swift` | 零权限：obsidian.json vault 注册表、`vault(containing:)`（路径→所属笔记库，最深根优先）、`activeNote()` 读 `<vault>/.obsidian/workspace.json` 的 `active` 叶子（兜底 lastOpenFiles）取当前笔记；`activateObsidian` |
| `OpenLink.swift` | 链接校验（Action.ps1 open 语义）：仅 http/https/obsidian://open 且 vault 匹配、无多余参数；validate 纯函数可测；`openVault` 供文件夹源打开笔记库 |
| `Config.swift` | `~/Library/Application Support/GlassIsland/config.json`；**decodeIfPresent 逐字段容错**（缺键不炸） |
| `DiagLog.swift` | 始终开启的审计日志 → `~/Library/Application Support/GlassIsland/diag.log`；XCTest 进程内静默（测试流量不进真实日志） |
| `Res.swift` | 资源定位：兼容 SPM 开发布局与组装后的 .app（Bundle.main/module 双查），注册 Parisienne 花体字体 |
| `IslandModel.swift` | 交互状态机（visible/expanded/pinned/showOptions/mode），**有单元测试锁定**；`hotspotExited`：鼠标离开热点条却没展开/没固定时，胶囊延迟 1.5s 收起 |
| `Tests/GlassIslandTests/` | 53 条：Extraction(5) / WriteBack(10) / IslandModel(6：含离开热点条收起胶囊) / ObsidianSupport(5：注册表、路径归属、workspace.json 解析×3) / FolderSource(3) / FolderWatcher(2：子目录原子保存触发、.obsidian 与附件不触发) / Regression(Config 2 + OpenLink 4 + InlineHTML 4 + FolderNoteFile 1) / FirstClick(1) / TaskStoreToggle(2：勾选→刷新→撤销端到端、状态不符拒写) / PanelLayout(3：窗口高度跟随内容、胶囊中心可点击固定、根图层不完全透明) / PanelBodyClick(5：非控件位置归面板、点面板固定再点消失、任务文字里的链接不算面板、固定后头部出现图钉、标题提示语随状态变化) |
| `scripts/build-app.sh` | release 构建 + 组装 .app（含资源、ad-hoc 签名） |
| `AGENT_TASK.md` | 工作日志（gitignore，不入库）；`README.md` 用户文档 |

## 用户需求 → 实现对账

1. **macOS 适配 + 灵动岛形态**：顶部胶囊、悬停展开、显示时 statusBar 最上层、隐藏时零可见元素 ✅
2. **点击固定 / 再点消失**：点面板任意位置（胶囊也在内）一下固定，再点一下消失；**只有按钮、完成圆圈、任务内链接不算点击面**（用户 2026-12-03 明确定义，取代 11-01 的「仅标题区」规则——那版导致点面板没反应、面板收回后误点身后内容）；点击由面板消费，不会落到面板后面的窗口（根图层带 1% 底色，整块面板都接得住点击，见 E19）；**固定后标题旁显示图钉**（纯状态显示，见 E16） ✅
3. **点击任务笔记直接进 Obsidian 选择笔记或文件夹**：「从 Obsidian 选择当前笔记」零权限一键生效（读 workspace.json；读不到才激活 Obsidian 走两步，再兜底库内选择框）；「选择文件夹」聚合监控含子文件夹；所有选源路径自动归属已注册笔记库 ✅
4. **数据语义与 Windows 版一致**：提取/写回/撤销/双链/自动同步（44 测试，含 TaskStore 勾选→刷新→撤销端到端）✅

## 检查方向

### A. 自动化检查（先跑）

```bash
cd <项目根>
swift build            # 零 error 零 warning
swift test             # 53/53 全绿
pgrep -lf "MacOS/GlassIsland"          # 恰 1 个实例
tail -3 ~/Library/Application\ Support/GlassIsland/diag.log   # launch build= 行
```

### B. 交互验收（10 步，每步有日志对账）

| # | 操作 | 预期 | diag.log 证据 |
| --- | --- | --- | --- |
| 1 | 悬停屏幕顶边中央 | 胶囊浮现 | `hotspot enter` → `show frame={…, 90, 34}` |
| 2 | 点胶囊（或展开后点面板任意非控件位置） | 展开并固定；**标题旁出现图钉** | `hover capsule true` / `hover panel true` → `raw click {x, y} key=… active=…` → `panel click (title|body) … pinned=false` → `pinned=true` |
| 3 | 移开鼠标 | 保持不消失 | `hover panel false` 之后**没有** `hide` |
| 4 | 再点面板任意非控件位置 | 完全消失（图钉一并消失）；再悬停点一下恢复 | `raw click …` → `panel click (title|body) … pinned=true`（日志记录的是点击前的状态）→ `pinned=false` → `hide` |
| 5 | 点 `…` | 内联选项区展开（**悬停唤出后第一次点就生效**，不需点两下） | `icon 选项` |
| 6 | 「从 Obsidian 选择当前笔记」 | Obsidian 当前打开的笔记直接成为任务源（不切走、无授权弹窗）；面板提示「任务源已设为 …」 | `obsidian pick → … (workspace.json)` |
| 7 | （仅当 Obsidian 无布局可读时）切到 Obsidian 打开笔记→点「完成」 | 自动配好 vault/路径；仍读不到则弹库内面板 | `obsidian pick → … (after activate)`；兜底 `vault panel pick → …` |
| 8 | 点任务圆圈 | Obsidian 中该行变 `[x]`，行从列表消失 | `circle click` + `toggle → …` + `toggle OK …` |
| 9 | 点「撤销」 | `[ ]` 还原 | `label 撤销` + `undo OK …` |
| 10 | 右键标题 | 选项区展开 | `toggleZone`（与左键同串，日志不可区分；右键代码路径 `rightMouseDown` 已确认存在） |

### C. 数据安全检查（重点）

- 勾选只翻转 1 字节：`od -c` 对比前后（WriteBackTests 已锁定 10 条：BOM/CRLF 保留、行漂移、重名拒写、状态不符拒写、非任务行拒写、缺文件报错）
- 只读写配置指定的源；文件夹模式跳过 `.` 隐藏目录（.obsidian 不误报）
- 链接白名单：javascript:/ftp:/外库 obsidian 链接全部拒绝（OpenLinkTests）
- 无网络/遥测/端口监听

### D. 边界与健壮性

- 配置文件缺键/损坏 → 不炸，逐字段回退默认（RegressionTests.testMissingKeysFallBackToDefaults）
- 配置的路径启动时不存在（移动硬盘未挂载/笔记改名）→ 面板显示「找不到任务收件箱。」，文件回来后自动重连（store 始终 start）
- 笔记被 Obsidian 原子保存（temp+rename）→ 2s 内仍能刷新（目录监视）
- 文件夹源：子文件夹里的笔记改动 → 2s 内刷新（FolderWatcherTests）；`.obsidian/workspace.json` 频繁写入不触发重载
- 菜单栏 ☑ 可能被刘海挤掉 → `…` 与右键为完整替代入口

### E. 已知坑清单（历史教训，检查时重点盯）

1. **三层翻转坐标系**：root(已 FlippedContainerView)/PanelContentView/TaskRowView 均 isFlipped；任何新增 NSView 必须确认坐标系
2. **NSHostingView 不做 hitTest 包含预检**：子视图 hitTest 必须 `bounds.contains(convert(...))` 自查（ToggleZoneView 现已正确）
3. **SwiftUI 玻璃层内交互控件不可靠**：手势被吞/坐标错位——新增交互一律走 AppKit，SwiftUI 只做视觉
4. **SwiftUI Menu / NSMenu.popUp 在非激活面板弹不出**：一切菜单用内联选项区
5. **合成 Codable 不吃默认值**：Config 新字段必须 decodeIfPresent
6. **假重启**：必须 `pkill -9` + 确认 pgrep 为空再 `open`；新构建验证看 diag.log `launch build=` 行
7. **NSTextField.action 属性遮蔽**：子类闭包回调命名用 onTap（ClickableLabel）
8. **非激活面板吞首次点击**（2026-12-02 实锤：日志里 7 次「同位置点两下才生效」）：灵动岛由悬停唤出，面板不是 key window；NSView/NSImageView/NSTextView 默认 `acceptsFirstMouse == false`，第一次点击只让面板获得焦点。新增可点控件必须 `acceptsFirstMouse → true`；带装饰子视图（图片/标签）的控件还要 `hitTest` 返回自身，否则命中落在子视图上仍被吞。FirstClickTests 锁定
9. **NSScrollView 文档视图必须 flipped**：NSStackView 不是 flipped，直接当 documentView 时原点在左下、长列表初始停在底部；现用 `FlippedContainerView` 作文档（`listDocument`），重建行后用 `NSClipView.scroll(to:)` 恢复距顶偏移
10. **读 Obsidian 状态不要用 AppleScript**：ad-hoc 签名的 .app 每次重建签名都变，自动化授权（TCC）随之失效，且 Info.plist 无 NSAppleEventsUsageDescription 时系统直接回 -1743 连弹窗都没有。当前笔记一律读 `<vault>/.obsidian/workspace.json`（`active` = 叶子 id → `state.state.file`；兜底 `lastOpenFiles` 里最新的 .md）
11. **NSOpenPanel 选到的路径要重新归属笔记库**：不能沿用 config 里旧的 vault（会把示例库名「GlassIsland 示例」带进文件夹模式），也不能默认取笔记的父文件夹当 vault；统一走 `ObsidianSupport.vault(containing:)`（注册表最长前缀匹配），匹配不到才用文件夹名
12. **多行提示高度**：frame 布局下 `sizeToFit()` 只给单行高度，按宽度折行要用 `cell.cellSize(forBounds:)`
13. **面板高度靠回调上报，必须接线**（2026-12-03 实锤：11-01 重写「彻底移除几何上报」时把 `panelContent.onHeightChanged` 的赋值一起删了，此后一个月面板恒为模型默认 320pt——内容矮则底部留白，内容高则选项区/列表/状态栏被截在窗口外；单测全绿却没人发现）。改动内容层或控制器初始化顺序后，跑 PanelLayoutTests；从 diag.log 反推：展开态标题栏按钮的点击 y ≈ 窗口高度 − 32
14. **收起时不要延迟改窗口尺寸**：收起与隐藏是同一步发生的，延迟改尺寸唯一的可见效果是「取消固定后立刻回到顶边 → 大面板闪一下」。另：`pkill -9` 后立刻 `open` 可能报 LaunchServices -600（瞬时状态未刷新），等 1 秒重试即可
15. **交互规则以用户最新表述为准，但要写清「点击面」**：11-01 的「只有标题区响应点击」在 12-03 被用户推翻（点面板没反应 → 面板收回 → 误点身后内容）。现在的实现是「默认归面板、控件例外」：`PanelContentView.hitTest` 把所有非 `PanelControl` 的命中收回自身，新增控件若自带动作必须遵守 `PanelControl`，否则它的点击会被当成固定/消失。任务文字里的非链接点击由 `LinkTextView.mouseDown` 沿响应链上抛；不能对链接调用 `mouseDown` 做单测（TextKit 会阻塞等待 mouseUp），只测 `link(at:)`
16. **点击切换的状态必须看得见**：固定的面板和悬停展开的面板一模一样，看不出这一下点没点生效（现为标题旁图钉 + 标题提示语）。注意：12-03 我一度把它当成「固定不了」的根因，这是错的——真正的根因是 E19（玻璃区域点击穿透）。教训：**日志只记录「到达了的事件」，看不到「没到达的」**；用户说点到后面时，先补「落到别处的点击」的记录（全局鼠标监听），不要从已有日志推断
17. **胶囊会残留**：`HotspotView` 原先只处理 `mouseEntered`，鼠标从感应条向上顶进刘海（没碰到胶囊）时没有任何收起逻辑，胶囊一直留到下次悬停（实测：鼠标在 600pt 外，胶囊仍显示 25s+）。现 `hotspotExited` 在未展开、未固定时延迟 1.5s 收起（留出回到胶囊上的时间）
18. **替身窗口回答不了真实应用的问题**：用相同属性另写的探针面板在全屏空间里根本不进屏幕（窗口列表里没有它），收不到任何事件；XCTest 里走点击流程还会把面板真的显示到屏幕上一瞬（现由 `IslandController.showsWindows` 拦住）。可行的做法是**对真实应用做受控合成输入**：先确认鼠标静止数秒且远离灵动岛、选「丢了也无害」的落点（用辅助功能接口查该坐标后面是不是静态文字）、每次只发一两个事件、结束后把光标放回原位并让灵动岛恢复隐藏；配合全局监听日志逐次对照
19. **layer-backed 窗口按像素判定点击**（2026-12-03 实锤，本轮真正的根因）：WindowServer 对 layer-backed 窗口做点击命中时看的是窗口自己的像素，Liquid Glass 由系统单独合成、不算在内。根图层 `backgroundColor = .clear` 时，面板上**只有文字和图标能接到点击**，玻璃空白处的点击全部落到后面的窗口——日志对照 16 次点击无一例外（落在「Inbox」字样、计数、图钉上的都到达；落在字间空隙和空白玻璃上的都被别的应用收走）。AppKit 层的 `hitTest`/`acceptsFirstMouse` 单测全部通过，因为事件根本没进应用。修复：根图层给 1% 黑色底色（`NSColor.black.withAlphaComponent(0.01)`，肉眼不可见），PanelLayoutTests 锁定；任何新的透明窗口/浮层都要有非零透明度的底

### F. 遗留事项

- GitHub 仓库 `UnderTale-Vertin/GlassIsland` 自 2026-11-04 起为 **PUBLIC**（`gh repo view` 实证）；本机 git 历史的旧提交里仍含本机用户名路径，是否改写历史由用户定夺
- 2026-12-02～12-03 的修复已于 2026-12-03 按用户指示提交并推送（用户原话「提交到github上，作为之前的修改」）；此后的改动是否提交/推送仍须用户明确要求
- 开机自启（SMAppService）未做（计划内可选项，用户未点头）；.app 目前跑在开发目录 `build/` 下，未安装到 /Applications
- 玻璃 morph 视觉手感与原生控件外观（AppKit 化的代价）待用户最终认可
- 交互手感类修复（首次点击、滚动位置、提示两行）只能由用户肉眼验收；agent 侧只有单测 + 无窗口探针背书

## 检查记录

### 2026-11-04（A→F 全面检查）

- **A ✅**：独立 scratch 干净构建 0 warning 0 error；`swift test` 36/36；单实例；launch 行齐全
- **B ⚠️**：第 2/4/5/6 步有日志证据（11/11/13/3 次）；第 7/8/9 步 **0 证据**（`obsidian pick`/`circle click`/`toggle OK`/`undo OK` 等语句源码存在，但日志 356 行内从未出现，交互全部集中在 11-01 当天）；已升级至 F 节
- **C ✅**：Swift/JS 双侧无网络与遥测 API；OpenLink 白名单 http/https/obsidian + vault 匹配；写回 10 条测试锁定
- **D ✅**：Config `decodeIfPresent` ×7；NoteWatcher dir/file 双 DispatchSource + 轮询；刘海替代入口在
- **E ✅**：7 坑代码侧全部落实（isFlipped ×3 / ToggleZone 预检 / 玻璃层不可交互 / 无 popUp / decodeIfPresent / 假重启 / onTap）；坑 6 本次踩中变体——运行实例原为 11-01 07:25:33 构建，落后 HEAD 收尾提交
- **部署修正**：`pkill -9` + `scripts/build-app.sh`（release 零警告）+ 重开，新实例 `launch build=11-04 02:33:41 mode=island` 实证，HEAD（bd0c33b）已部署运行
- 仓库可见性 `gh` 实证：PRIVATE，与本文一致
- **10 步验收缺口（2026-11-04 检查实证）**：第 7/8/9 步（选源完成/勾选写回/撤销）在日志期内 **0 次真实执行**——核心数据路径目前仅单元测试背书，无端到端实测；第 1/3 步依赖人工观察（面板收起无日志）；第 10 步与左键共用日志串不可区分。待用户按 B 表补走 7→8→9 并对账 diag.log

### 2026-12-02（用户报告「各种问题」→ 全量修复）

起点：运行实例仍为 11-04 构建；diag.log 实证用户 3 次尝试接入真实笔记均失败（2 次 -1743），config 始终停在示例笔记。基线 `swift build`/`swift test` 36/36 通过，说明问题全部落在测试未覆盖处。

- **选源必然失败（已修）**：旧实现靠 AppleScript 读 Obsidian 窗口标题，需自动化授权；ad-hoc 签名每次重建都让授权失效，且无 NSAppleEventsUsageDescription 时系统直接回 -1743。改为读 `<vault>/.obsidian/workspace.json`，零权限；本机实测可直接解析出 Obsidian 当前打开的笔记
- **首次点击被吞（已修）**：日志实证 7 次「同位置点两下才生效」（14 次 `icon 选项` 里一半是补点）。原因：悬停唤出的面板不是 key window，控件默认不接受首次点击
- **vault 归属错误（已修）**：选笔记默认 vault=父文件夹；选文件夹沿用旧 vault（示例库名被带进文件夹模式），导致双链与「在 Obsidian 中打开」全坏
- **文件夹模式（已修）**：「在 Obsidian 中打开」原先打开 `file=<文件夹名>`，Obsidian 会新建垃圾笔记 → 改为打开笔记库本身；子文件夹笔记改动原先永不刷新 → 按笔记签名轮询
- **面板细节（已修）**：提示超过一行被截断；任务列表滚动文档非翻转（长列表初始停底部、重建丢位置）；菜单栏残留已否决的「固定展开」项；配置路径启动时不存在则永不重试；「需要授权…」误导文案
- **A ✅**：release 构建零警告；`swift test` 44/44（新增 ObsidianSupport×5 / FolderWatcher×2 / FirstClick×1 / TaskStoreToggle×2 / vaultURL×1，移除已废弃的窗口标题解析×2）
- **B ⚠️**：第 8/9 步新增 TaskStoreToggleTests 端到端背书（勾选→刷新→撤销、状态不符拒写）；第 5/6 步有 FirstClickTests 与本机真实状态探针背书；**手感类（5/6/滚动/两行提示）仍待用户肉眼验收**
- **部署**：`pkill -9` → `scripts/build-app.sh` → `open`，新实例 launch 行实证；测试进程不再写真实 diag.log
- **未动**：git 工作区有未提交改动（用户未要求提交）；未安装到 /Applications；未加开机自启

### 2026-12-03（用户：「感觉这个固定的有点问题」）

- **定位**：新构建的日志显示首次点击已全部生效（无「点两下」），固定/取消也按预期发生；但点击坐标反推出**展开后的窗口恒为 320pt**——标题栏按钮的点击 y 全部落在 281–293。核实 `panelContent.onHeightChanged` 从未赋值（见 E13）。空状态只需 252pt（底部空 80pt），打开选项区需 480pt+（底部被截）。
- **修复**：接线高度回调并限制不超过屏幕高度；展开态固定区从 150pt 扩到 210pt（覆盖胶囊中心——此前鼠标停在胶囊正中直接点不生效）；去掉收起后的 0.55s 延迟（见 E14）
- **验证**：`swift test` 46/46（PanelLayoutTests 两条；把修复临时拿掉后两条均失败，测试有效）；release 零警告；已部署 `launch build=12-03 04:29:11`
- **待用户确认**：这是否就是其所说的「固定」问题；面板高度的实际观感仍需肉眼验收

### 2026-12-03（续：用户定义固定规则）

用户原话：「点击这个面板不要操作面板后面的东西啊……我要点一下是固定然后再点一下就是消失，然后这个点击区域不是上面的按钮和任务完成与否的按钮」。

- **实现**：点击面 = 整个面板（含胶囊），仅按钮、完成圆圈、任务内链接除外；点击由面板消费（见 E15）。`IslandModel.toggleZoneClicked` 更名 `panelClicked`
- **代价**：任务文字不再能拖选（非链接点击上抛为固定/消失）；非控件上的悬浮提示预计不再出现（命中归面板，未实测）
- **验证**：`swift test` 49/49（PanelBodyClickTests 三条，反向验证：去掉处理后两条失败）；release 零警告；已部署 `launch build=12-03 05:06:17`
- **待用户验收**：点面板固定、再点消失的实际手感；是否还会「点到面板后面的东西」

### 2026-12-03（续二：用户「固定不了啊，后面有东西还是会点击后面的东西」）

- **第一轮判断是错的**：旧日志里 6 次点击都到达并正确切换，于是推断「事件层面没问题，是固定后画面没变化」。实际是旧日志只记录到达灵动岛的点击，**落到后面窗口的点击完全不可见**。已补：标题旁固定图钉（纯状态显示）+ 标题提示语随状态变化（这两项保留，但不是根因）
- **诊断补强**（`IslandController`）：`hotspot enter/exit`、`hover capsule/panel true/false`、`show frame=…`/`hide`、`pinned=…`、`panel became key`/`panel lost key`；`raw click` 追加 `key=`/`active=`；新增全局鼠标监听，记录**落到其他应用且位置在灵动岛范围内**的点击及其坐标上的最上层窗口（仅坐标，鼠标监听不需要权限）
- **定位**：新日志抓到 18:19 用户在全屏 ZCode 空间的 14 次点击——12 次落在窗口范围内却被别的应用收走，仅 2 次到达；到达的两次恰好一个在计数字母上、一个在图钉图标上，早上 6 次全在「Inbox」字样上，丢失的全在字间空隙和玻璃空白处。随后对真实应用做受控合成点击复现（展开面板上方空白、下方空白、裸胶囊：修复前全部丢失，窗口列表里灵动岛却排在该坐标第一位）。层级（25→3）、标题栏带、事件拦截器逐一排除后确认：**WindowServer 按像素判定 layer-backed 窗口的点击，玻璃不算，根图层全透明则只有文字图标可点**（见 E19）
- **修复**：根图层 1% 黑色底色；另修胶囊残留（`hotspotExited` 1.5s 收起，见 E17）
- **验证**：修复后同样的三组合成点击全部到达（`panel click (title)` / `panel click (body)`，固定→消失各一次）；`swift test` 53/53（新增 IslandModel 1 + PanelBodyClick 2 + PanelLayout 1，反向验证均有效）；release 零警告；已部署 `launch build=12-03 18:58:10`
- **待用户验收**：在全屏应用（ZCode/Grok Bot/Chrome）和普通窗口上，点面板任意位置固定、再点消失；图钉观感；1.5s 胶囊收起是否影响唤出习惯
