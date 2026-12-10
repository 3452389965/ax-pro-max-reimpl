# PROJECT — AX Pro Max 功能复刻

## 1. 项目目标

对 `AX Pro Max v1.6.0` 做行为级复刻，交付**可编译、可运行、可测试**的独立实现，
而不是分析报告。复刻对象是「可观察行为」：启动链、HUD 渲染与交互、菜单、授权协议、
远程配置、以及设备侧能力接入层。

## 2. 边界与前提（已定）

| 项 | 决定 | 原因 |
| --- | --- | --- |
| 代码来源 | 净室实现：只依据本机静态证据 + 运行时观测 | 不搬原二进制代码 |
| 目标平台 | iOS 16.5+，arm64/arm64e；HUD 层兼容模拟器 | 与原版最低系统对齐 |
| 构建方式 | Xcode 工程 + GitHub Actions 产出 unsigned IPA | 本机为 Windows，无 Xcode；沿用操作者既有 CI 路径 |
| 服务端 | 自建 Mock（同协议），不依赖 `spacex.xiaoyu.blog` | 外部服务不可控，且复刻目标是客户端行为 |
| 内核层 | 抽象为 `KernelBridge` 能力接口；真机实现按设备/系统分支 | A17 + iOS 18.1 上 kcall 受 SPTM 限制（操作者既有结论） |
| 游戏数据 | 不内置具体游戏偏移；以「数据源适配器」形式留接口 | 偏移随游戏版本变化，且本机无游戏样本 |

## 3. 复刻范围

### 必须复刻（MUST）

1. 启动链：`AppDelegate` / `SceneDelegate` → 窗口 → HUD 宿主 → 菜单根控制器
2. HUD 渲染引擎：图层池、帧命令、线/矩形/圆/弧/文本/图片原语、几何过渡
3. HUD 交互：命中测试、触摸透传、合成触摸、指针 ID 生命周期
4. 菜单 UI：页签、分组卡片、开关、滑条、主题、公告/更新日志卡片
5. 授权与网络：probe/notice、签名与验签、KV 信封、重试/超时/缓存
6. 配置与状态：授权态、主题、开关持久化、版本门控

### 应当复刻（SHOULD）

7. 环境检测与反截图：`isCaptured` 遮挡、越狱/RootHide 识别（作为「检测」而非「绕过」）
8. 内核符号解析（XPF 子集）+ kernelcache 获取（libgrabkernel2 等价）
9. 跨进程调用引擎（异常端口线程）—— 设备依赖，接口先行
10. HID 触摸注入（`IOHIDEventSystemClient` 路径）

### 可选复刻（OPTIONAL）

11. 保护壳形态：AX 段布局、`AXSLV001` 封条、`AXIMANF1` 清单、字符串加密
12. 视觉细节：Aurora 渐变层、动效曲线、图标资源

### 暂不复刻（NOT NOW）

- 服务端真实发卡/风控/结算逻辑（用 Mock 替代）
- `vphone` 相关 dylib（`SystemHook-vphone` / `libsigninfix` / `libcamfix`）—— 无样本
- 具体游戏的内存结构与 ESP 数据源 —— 需目标游戏与真机

### 无法确认（UNCONFIRMED）

- `__AXPAD`（16.5 MB）是否为加密载荷
- 菜单文案全集（加密/远程下发，需运行时抓取）
- KV 信封（`KVREQ-V3`/`KVRESP-V1`/`KVLAUNCH-V1`）的字段级格式
- 完整性自校验的触发时机与失败行为

## 4. 阶段与状态

| 阶段 | 内容 | 状态 |
| --- | --- | --- |
| P0 | 目标识别、结构分析、技术栈、模块划分、计划 | **完成**（本轮） |
| P1 | 协议层复刻：客户端 + Mock 服务端 + 单测 | **完成**（CI：Swift 31/31 + Python 23/23） |
| P2 | HUD 引擎复刻：渲染器 + 图层池 + 几何 + 触摸 | **完成（结构）**；像素待模拟器 |
| P3 | 菜单与主题复刻：页签/卡片/开关/滑条/公告 | **完成（结构）**；视觉待模拟器 |
| P4 | 设备侧：注入宿主、内核符号、HID 注入 | **BLOCKED**（iOS 18.1 未越狱） |
| P5 | 差分测试：原版 vs 复刻版同条件对照 | **进行中**（协议静态对齐 + 真机 probe/notice/交互已验证；原版对照仍缺） |
| P6 | 交付：源码、构建、测试报告、差异报告 | **完成（首版）**（run 48603951697，commit `dbc252f`；真机四项修复复验见 TEST_REPORT §7.6） |

## 5. 关键决策记录（ADR）

| 编号 | 决策 | 理由 |
| --- | --- | --- |
| ADR-001 | 先做协议层，不先做 UI | 协议可离线验证、可单测；UI 依赖运行时截图 |
| ADR-002 | HUD 引擎自研，不引入 ImGui | 原版是 CoreAnimation 图层树（`AXHUD*`），不是 ImGui；同族 KogPro 才是 ImGui |
| ADR-003 | 内核能力走接口 + 能力门控 | 不同设备/系统可用性差异大，硬编码会在不支持设备上崩 |
| ADR-004 | Mock 服务端与客户端同仓 | 便于差分测试与回归 |
| ADR-005 | 所有补丁/改盘先备份、回读自证 | 沿用操作者既有纪律 |

## 6. 已完成资产

- 解包与哈希：`analysis/extracted/`、`analysis/extracted_153/`
- 自写解析器：`analysis/tools/`（Mach-O / ObjC / CFString / CgBI）
- 结构化产物：`analysis/out/`（载入命令、类方法、字符串、版本差）
- 技术档案：`TARGET_PROFILE.md`
- 协议规格：`PROTOCOL.md`
- 算法记录：`ALGORITHMS.md`
- Python 参考实现 + Mock：`reimpl/axproto/`、`reimpl/tools/mockserver/`
- Swift 工程：`reimpl/Package.swift`、`reimpl/Sources/`、`reimpl/app/`
- 测试：`reimpl/pytests/`（23 项）、`reimpl/Tests/AXKitTests/`
- CI：`.github/workflows/ios.yml`
- 报告：`TEST_REPORT.md`、`DIFF_REPORT.md`、`reimpl/README.md`

## 7. 外部依赖与阻塞

| 项 | 状态 | 影响 |
| --- | --- | --- |
| macOS/Xcode | 无（Windows 主机） | 只能出源码 + CI 构建；本机不能编译 iOS |
| 越狱设备 | 无（操作者设备 iOS 18.1 未越狱） | P4 及内核/HID 运行时验证受阻 |
| 原版运行日志/截图 | 无 | 菜单文案与主题只能靠运行时抓取 |
| 授权服务 | 不可依赖 | 用 Mock 替代 |

## 8. 验收口径

「复刻完成」= 同时满足：

1. `xcodebuild`（CI）零错误产出 IPA；
2. 协议层单测覆盖 probe/notice/验签/重放/超时；
3. HUD 在模拟器渲染出与截图一致的布局（像素级对比阈值 ≤ 2%）；
4. 真机上菜单可开合、触摸可透传、开关可持久化；
5. 差分测试用例通过率 ≥ 90%，未通过项有归因记录。
