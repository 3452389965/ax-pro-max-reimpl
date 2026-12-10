# AX Pro Max 1.6.0 功能复刻

净室实现（clean-room reimplementation）：只依据 `analysis/` 中的静态证据与
`PROTOCOL.md` 的协议规格重新编写，不包含原版二进制代码。目标是可编译、可测试、
可继续维护的独立工程，而不是分析报告。

## 1. 证据基线

| 项 | 值 | 来源 |
| --- | --- | --- |
| 原始 IPA | 18,901,473 B，SHA-256 `cc63f8e1…92bb5` | `Get-FileHash` |
| 主二进制 | `Payload/Tips.app/Tips`，34,543,248 B，SHA-256 `0e491ee8…c5d0e4` | `Get-FileHash` |
| 架构 / 加密 | thin arm64e，`cryptid=0` | `analysis/out/macho_probe.json` |
| 授权 probe | `FUN_10111ae34` / `FUN_10111b3a8` | `analysis/out/decomp_at.txt` |
| notice | `FUN_10111d184` / `FUN_10111effc` | `analysis/out/decomp_kv.txt` |
| KV | `FUN_101114a60` / `FUN_101114c4c` | `analysis/out/decomp_kv.txt` |
| 传输拦截 | `FUN_101116c7c` | `analysis/out/decomp_at.txt` |

完整字段、超时、状态码与签名覆盖范围见仓库根目录 `PROTOCOL.md`。

## 2. 目录

```
reimpl/
  Package.swift                 Swift Package（AXCore/AXTransport/AXHUD/AXMenu/AXApp）
  axproto/                      Python 参考实现（probe / notice / KV / 信封）
  Sources/
    AXCore/                     配置、模型、状态码、时钟、UserDefaults 存储
    AXTransport/                DER、信封、RSA-PSS 验签、HTTP、probe/notice/KV
    AXHUD/                      图层池、六原语渲染、几何、触摸路由
    AXMenu/                     七页菜单、公告卡、UIKit 面板
    AXApp/                      启动协调器、App/SceneDelegate、HUD 宿主窗口
  app/
    project.yml                 XcodeGen 工程描述
    Sources/main.swift          App 入口
    Support/Info.plist          Scene / ATS / 方向配置
  Tests/AXKitTests/             XCTest + 已签名 fixtures
  pytests/                      Python 参考实现与 Mock 的回归测试
  tools/
    mockserver/server.py        probe/notice Mock + 7 剧本
    axcli.py                    probe/notice 命令行（PEM/SPKI/PKCS#1）
    gen_fixtures.py             生成签名 fixtures 与测试公钥
    swift_syntax_check.py       Windows 侧结构自检
```

## 3. 快速开始（无需 macOS）

```powershell
# 协议 / 参考实现 / fixture 一致性
cd reimpl
python -m unittest discover -s pytests -v

# 结构自检（Windows 无 Swift 工具链时使用）
python tools/swift_syntax_check.py .

# 三份测试公钥副本（Swift / PEM / meta）一致性
python tools/check_fixture_keys.py
```

当前基线：`Ran 23 tests ... OK`，`checked 36 Swift files, 0 structural error(s)`。

### CI 构建与 unsigned IPA

仓库 `3452389965/ax-pro-max-reimpl`（private），workflow
`.github/workflows/ios.yml`，两个 job 均跑 `macos-15-intel`：

- `protocol-tests`：`swift test`（31 项）+ fixture 公钥一致性 + Python（23 项）
- `ios-build`：XcodeGen 生成工程 → 模拟器测试（33 项）→ 启动冒烟
  （launch + 8 s 存活校验 + 截图）→ Release archive → 上传
  `AXProMax-unsigned-ipa` / `AXProMax-simulator-launch` artifact

修复后的最终产物：run
[48596237526](https://github.com/3452389965/ax-pro-max-reimpl/actions/runs/48596237526)
（`ios-ipa` 短流程，`macos-15` arm64），commit `17a9a88`。产物
`dist/AXProMax-unsigned.ipa`（121,479 B，SHA-256 `F7B50F78…281567EA`），
bundle `com.axpro.reimpl` 1.6.0，thin arm64，未签名，用全能签自签后安装；
模拟器启动截图在 `dist/shot/simulator-launch.png`。

### 真机联调（Windows + USB）

`pymobiledevice3` 可直接走 CoreDevice 控制已连接设备（需 Developer Mode）：

```powershell
python -m pymobiledevice3 mounter auto-mount
python -m pymobiledevice3 developer core-device launch-application com.axpro.reimpl `
  --env AX_MOCK_HOST=192.168.1.6 --env AX_MOCK_PORT=8765 `
  --env AX_MOCK_PUBKEY=<SPKI base64>
python -m pymobiledevice3 developer core-device hid tap 0.5 0.55
python -m pymobiledevice3 developer dvt screenshot dist/device.png
```

真机实测（iPhone 15 Pro / iOS 18.1）：probe 成功 → 菜单 + 公告卡；收起/悬浮球、
页签、开关持久化、滑块拖拽均通过。截图与记录见 `TEST_REPORT.md` 第 7 节。

### Mock 服务端

```powershell
python reimpl\tools\mockserver\server.py --port 8765 --scenario ok
```

启动后会打印：

```
public key SPKI base64: MIIBIjANBgkqh...
```

把 host/port 与该 base64 填进 `AXProtocolConfig.mock(...)`，或在模拟器里设置：

```
AX_MOCK_HOST=127.0.0.1
AX_MOCK_PORT=8765
AX_MOCK_PUBKEY=<上面打印的 base64>
```

剧本切换：

```powershell
curl -X POST http://127.0.0.1:8765/admin/scenario -d '{"name":"denied"}'
```

可用剧本：`ok`、`denied`、`bad_signature`、`nonce_mismatch`、`stale`、
`wrong_scope`、`slow`。

### 命令行联调

```powershell
python reimpl\tools\axcli.py --base http://127.0.0.1:8765 `
  --pubkey-file reimpl\tools\mockserver\keys\test_rsa_2048.pub.pem --notice

# 输出
# probe : status=0 ready=True
# notice: status=0 revision=3 title='AX Pro Max 1.6.0'
```

`--pubkey` 接受 base64 DER（SPKI 或 270 B PKCS#1 均可），`--json` 输出
机器可读结果，退出码等于失败状态码（0 / 60 / 65 / 100）。

## 4. iOS 构建

本机是 Windows，没有 Swift/Xcode，因此本仓库用 XcodeGen + GitHub Actions
完成真实编译与 unsigned IPA 打包。

```bash
brew install xcodegen
cd reimpl/app
xcodegen generate
xcodebuild test \
  -project AXProMaxApp.xcodeproj \
  -scheme AXProMaxApp \
  -destination 'platform=iOS Simulator,name=iPhone 15' \
  CODE_SIGNING_ALLOWED=NO
```

CI：`.github/workflows/ios.yml`

- `protocol-tests`：macOS 上 `swift test`（协议/KV/菜单模型/几何），再跑 Python 23 项。
- `ios-build`：生成工程、模拟器跑 XCTest、`xcodebuild archive`、打包
  `AXProMax-unsigned.ipa` 并上传 artifact。

真机安装：下载 CI 的 unsigned IPA，用全能签自签后安装。默认 bundle id
`com.axpro.reimpl`，与样本的 `com.apple.music` 不同，避免与系统 App 冲突。

## 5. 已实现

- probe 客户端：nonce、3s 请求 / 4s 资源超时、4s 总超时、HTTP 200、
  body ≤ 8 KiB、3 key 信封、32 字符 nonce、payload ≤ 4 KiB、RSA-PSS-SHA256
  验签、5 key payload、scope/app_key/ready/±120s 校验、状态码 0/60/65/100。
- notice 客户端：单次拉取、4s/5s 超时、body ≤ 32 KiB、payload ≤ 24 KiB、
  `AXUI-V1` 前缀、`ax.ui.notice`、±300s、revision 缓存；Python
  `NoticeClient` 与 Swift 版同规则，五字段缺省 0/""、类型错误 65。
- KV：`KVRESP-V1` / `KVLAUNCH-V1` 帧解析、base64、≤ 16 KiB、8 行
  `KVREQ-V3` 规范化与占位 app key 重写。
- HUD：CADisplayLink 帧循环、图层池、line/rect/strokeRect/circle/
  strokeCircle/arc/text/image、full/compact 几何、旋转安全区、命中测试、
  合成触摸生命周期。
- 菜单：7 页页签、分组卡片、开关/滑条/分段/按钮、逐行持久化、公告卡。
- 启动链：`AXAppDelegate` → `AXSceneDelegate` → 双窗口（内容 + HUD）→
  `AXBootCoordinator` → 菜单/错误横幅。
- 触摸透传：HUD 窗口只在菜单/横幅矩形内命中，其余点返回 `nil` 落到下层窗口。
- 录屏遮挡：`AXCaptureShield` 监听 `UIScreen.isCaptured`，录制时全屏遮挡。

## 6. 未实现 / 未验证

| 项 | 状态 | 原因 |
| --- | --- | --- |
| 内核符号解析 / kcall / 异常端口调用 | 仅接口，未实现 | 设备未越狱（iOS 18.1），且 SPTM/PPL 限制 |
| HID 注入 | 仅接口，未实现 | 需要越狱与 IOHIDEventSystemClient 权限 |
| 跨 App 全局悬浮窗 | 未实现 | 沙盒内只能覆盖本 App 的窗口 |
| 越狱 / RootHide 识别 | 未实现 | 只做录屏遮挡，不做绕过 |
| 菜单文案全集 | 部分 | 原版文案加密/远程下发，静态只恢复 7 个页签名 |
| `__AXPAD` 16.5 MB | 未解析 | 结构未知，不把体积当加密证据 |
| 原版运行时差分 | 未执行 | 无越狱设备、无原版运行日志/截图 |
| Swift 本机编译 | 未执行 | Windows 无 Swift/Xcode；由 CI 完成 |

## 7. 测试与 fixtures

`Tests/AXKitTests/Fixtures` 中的 JSON 由 `tools/gen_fixtures.py` 生成：

- 测试 RSA-2048 私钥只在内存中存在，不落盘；
- 每次生成会轮换密钥，并同步重写 `GeneratedTestKey.swift`；
- 覆盖 ok / denied / bad_signature / nonce_mismatch / stale / extra_key /
  bad_schema_type / oversize / notice_ok / notice_wrong_scope / notice_partial；
- Python `pytests/test_fixtures.py` 用同一批 fixture 做交叉验证。

重新生成：

```powershell
python reimpl\tools\gen_fixtures.py
```

## 8. 关键设计

- `AXProtocolConfig` 把 host/port/scheme/appKey/version/超时/长度上限集中，
  `.original` 保留样本常量，`.mock(...)` 用于本地联调。
- `AXSignatureVerifier` 先用 `AXDER` 从 SPKI 抽 PKCS#1，再交给
  `SecKeyCreateWithData` + `SecKeyVerifySignature(.rsaSignatureMessagePSSSHA256)`。
- `AXBootCoordinator` 是 `@MainActor` 状态机；失败降级为可重试横幅，
  不直接退出进程（原版失败策略 `[运行时未验证]`）。
- 菜单每行独立 key（`ax.menu.item.<id>`），修复了早期草稿共用
  `menuSettings` 导致滑条互相覆盖的问题。

## 9. 依赖清单

| 层 | 依赖 | 版本/说明 |
| --- | --- | --- |
| Swift | Foundation / UIKit / Security / QuartzCore | 系统框架，无第三方 Swift 包 |
| iOS | 16.0+ | `Package.swift` / `project.yml` |
| 构建 | Xcode 16.4、Swift 5.9、XcodeGen | CI 用 `macos-15-intel` |
| Python | 3.10+（实测 3.14.6） | `cryptography` 49.0.0 |
| CI | GitHub Actions `macos-15-intel` | `.github/workflows/ios.yml` |

## 10. 许可与边界

仅用于操作者自有样本的互操作研究与功能复刻。原版商标、图标、文案归其权利人；
本工程不包含原版资源，测试密钥与原版服务端无关。
