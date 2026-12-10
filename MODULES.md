# MODULES — 模块划分与验收

状态：`TODO` / `WIP` / `DONE` / `BLOCKED`
`DONE` 表示代码与离线测试成立；运行时行为未测量的项在验收列标注
`[运行时未验证]`。

| ID | 模块 | 职责 | 原版证据 | 复刻产物 | 验收判据 | 状态 |
| --- | --- | --- | --- | --- | --- | --- |
| M001 | 启动与生命周期 | App/Scene 入口、双窗口、HUD 宿主 | `AppDelegate` 24 方法、`ZeqcgKhNvh` 9 方法 | `AXAppDelegate` / `AXSceneDelegate` / `AXHUDHostWindow` | 冷启动到菜单；`[运行时未验证]` | DONE |
| M002 | 配置与状态 | 授权态、notice revision、菜单逐行持久化 | `AX.HUD.MenuTheme.v1`、`integerForKey:` | `AXProtocolConfig` / `AXStore` / `AXMenuModel` | 重启状态一致；单测覆盖 0 值与独立 key | DONE |
| M003 | 授权协议 | probe/notice/KV、RSA-PSS 验签、状态码 | `FUN_10111ae34` / `FUN_10111b3a8` / `FUN_10111effc` | `AXLicenseClient` / `AXNoticeClient` / `AXSignatureVerifier` / `AXKVEnvelope` | Python 18 项全绿；Swift 用例待 CI | DONE（离线） |
| M004 | HUD 渲染引擎 | 帧命令、图层池、6 类原语 | `AXHUDCoreAnimationRenderer` 29 方法 | `AXHUDRenderer` / `AXHUDLayerPool` | 6 原语可绘制；像素对比 `[运行时未验证]` | DONE（结构） |
| M005 | HUD 几何与交互 | full/compact、旋转安全区、命中测试、透传 | `hudApplyFullScreenGeometry`、`_ignoresHitTest` | `AXHUDGeometry` / `AXHUDHostWindow` | 几何单测通过；真机透传 `[运行时未验证]` | DONE（结构） |
| M006 | 合成触摸 | pointerID 生命周期、合成事件回调 | `STPendingTouchAction`、`beginHUDSyntheticInteractionForPointerID:` | `AXHUDTouchRouter` | 回调生命周期单测未写；宿主注入未实现 | WIP |
| M007 | 菜单 UI | 7 页签、卡片、开关/滑条/分段/按钮 | `BYG6trFgTr5X` 95 方法、`expiryLabel:` | `AXMenuViewController` / `AXNoticeCardView` | 页签与持久化代码成立；视觉 `[运行时未验证]` | DONE（结构） |
| M008 | 公告与更新 | notice 拉取、卡片、revision 缓存 | `AX.Opus.LaunchNotice.Card.1.6.0` | `AXNoticeClient` / `AXBootCoordinator` / `AXNoticeCardView` | Mock ok/partial/坏签名用例 | DONE（离线） |
| M009 | 环境检测 | 越狱/RootHide、录屏检测、遮挡 | `/.jbroot-`、`isCaptured` | `AXCaptureShield`（录屏遮挡）；越狱/RootHide 未实现 | 开录屏出现遮挡；`[运行时未验证]` | WIP |
| M010 | 内核符号解析 | kernelcache、符号/常量定位 | `libgrabkernel2`、`kernelSymbol.*` | 未实现（仅文档） | ≥20 符号与已知值一致 | BLOCKED（需越狱设备） |
| M011 | 跨进程调用 | 异常端口线程、远程调用 | `Qv8Kp2ZmR5` 52 方法 | 未实现 | 对测试进程 `getpid` 正确 | BLOCKED（需越狱设备） |
| M012 | HID 注入 | 数字化仪事件构造与投递 | `_IOHIDEventCreateDigitizerFingerEventWithQuality` | 未实现 | 注入点击命中坐标 | BLOCKED（需越狱设备） |
| M013 | 构建与交付 | XcodeGen、CI、unsigned IPA、测试 | 无（工程侧） | `app/project.yml` / `.github/workflows/ios.yml` | CI 出包；本机未执行 | DONE（待 CI 首跑） |

## 依赖关系

```
M001 → M002 → M007 → M008
  └──→ M004 → M005 → M006
  └──→ M003
M009 独立
M010 → M011 → M012
M013 独立（贯穿交付）
```

## 模块证据映射（原版 → 复刻）

| 原版符号/证据 | 复刻落点 |
| --- | --- |
| `AXHUDCoreAnimationRenderer` | `AXHUDRenderer` |
| `AXHUDReusableLayerPool` | `AXHUDLayerPool` |
| `AXHUDMenuRootViewController` / `BYG6trFgTr5X` | `AXMenuViewController` |
| `mjh763hgxc`（交互窗口） | `AXHUDHostWindow` |
| `STPendingTouchAction` | `AXHUDTouchRouter` |
| `hudApplyFullScreenGeometry` / `hudApplyCompactGeometry` | `AXHUDGeometry` |
| probe/notice/KV 函数 | `AXLicenseClient` / `AXNoticeClient` / `AXKVEnvelope` |
| `Qv8Kp2ZmR5`（远程调用） | 未实现，见 M011 |

## 说明

- M010–M012 依赖 arm64e 内核原语与越狱环境；本轮设备为 iOS 18.1 未越狱，
  因此不写空实现冒充完成，只在 `PROJECT.md` / `README.md` 记录边界。
- M004/M005/M007 的“DONE（结构）”不等于像素级一致；需要模拟器或真机截图后
  继续做差分。
