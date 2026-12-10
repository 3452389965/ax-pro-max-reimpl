# TEST REPORT — AX Pro Max 1.6.0 复刻

日期：2026-12-10
主机：Windows 10 19045 / Python 3.14.6 / cryptography 49.0.0
样本：`AX Pro Max_v1.6.0.ipa`，SHA-256 `CC63F8E1…06392BB5`

## 1. 已执行（本机真实运行）

### 1.1 Python 协议与 Mock 回归

命令：

```powershell
cd reimpl
python -m unittest discover -s pytests -v
```

结果：**23/23 通过**，耗时约 0.9 s。

| 用例 | 断言 | 结果 |
| --- | --- | --- |
| `test_probe_ok` | status 0、ready=true、scope 正确 | PASS |
| `test_probe_denied` | status 100、ready=false | PASS |
| `test_probe_bad_signature` | status 100、detail 含 signature | PASS |
| `test_probe_nonce_mismatch` | status 100、detail 含 nonce | PASS |
| `test_probe_stale_issued_at` | status 100、±120s 窗口 | PASS |
| `test_probe_wrong_scope` | status 100、detail 含 scope | PASS |
| `test_probe_timeout` | status 60 | PASS |
| `test_replay_rejected` | 同 nonce 第二次请求 409 | PASS |
| `test_notice_roundtrip` | AXUI-V1 验签 + notice 字段 | PASS |
| `test_envelope_key_count` | 4 key 信封拒绝 | PASS |
| `test_payload_swap_detected` | 改 payload 后签名失败（100） | PASS |
| `test_kv_frame_roundtrip` | KVRESP-V1 编解码 | PASS |
| `test_kv_request_rewrite` | KVREQ-V3 8 行、占位 key 重写 | PASS |
| `test_probe_status_matrix` | ok/denied/bad_sig/nonce/stale/extra/schema/oversize → 0/100/100/100/100/65/65/65 | PASS |
| `test_probe_ok_payload` | fixture 与参考实现一致 | PASS |
| `test_notice_fixtures` | ok + partial 字段 | PASS |
| `test_notice_wrong_scope_rejected` | 100 | PASS |
| `test_kv_fixtures` | 两个 KV 帧解码一致 | PASS |
| `test_notice_client_ok` | NoticeClient 走真实 HTTP，status 0 / revision 3 | PASS |
| `test_notice_client_stale_revision` | 本地 revision 4 > 服务端 3 → 100 | PASS |
| `test_notice_client_caches_revision` | 成功后写入 revision 与原始 payload | PASS |
| `test_notice_client_replay_is_transport_error` | 同 nonce 第二次请求 409 → 65 | PASS |
| `test_notice_field_type_rejected` | `title=5` / `revision="1"` → 65 | PASS |

### 1.2 静态结构检查

命令：

```powershell
python reimpl\tools\swift_syntax_check.py reimpl
```

结果：`checked 36 Swift files, 0 structural error(s)`。

范围：括号/方括号/花括号配对、字符串/多行字符串/raw string 终止、
块注释终止。**不是 Swift 编译器**，不能替代 CI 的 `swift test`。

### 1.3 配置可解析性

- `reimpl/app/project.yml`：PyYAML 解析通过，targets =
  `AXProMaxApp`, `AXKitTests`。
- `reimpl/app/Support/Info.plist`：plistlib 解析通过，
  `CFBundleDisplayName=AX Pro Max`，
  `UISceneDelegateClassName=AXApp.AXSceneDelegate`。
- 全部 fixture JSON：Python `json.load` 通过（由 23 项测试间接覆盖）。

### 1.4 参考 CLI 端到端（真实 HTTP）

命令：

```powershell
python reimpl\tools\mockserver\server.py --port 8766 --scenario ok
python reimpl\tools\axcli.py --base http://127.0.0.1:8766 `
  --pubkey-file reimpl\tools\mockserver\keys\test_rsa_2048.pub.pem --notice
```

实测输出：

```
probe : status=0 ready=True
notice: status=0 revision=3 title='AX Pro Max 1.6.0'
```

`--scenario denied` 时 `status=100`，退出码 100；把样本内嵌的 270 B
PKCS#1 公钥直接传给 `--pubkey` 也能完成解析（仅网络层失败，status 65），
说明 PKCS#1/SPKI 双格式路径与 Swift `AXDER` 行为一致。

## 2. Swift 单测（CI 已执行，本机无 Swift/Xcode）

`Tests/AXKitTests` 共 6 个测试文件：

| 文件 | 覆盖 |
| --- | --- |
| `AXEnvelopeTests` | SPKI→PKCS#1（270 B）、签名串布局、信封 key 数、非 JSON |
| `AXLicenseClientTests` | ok/denied/bad_sig/nonce/stale/extra/schema/oversize/500/timeout/transport |
| `AXNoticeClientTests` | ok、scope、partial 默认空串、stale revision、坏签名 |
| `AXKVTests` | KVRESP/KVLAUNCH、未知头、8 行规范化、行数错误 |
| `AXHUDGeometryTests` | full 安全区、compact 命中、transition token |
| `AXMenuModelTests` | 0 值持久化、逐行独立 key、7 页默认结构 |

执行入口：

- macOS：`cd reimpl && swift test`
- 模拟器：`.github/workflows/ios.yml` 的 `ios-build` job
- 本机 Windows：无法执行，结果以 CI 日志为准（见第 6 节）

## 3. 差分测试矩阵

原版无法在本机运行（无越狱设备、无原版启动日志），因此“原版 vs 复刻”
的运行时差分未执行。下表区分“静态证据已对齐”和“待运行时验证”。

| 行为 | 原版证据 | 复刻实现 | 状态 |
| --- | --- | --- | --- |
| probe URL / 方法 | `FUN_10111ae34`，GET `/api/v1/client/probe` | `AXLicenseClient.probe()` | 静态对齐 |
| nonce = UUID 去横线 | `FUN_10111ae34` | `makeNonce()` | 静态对齐 |
| 请求头 X-App-Key/X-Version/X-Protocol-Version | `FUN_101116c7c` | `AXLicenseClient` | 静态对齐 |
| 3s 请求 / 4s 资源 / 4s 总超时 | `FUN_10111ae34` | `withTimeout` + URLSession | 静态对齐 |
| body ≤ 0x2000 | `FUN_10111b3a8` | `maxProbeBody` | 静态对齐 |
| 3 key 信封 / nonce 32 / payload ≤ 0x1000 / sig ≤ 0x400 | `FUN_10111b3a8` | `AXEnvelopeCodec` + `validate` | 静态对齐 |
| RSA-PSS-SHA256 + `AXNET-V1\npayload\nnonce` | `0x101135500` | `AXSignatureVerifier` | 静态对齐；fixture 实测 |
| payload 5 key / scope / app_key / ready / ±120s | `FUN_10111b3a8` | `AXProbePayload` + `validate` | 静态对齐 |
| 状态码 0/60/65/100 | `FUN_10111ae34` | `AXLicenseStatus` | 静态对齐 |
| notice 单次 / 4s/5s / AXUI-V1 / ±300s | `FUN_10111d184` / `FUN_10111effc` | `AXNoticeClient` | 静态对齐 |
| KV 帧头 / base64 / ≤0x4000 / 8 行 | `FUN_101114a60` / `FUN_101114c4c` | `AXKVEnvelope` | 静态对齐 |
| HUD 六原语 / 图层池 | `AXHUDCoreAnimationRenderer` / `AXHUDReusableLayerPool` | `AXHUDRenderer` / `AXHUDLayerPool` | 结构对齐，像素未验证 |
| 7 页页签 | `BYG6trFgTr5X` 字符串表 | `AXMenuTabDescriptor.defaults` | 页签名对齐，行内容为复刻布局 |
| 菜单外触摸透传 | `_ignoresHitTest` 等 | `AXHUDHostWindow.hitTest` | 代码路径成立，真机未验证 |
| 内核 / HID | XPF + 异常端口 + IOHID | 无实现 | 明确未实现 |

## 4. 未通过 / 未执行

| 项 | 原因 | 后续 |
| --- | --- | --- |
| Swift 编译 | Windows 无 Swift/Xcode | 已由 CI 完成（31 + 33 项测试） |
| 模拟器 UI 截图对比 | 本机无法运行 iOS | 已由 CI 产出 `simulator-launch.png`；原版对照截图仍缺 |
| 真机触摸透传 / 旋转 | 设备未越狱但可装自签 App；本轮未装 | 用 CI unsigned IPA 自签安装 |
| 原版运行时差分 | 无原版运行环境 | 需要越狱设备或原版日志 |
| 内核 / HID | iOS 18.1 未越狱，SPTM/PPL 限制 | 仅保留接口与文档 |

## 5. 结论

协议层 23 项 Python 测试与 31 项 Swift SPM 测试已在 CI 全绿；iOS 模拟器
33 项测试通过，启动冒烟测试确认进程存活 8 s 并产出截图；
`xcodebuild archive` 产出 unsigned IPA（`dist/AXProMax-unsigned.ipa`）。
HUD/菜单为结构级复刻，像素与交互一致性仍需与原版截图对照；设备侧
内核/HID 能力未实现。

## 6. CI 构建与产物验证（2026-12-11 00:43 完成）

最终产物运行：[48596237526](https://github.com/3452389965/ax-pro-max-reimpl/actions/runs/48596237526)
（`ios-ipa` 短流程，`macos-15` arm64），commit `17a9a88`，job `success`。
该 commit 包含 `2399451` 的三处真机修复。

| 阶段 | 命令 | 结果 |
| --- | --- | --- |
| SPM 单测 | `swift test`（macos-15-intel / Xcode 16.4） | Executed 31 tests, 0 failures |
| fixture 公钥一致性 | `python3 tools/check_fixture_keys.py` | success |
| Python 参考实现 | `python -m unittest discover -s pytests -v` | Ran 23 tests, OK |
| 模拟器单测 | `xcodebuild test`（iPhone simulator, x86_64，run 48566090122） | Executed 33 tests, 0 failures, TEST SUCCEEDED |
| 启动冒烟 | `simctl install` + `simctl launch` + 8 s 后 `launchctl list` | 进程存活；截图 2,941,725 B |
| Release 归档 | `xcodebuild archive`（generic/platform=iOS，arm64 runner） | ARCHIVE SUCCEEDED |
| 打包 | `zip -qry AXProMax-unsigned.ipa Payload` | 121,479 B |

产物核对：

| 项 | 值 |
| --- | --- |
| 本地文件 | `dist/AXProMax-unsigned.ipa`（artifact `16428363432`） |
| SHA-256 | `F7B50F7876D5DE08EE2665DA8DEDE9D869D652441892FA817628B6AE281567EA` |
| 主二进制 | `Payload/AXProMax.app/AXProMax`，328,080 B，SHA-256 `A7CFBF6A5C887770DDF1ADC5F5D461F0A7F80108226BA9EF43A3F0E30495EE17` |
| Bundle ID / 版本 | `com.axpro.reimpl` / 1.6.0 (1) |
| 最低系统 | iOS 16.0；`UIDeviceFamily` 1,2 |
| 架构 | thin arm64（`0x0100000C`，subtype 0） |
| 签名状态 | 无 `_CodeSignature`、无 `embedded.mobileprovision`（unsigned，需自签） |
| 启动截图 | `dist/shot/simulator-launch.png`（artifact `16416223544`） |

模拟器启动截图内容：顶部 `AX HUD · REIMPL`，授权横幅“正在校验授权…”，
演示页 “AX Pro Max / 功能复刻 · HUD 宿主演示 / 切换 HUD 菜单”。说明
App 在模拟器上可启动并完成首屏渲染；iOS 18.1 真机（未越狱）的安装、启动、
触摸与菜单交互见第 7 节，旋转与像素级对照仍未验证。

## 7. 真机验证（iPhone 15 Pro / iOS 18.1 / 未越狱）

设备与工具链：

| 项 | 值 |
| --- | --- |
| 设备 | iPhone16,1（iPhone 15 Pro），iOS 18.1（22B83），arm64e |
| UDID | `00008130-0014356C228A001C` |
| 安装方式 | 全能签自签，bundle `com.axpro.reimpl` 1.6.0 |
| 控制通道 | `pymobiledevice3` + CoreDevice（Developer Mode 已开，DDI 已挂载） |
| Mock 服务端 | `reimpl/tools/mockserver/server.py --host 0.0.0.0 --port 8765`（PC `192.168.1.6`） |

### 7.1 启动与授权失败路径

- `core-device launch-application com.axpro.reimpl` → PID 1917，进程存活
- 首次启动无 mock：横幅 `授权服务不可用 / 授权服务超时（60）`，重试按钮可用
- 设备 UserDefaults 实测：`ax.license.status = 60`
- 截图：`dist/device-launch.png`

### 7.2 授权成功路径（真实 probe + notice + 验签）

通过 `launch-application --env` 注入 `AX_MOCK_HOST/AX_MOCK_PORT/AX_MOCK_PUBKEY`，
首次连接触发系统“查找本地网络中的设备”权限框，点“允许”后点“重试”：

- HUD 菜单展开，7 页页签可见，公告卡显示 `AX Pro Max 1.6.0 [NEW]`
- 设备 UserDefaults 实测：

```json
{
  "ax.license.status": 0,
  "ax.license.ready_at": 1796914998,
  "ax.notice.revision": 3,
  "ax.notice.payload": "{\"schema\":1,\"scope\":\"ax.ui.notice\",...}"
}
```

- 截图：`dist/device-mock-ok.png`

### 7.3 交互验证（CoreDevice HID 真实触摸）

| 操作 | 结果 | 证据 |
| --- | --- | --- |
| 点“收起” | 菜单收起，右下出现 AX 悬浮球 | `device-collapsed.png` |
| 点 AX 悬浮球 | 菜单重新展开 | `device-reopen.png` |
| 点“技能”页签 | 页签选中态与内容切换 | `device-tab-skill.png` |
| 点“信息”页签 | 显示“版本 1.6.0 / 更新日志” | `device-tab-info.png` |
| 关“录屏遮挡” | 开关变灰，`ax.menu.item.capture = 0.0` | `device-toggle-off.png` |
| 杀进程重启 | 开关仍为关，probe 再次成功 | `device-relaunch.png` |
| 拖动“界面缩放” 1.00 → 1.22 | 数值与滑块同步，`ax.menu.item.scale = 1.2162` | `device-zoom.png` |

### 7.4 真机发现并修复的问题

| 问题 | 证据 | 修复 |
| --- | --- | --- |
| 公告卡“OK”点了不消失 | `onTap` 从未赋值 | `AXMenuViewController` 在 `viewDidLoad` 接线：隐藏卡片并 `rebuild()` |
| HUD 标题被状态栏时间遮挡 | 截图左上角 `AX HUD · REIMPL` 与 `22:46` 重叠 | 标题 y 改为 `safeAreaInsets.top + 4` |
| Release 包仍绘制调试十字线 | 截图中心十字穿过演示标题 | 参考叠加层整体收进 `#if DEBUG` |

修复后本地校验：`Ran 23 tests ... OK`、`checked 36 Swift files, 0 structural error(s)`；
新 IPA 需重新自签安装后复验上述三项。
