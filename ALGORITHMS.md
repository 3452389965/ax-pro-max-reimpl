# ALGORITHMS — 核心算法与处理链

每条记录只写已由静态证据或测试支撑的内容；未验证项明确标注。

## A001 · RSA-PSS 响应验签

| 项 | 内容 |
| --- | --- |
| 名称 | `AXNET-V1` / `AXUI-V1` 信封验签 |
| 所属模块 | `AXTransport` |
| 输入 | `payload`（JSON 字符串）、`nonce`（32 hex）、`signature`（base64） |
| 输出 | 验签通过/失败 |
| 处理流程 | 1) base64 解码签名；2) 拼 `PREFIX\npayload\nnonce` UTF-8；3) `SecKeyVerifySignature(.rsaSignatureMessagePSSSHA256)` |
| 调用位置 | `AXLicenseClient.validate`、`AXNoticeClient.fetch` |
| 原版证据 | `FUN_10111b3a8`、`FUN_10111effc`；格式串 VA `0x101135500` / `0x101135980` |
| 公钥 | DER 270 B PKCS#1，SHA-256 `106c35ca…c647534`；`AXDER` 同时兼容 SPKI |
| 已验证案例 | 测试密钥的 ok/坏签名/换 payload fixture；Python 23 项 |
| 可信度 | 高（静态 + 离线实测） |

## A002 · probe payload 校验

| 项 | 内容 |
| --- | --- |
| 名称 | probe 业务字段校验 |
| 所属模块 | `AXTransport` |
| 输入 | 验签后的 payload JSON |
| 输出 | `AXProbeResult(status, ready, payload)` |
| 处理流程 | 1) 必须 5 key；2) `schema` 整数；3) `scope == ax.transport.probe`；4) `app_key` 匹配；5) `ready` bool/0/1；6) `issued_at` 与当前时间差 ≤120s |
| 错误分层 | 结构/类型/长度 → 65；scope/app_key/时间窗/ready=false → 100；超时 → 60 |
| 调用位置 | `AXLicenseClient.validate` |
| 原版证据 | `FUN_10111b3a8`；scope VA `0x101135560`，app_key VA `0x101134e00` |
| 已验证案例 | ok/denied/stale/wrong_scope/extra_key/bad_schema/oversize |
| 可信度 | 高 |

## A003 · KVREQ-V3 规范化

| 项 | 内容 |
| --- | --- |
| 名称 | 8 行 KV 请求规范化 |
| 所属模块 | `AXTransport` / Python `axproto.kv` |
| 输入 | 8 行字符串数组 |
| 输出 | 规范化后的 8 行文本 |
| 处理流程 | 1) 行数必须 8；2) 行 0 `KVREQ-V3`；3) 行 2 含 `/api/v1/app/`；4) 行 3 必须为占位 key `ak_131ac113-bc18-4f18-9`；5) 替换为真实 key `ak_opus_card_152_20261101` |
| 调用位置 | `AXKVEnvelope.canonicalRequest` |
| 原版证据 | `FUN_101114a60` |
| 已验证案例 | `test_kv_request_rewrite`、Swift `AXKVTests` |
| 未决 | 其余 5 行语义 `[未验证]` |
| 可信度 | 中高（0/2/3 行有静态证据） |

## A004 · KV 响应帧解析

| 项 | 内容 |
| --- | --- |
| 名称 | `KVRESP-V1` / `KVLAUNCH-V1` 帧 |
| 所属模块 | `AXTransport` |
| 输入 | 原始字节帧 |
| 输出 | base64 解码后的 blob（≤0x4000） |
| 处理流程 | 1) 匹配 12 B 头（含 `\n`）；2) base64 解码；3) 长度上限 |
| 调用位置 | `AXKVEnvelope.decode` |
| 原版证据 | `FUN_101114c4c` |
| 已验证案例 | `kv_resp.bin` / `kv_launch.bin` |
| 可信度 | 高（帧结构）；blob 语义未验证 |

## A005 · HUD 图层池与帧

| 项 | 内容 |
| --- | --- |
| 名称 | 每帧复用 CALayer |
| 所属模块 | `AXHUD` |
| 输入 | 帧边界、scale、绘制命令 |
| 输出 | 更新的图层树 |
| 处理流程 | 1) `beginFrame` 重置游标并开 `CATransaction`；2) 每个原语 `dequeue` 复用/新建图层；3) `finishFrame` 隐藏未使用图层；4) `endFrame` 提交 |
| 调用位置 | `AXHUDRenderer`、`AXHUDCanvasView` |
| 原版证据 | `AXHUDCoreAnimationRenderer` 29 方法、`AXHUDReusableLayerPool` 9 方法 |
| 已验证案例 | 结构自检；像素对比 `[运行时未验证]` |
| 可信度 | 中高（方法名与职责）；像素/时序未验证 |

## A006 · full/compact 几何过渡

| 项 | 内容 |
| --- | --- |
| 名称 | HUD 几何两态与防抖 |
| 所属模块 | `AXHUD` |
| 输入 | 屏幕 bounds、safeArea、compact 锚点/尺寸 |
| 输出 | `menuRect` / `surfaceBounds` |
| 处理流程 | 1) full = bounds 内缩安全区；2) compact = 锚点 + 56×56；3) generation token 记录过渡，全部结束后 `isTransitioning=false` |
| 调用位置 | `AXHUDGeometry`、`AXHUDViewController.layoutHUD` |
| 原版证据 | `hudApplyFullScreenGeometry` / `hudApplyCompactGeometry` / `hudGeometryTransitionGeneration` |
| 已验证案例 | `AXHUDGeometryTests`（待 CI） |
| 可信度 | 中高；真机旋转 `[运行时未验证]` |

## A007 · 菜单逐行持久化

| 项 | 内容 |
| --- | --- |
| 名称 | 菜单控件状态 |
| 所属模块 | `AXMenu` |
| 输入 | item id、Double 值 |
| 输出 | UserDefaults 中的 `ax.menu.item.<id>` |
| 处理流程 | 1) 首次读取无 key → 默认值；2) 写入 Double；3) 读回 Double；4) bool 用 0/1 |
| 调用位置 | `AXMenuModel`、`AXMenuViewController` |
| 原版证据 | `integerForKey:` / `stringForKey:` 与主题 key 串 |
| 已验证案例 | `AXMenuModelTests`（待 CI） |
| 可信度 | 中；原版具体 key 名未恢复 |

## A008 · 录屏遮挡

| 项 | 内容 |
| --- | --- |
| 名称 | `isCaptured` 遮挡 |
| 所属模块 | `AXApp` |
| 输入 | `UIScreen.isCaptured` + `capturedDidChangeNotification` |
| 输出 | 全屏遮挡层显隐 |
| 处理流程 | 1) 初始化读取；2) 监听通知；3) captured=true 显示，false 隐藏；4) 遮挡层不接收触摸 |
| 调用位置 | `AXCaptureShield`、`AXHUDViewController` |
| 原版证据 | `_UIScreenCapturedDidChangeNotification`、`isCaptured` |
| 已验证案例 | 无（需真机/模拟器录屏） `[运行时未验证]` |
| 可信度 | 中（机制明确，行为未测） |

## A009 · notice 五字段归一化

| 项 | 内容 |
| --- | --- |
| 名称 | notice payload 字段缺省与类型检查 |
| 所属模块 | `AXTransport` / Python `axproto.codec` |
| 输入 | 验签后的 payload JSON 中的 `notice` 对象 |
| 输出 | `revision:Int` + `title/badge/content/button:String` |
| 处理流程 | 1) `revision` 缺省 0；2) 四个文本字段缺省 `""`；3) 任一字段存在但类型不符 → 65；4) `revision` 小于本地缓存 → 100（stale） |
| 调用位置 | Swift `AXNotice.init(from:)` + `AXNoticeClient.fetch`；Python `normalize_notice` + `NoticeClient.fetch` |
| 原版证据 | `FUN_10111effc`（scope/时间窗）、`FUN_10111f4e8`（字段处理，部分展开） |
| 已验证案例 | `notice_partial.json`、`test_notice_field_type_rejected`、`test_notice_client_stale_revision` |
| 未决 | 原版是否另有长度上限 `[未验证]` |
| 可信度 | 中高（缺省/类型行为双实现一致；必填性未定） |
