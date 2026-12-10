# ARCHITECTURE — 原版推断与复刻设计

## 1. 原版架构（静态推断，标注证据强度）

```
UIApplicationMain (LC_MAIN entryoff)
 └─ AppDelegate                     [已确认: 24 方法]
     ├─ window / windowHostingController / drawWindow / drawView
     ├─ menuRootViewController      → AXHUDMenuRootViewController
     ├─ commitMenuWindowGeometry / flushMenuWindowForDisplay
     └─ requestHUDTermination
 └─ SceneDelegate (ZeqcgKhNvh)      [已确认: 9 方法, Info.plist 同名]
     └─ scene:willConnectToSession:options:
 └─ NormalAppDelegate               [已确认: 5 方法, 兼容普通 App 路径]

宿主窗口层
 ├─ omfhghy34  (UIWindow, _isSecure/_isSystemWindow/_ignoresHitTest)
 ├─ mjh763hgxc (UIWindow, HUD 交互画布 + 合成触摸 + 几何过渡)
 └─ Qm7Vx2Lp9R (视图容器, 95 方法面板的宿主)

菜单层
 ├─ BYG6trFgTr5X  (95 方法): 页签/卡片/开关/滑条/公告/到期标签
 ├─ AXGradientButton / AXGradientTintView
 └─ AXHUDMenuRootViewController

渲染层
 ├─ AXHUDCoreAnimationRenderer (29 方法: line/rect/circle/arc/text/image)
 ├─ AXHUDReusableLayerPool
 └─ gdr2sae1a (Metal/MTKView, hero/skill 纹理, 方向同步)

授权/网络层
 ├─ probe  → https://<host>/api/v1/client/probe?app_key=..&nonce=..
 ├─ notice → https://<host>:<port>/api/v1/client/notice?nonce=..
 ├─ AXNET-V1 / AXUI-V1 / KVREQ-V3 / KVRESP-V1 / KVLAUNCH-V1
 └─ Security.framework: RSA-2048 验签/加密, ECDSA P-256 设备签名, PBKDF2

能力层
 ├─ libgrabkernel2 → api.appledb.dev → BuildManifest → kernelcache/sptm/txm
 ├─ libpartial     → HTTP Range + ZIP64
 ├─ XPF            → kernelSymbol/kernelGadget/kernelStruct + xpf_find_*
 ├─ Qv8Kp2ZmR5     → 异常端口线程 + 远程函数调用 (52 方法)
 └─ IOHID/BackBoard → 触摸注入

反检测层
 ├─ AXZQBundleEnumerator (目录枚举伪装)
 ├─ AXZQFakeServer / AXZQURLProtocol (请求拦截/伪造响应)
 └─ RootHide 识别串 + isCaptured 遮挡
```

**推断的启动链**（`[运行时未验证]`，依据方法名与 Info.plist）：

```
main → AppDelegate.didFinishLaunching
  → 建 UIWindow(windowScene) → 建 HUD 画布窗口
  → 加载菜单根 VC → 读主题/公告缓存
  → 发起 probe（带 nonce/app_key/设备签名）
  → 根据响应决定：公告卡 / 更新提示 / 菜单可用态
  → 进入 HUD 帧循环（CADisplayLink 或 MTKView）
```

## 2. 复刻架构（净室）

分层，依赖单向向下。`AXApp` 依赖 UI/HUD/服务层；服务层只依赖 `AXCore`。
内核/HID 能力层未实现，边界见 `PROJECT.md`。

```
┌──────────────────────────────────────────────────────────┐
│ App 层        AXAppDelegate / AXSceneDelegate /           │
│               AXBootCoordinator / AXHUDHostWindow         │
├──────────────────────────────────────────────────────────┤
│ UI 层         AXMenuViewController / AXMenuModel /        │
│               AXNoticeCardView                            │
├──────────────────────────────────────────────────────────┤
│ HUD 层        AXHUDViewController / AXHUDRenderer /       │
│               AXHUDLayerPool / AXHUDGeometry /            │
│               AXHUDTouchRouter                            │
├──────────────────────────────────────────────────────────┤
│ 服务层        AXLicenseClient / AXNoticeClient /          │
│               AXKVEnvelope / AXSignatureVerifier /        │
│               AXHTTPTransport / AXDER                     │
├──────────────────────────────────────────────────────────┤
│ 模型层        AXProtocolConfig / AXLicenseStatus /        │
│               AXProbePayload / AXNotice /                 │
│               AXMenuTabDescriptor                         │
├──────────────────────────────────────────────────────────┤
│ 能力层        未实现：kernel / remote call / HID / capture│
├──────────────────────────────────────────────────────────┤
│ 支撑层        AXStore(UserDefaults) / AXClock / AXErrors  │
└──────────────────────────────────────────────────────────┘
```

### 2.1 关键接口

```swift
public protocol AXHTTPTransporting {
    func get(
        url: URL,
        headers: [String: String],
        requestTimeout: TimeInterval,
        resourceTimeout: TimeInterval
    ) async throws -> AXHTTPResponse
}

public protocol AXClock {
    func now() -> Date
}
```

具体类型：`AXProtocolConfig`（host/port/scheme/appKey/超时/长度上限）、
`AXLicenseClient.probe()`、`AXNoticeClient.fetch()`、`AXKVEnvelope`、
`AXSignatureVerifier`。测试用 `MockTransport` 实现 `AXHTTPTransporting`。

内核/HID 没有可交付的实现，因此不定义“看起来能用”的协议占位；需要时按
`PROJECT.md` 的边界新增独立 target，并标注 `[运行时未验证]`。

### 2.2 授权状态机

```
idle
  → probing                     (probe 请求发出)
  → ready                       (status 0 + ready=true)
  → denied(reason)              (status 100)
  → unavailable(reason)         (status 60/65)
denied/unavailable --(retry)--> probing
```

`AXBootCoordinator` 在 `ready` 后拉一次 notice；失败时读
`ax.notice.payload` 缓存。原版失败后的退出/降级策略 `[运行时未验证]`，
复刻版选择“可重试横幅”，不伪造原版行为。

### 2.3 HUD 帧模型

```
每帧:
  renderer.beginFrame(bounds, scale)
    pool.beginFrame(time)                 // 回收上一帧图层
    draw commands: line/rect/circle/arc/text/image
    pool.finishFrame(time)                // 未使用图层置 hidden
  renderer.endFrame()
```

几何：`full`（全屏）与 `compact`（悬浮球锚点）两态，过渡用 generation 计数防抖
（对应原版 `hudGeometryTransitionGeneration` / `beginHUDGeometryTransition`）。

触摸：`hitTest` 只吃菜单区域；其余点透传。合成交互用 `pointerID` 生命周期管理
（对应 `STPendingTouchAction` / `beginHUDSyntheticInteractionForPointerID:`）。

### 2.4 网络层

- 传输：`URLSession` ephemeral；probe 3s 请求 / 4s 资源 / 4s 总超时；
  notice 4s 请求 / 5s 资源。
- 请求头：`Accept` / `Cache-Control: no-cache` / `X-App-Key` / `X-Version` /
  `X-Protocol-Version` / `User-Agent`。
- 响应：RSA-PSS-SHA256（`AXNET-V1` / `AXUI-V1` 前缀）；公钥解析兼容
  SPKI 与 PKCS#1（样本内嵌的是 270 B PKCS#1）。
- 缓存：notice payload + revision 落 `UserDefaults`；probe 只落状态码。
- 未实现：请求体 `X-Body-SHA256` 与 ECDSA 请求签名（原版 KV 通道使用；
  当前复刻版只发 GET probe/notice，没有请求体）。

### 2.5 Mock 服务端

`reimpl/tools/mockserver/server.py`（Python，stdlib）：实现 `probe` /
`notice` 两个端点与 `/admin/scenario`，支持 `ok`、`denied`、
`bad_signature`、`nonce_mismatch`、`stale`、`wrong_scope`、`slow`
七个剧本；测试密钥本地生成，启动时打印 SPKI base64。

## 3. 与操作者既有工程的关系

`../IOS内核提权`（VantaHUD）已具备：AX 同构 HUD 菜单、SpringBoard 注入、
lara/DarkSword 内核读写、`AXHIDTouchManager`。本项目**不修改该仓库**，
只在本工作区独立实现；接口形态与其 `KernelBridge` 对齐，便于后续替换实现。

## 4. 风险

| 风险 | 影响 | 缓解 |
| --- | --- | --- |
| 无 macOS | 不能本机编译 | CI 构建 + 语法级本地检查 |
| 内核能力设备受限 | P4 无法验收 | 能力门控 + 模拟器空实现 |
| 文案加密/远程 | 菜单文本不全 | 运行时抓取 + 可配置文案表 |
| arm64e PAC | 注入代码需签名返回地址 | 统一用 `retab`/编译器生成，不手写裸 `ret` |
