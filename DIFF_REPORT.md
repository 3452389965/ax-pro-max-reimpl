# DIFF REPORT — 原版 vs 复刻

对照对象：`AX Pro Max v1.6.0`（`com.apple.music` / `Tips`）与本仓库
`reimpl/`。本报告只记录可核对差异；没有运行时证据的项标 `[运行时未验证]`。

## 1. 已对齐

| 维度 | 原版 | 复刻 | 证据 |
| --- | --- | --- | --- |
| probe 端点 | `GET https://spacex.xiaoyu.blog/api/v1/client/probe?app_key=…&nonce=…` | 同路径、同参数 | `FUN_10111ae34` |
| probe 信封 | 3 key；nonce 32；payload ≤0x1000；sig ≤0x400 | 同 | `FUN_10111b3a8` |
| probe 验签 | RSA-PSS-SHA256，`AXNET-V1\npayload\nnonce` | 同 | `0x101135500` |
| probe payload | 5 key；scope/app_key/ready/±120s | 同 | `FUN_10111b3a8` |
| 状态码 | 0 / 60 / 65 / 100 | 同 | `FUN_10111ae34` |
| notice | `AXUI-V1`、`ax.ui.notice`、±300s、revision 缓存 | 同 | `FUN_10111effc` |
| KV | `KVREQ-V3` 8 行、占位 key 重写、`KVRESP-V1`/`KVLAUNCH-V1` | 同 | `FUN_101114a60` / `FUN_101114c4c` |
| HUD 原语 | line/rect/circle/arc/text/image + 图层池 | 同 | `AXHUDCoreAnimationRenderer` 类方法 |
| 页签 | 7 页 | 7 页 | `BYG6trFgTr5X` 字符串表 |
| 触摸透传 | 菜单外事件落到宿主 | 同思路（`hitTest` 返回 nil） | `_ignoresHitTest` 类证据 |

## 2. 有意差异

| 项 | 原版 | 复刻 | 原因 |
| --- | --- | --- | --- |
| Bundle ID | `com.apple.music` | `com.axpro.reimpl` | 避免冒充系统 App，便于自签安装 |
| 显示名 | AX Pro Max | AX Pro Max | 仅用于识别 |
| 传输 scheme | 强制 https + host 白名单 | 默认 https；`.mock` 允许 http | 本地 Mock 联调；原版拦截器行为已在 `PROTOCOL.md` 记录 |
| 失败策略 | 未知（`[运行时未验证]`） | 可重试横幅，不退出 | 复刻版可观测、可恢复 |
| 菜单行内容 | 加密/远程下发，未恢复 | 7 页的复刻布局 | 只对齐页签语义，不伪造原版文案 |
| HUD 视觉 | Aurora/主题轨道/图标 | 基础暗色 + 十字线 + 文本 | 资源与像素证据不足 |
| 覆盖范围 | 可能覆盖其他 App（私有窗口） | 仅覆盖本 App 窗口 | 沙盒限制 |
| 内核 / HID | XPF + 异常端口 + IOHIDEventSystemClient | 无实现，仅接口说明 | 设备未越狱，且属于高风险设备能力 |
| 保护壳 | `__AX*` 段、`AXSLV001`、`AXIMANF1`、加密字符串 | 无 | 复刻目标是行为，不是壳 |

## 3. 未对齐 / 未验证

1. 原版首屏、菜单截图、动画曲线：无运行时样本，`[运行时未验证]`。
2. 原版 probe 失败后的 UI/退出策略：静态未见，`[运行时未验证]`。
3. notice 五字段的必填/长度上限：`FUN_10111f4e8` 只部分展开，复刻按
   “全部可选、缺省 0/空串、类型错误 65”处理；Python 与 Swift 双实现一致，
   但原版是否还有额外长度上限未验证。
4. KVREQ 8 行中除 0/2/3 外的语义：未恢复。
5. 真机触摸透传、旋转、后台恢复：代码路径成立，未在设备上测量。
6. 原版 `__AXPAD`（16.5 MB）：未解析，不假设为加密载荷。

## 4. 后续差分测试规范

同一输入、同一初始状态、同一环境分别跑原版与复刻，比较：

- HTTP 请求：method / path / query / headers / body；
- 响应处理：状态码、信封、payload、错误分支；
- 本地状态：`ax.license.status`、notice revision、菜单逐行 key；
- UI：首屏、菜单页签、公告卡、旋转后布局；
- 副作用：文件、网络、后台任务。

非确定性字段规范化：`nonce` 统一替换为 `<NONCE>`；`issued_at` 统一替换为
`<TS>`；`User-Agent` 的 CFNetwork/Darwin 版本替换为 `<UA>`；截图比较前
统一状态栏与安全区裁剪。
