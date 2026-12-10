# CHANGELOG

## 2026-12-11 · 跨应用悬浮窗（PiP）+ 注入层（真悬浮图标）

### 1. 画中画承载的跨应用悬浮面（构建 48637099638 / `b6d45ef`）

- 新增 `AXPiPOverlay`：把 HUD 渲染成 320×320 BGRA 帧，走
  `AVPictureInPictureController.ContentSource(sampleBufferDisplayLayer:playbackDelegate:)`，
  PiP 窗口由 SpringBoard 托管，因此能压在别的 App 上
- 菜单「主要」页新增「悬浮窗 / 跨应用悬浮窗」开关，宿主页新增「跨应用悬浮窗」按钮
- `Info.plist` 增加 `UIBackgroundModes = [audio]`；音频会话 `.playback + .mixWithOthers`，
  不打断游戏声音
- 真机实测（iPhone16,1 / iOS 18.1）：
  - `dist/p-09.png`：桌面之上可见 PiP 悬浮面
  - `dist/p-10.png`：王者荣耀加载画面之上可见（2556×1179）
- 产物 `dist/AXProMax-pip.ipa` 147,006 B /
  `9602DF58A3E1B5659F4B8C1E2714ED2AC849DE1A7BE5D1417EC4B1FE54B65191`
- 边界：PiP 是视频窗口，不是图标；控件只有播放/暂停/快进；点按回 App

### 2. 注入层：真悬浮图标（构建 48639066118 / `daecbd2`）

- 新增 `reimpl/app/GameHook/AXGameHook.m`（Objective-C framework target `AXGameHook`）：
  `constructor` 里建 `UIWindow(windowScene:)`，`windowLevel = UIWindowLevelAlert + 1000`，
  悬浮球可拖动、点按开面板，面板外触摸全部透传
- 新增注入工具：
  - `analysis/tools/inject_dylib.py`：往 Mach-O 头部空洞写 `LC_LOAD_DYLIB`，不动任何既有数据，
    顺带删掉失效的 `LC_CODE_SIGNATURE`
  - `analysis/tools/ipa_inject.py`：改主二进制、把 framework 塞进 `Payload/*.app/Frameworks/`，
    其余 zip 条目连权限位一起原样保留
- 真机实测：
  - 注入：`ncmds 53 → 54`、`sizeofcmds 6128 → 6216`、空洞 10,224 B、首 section `0x4000`
  - 全能签：`全包 Mach-O embedded，共 2 个`（嵌套 framework 被签名）
  - 日志：`[AXGameHook] dylib loaded pid=2528` /
    `[AXGameHook] overlay installed level=3000 bounds={{0, 0}, {393, 852}}`
  - 截图：`dist/i-04.png`（悬浮球）、`dist/i-05.png`（面板 `PID 2528 · 窗口层级 3000`）
- 产物 `dist/AXProMax-injected.ipa` 159,077 B /
  `DEA266078FDB8AEDDBC6321EAA26F38B930EC872C9578D5B8D49CED0717FD4A7`
- framework `AXGameHook.framework` 96,360 B /
  `ABB781021C65B9E76D7A58B58DA5CB3A6BC8D3CD32D9DFE539BA6C71407B2B40`

### 3. 说明

- 原版能在**所有** App 上悬浮，是因为它跑内核读写（`darksword.*`：`allprocoff` /
  `rootvnodeoff` / `kernprocoff` / `sptm=True`）并往 SpringBoard 注入窗口；
  沙盒 App 没有这条权限，跨 App 只能走 PiP，逐 App 只能走注入
- 详见 `INJECTION.md`

## 2026-12-11 · 卡密激活 + 离线降级（构建 48617700016）

- 真机实测根因：`dist/reimpl-prefs.plist` 中 `ax.license.status = 60`（probe 超时），
  `AXHUDViewController.toggleMenu()` 的 `guard phase.isReady` 直接 return，
  点「切换 HUD 菜单」因此没有反应
- 服务端实测不可达：`spacex.xiaoyu.blog → 62.3.24.56`，HTTPS probe 10 s 超时
  （PC 与设备同样超时），但原版仍可用
- 原版依据：容器缓存公告 `AX.UI.RemoteNotice.Public160.v1`（872 B）明文写着
  「本版本为公益免费版本 / 输入任意非空卡密即可激活」→ 授权是客户端非空校验
- 改动：
  - `AXStore.Key` 新增 `cardCode = "ax.license.card"`
  - `AXBootPhase` 新增 `.activation` / `.offline(String)`，`isReady` 覆盖 `.offline`
  - `AXBootCoordinator` 首启无卡密 → `.activation`；`activate(card:)` 只校验非空；
    probe 超时/传输错误 → `.offline`，不再阻断 HUD
  - `AXDemoViewController` 增加卡密输入框与「激活」按钮
  - `AXSceneDelegate` 接线，`onPhaseChange` 同步激活页显隐
- 构建 [48617700016](https://github.com/3452389965/ax-pro-max-reimpl/actions/runs/48617700016)
  （commit `4cb3829`，`ios-ipa.yml` / `macos-15`）success
- 产物：`dist/AXProMax-fix4.ipa` 125,459 B /
  `FEE7B928024ED87E8383E72EE33E7964A56953A946A904866A80CB4673A99CA7`；
  主二进制 329,272 B / `3A1A735F702FCCF2648B5E820064247CC1FF665A495E8AE08D65978C1B77AFB4`
- 已写入设备全能签库：`Documents/AllInSign/Resources/IPA/AXProMax-fix4.ipa`

## 2026-12-11 · 公告已读持久化 + 真机复验通过（构建 48603951697）

- 新问题（真机发现）：公告卡点“OK”后当次消失，但杀进程重启又出现
- 修复：新增 `ax.notice.dismissed`（`AXStore.Key`）；`AXBootCoordinator`
  仅在 `notice.revision > dismissed` 时展示；`AXMenuViewController` 的
  `onTap` 通过 `onNoticeAcknowledged` 回调把 revision 写入 store
- 静态依据：原版存在按版本键 `AX.Opus.LaunchNotice.Card.1.6.0`
  （CFString ref `0x10111d8c8`），值形状 `[静态推断]`
- 构建 [48603951697](https://github.com/3452389965/ax-pro-max-reimpl/actions/runs/48603951697)
  （commit `dbc252f`，`macos-15`，约 40 s）success：
  IPA 122,750 B / `6D7605A5C221FC210FA395E2CAB87A4FCA298505C7D9CCE15D45FF9A2234E6B2`；
  主二进制 328,368 B / `BB9A9940C40C6E6757FF44E07C4442E8D1601A87368E10043B17EEDE3003EB9E`
- 真机复验（iOS 18.1，全能签 `AXProMax-fix3.ipa`）：
  无 `AX HUD` 标题、无十字线、OK 立即消失、`ax.notice.dismissed = 3`、
  SIGKILL 重启后公告卡不再出现（`device-fix3-launch/notice-ok/relaunch.png`）

根因记录（自签缓存）：
- 同名覆盖 `AXProMax-unsigned.ipa` 后，全能签仍使用
  `Library/Caches/AllInSign/Unzip/27e7c060-…__ais_pkgsnap` 里的旧解包快照
  （旧二进制 `2EE7972A…`，DB `sizeBytes = 121873`），导致“装了新包仍是旧 UI”
- 处置：以新文件名写入库目录生成新 `fileId`，强制重新解压

## 2026-12-11 · 修复后 IPA 构建成功（arm64 runner）

- 新增 `.github/workflows/ios-ipa.yml`：只做 XcodeGen + Release archive +
  打包，`runs-on: macos-15`（arm64），`timeout-minutes: 14`
- 运行 [48596237526](https://github.com/3452389965/ax-pro-max-reimpl/actions/runs/48596237526)
  （commit `17a9a88`）全绿：`ARCHIVE SUCCEEDED`，IPA 121,479 B
- 产物 `dist/AXProMax-unsigned.ipa`，SHA-256
  `F7B50F7876D5DE08EE2665DA8DEDE9D869D652441892FA817628B6AE281567EA`
- 主二进制 328,080 B，SHA-256
  `A7CFBF6A5C887770DDF1ADC5F5D461F0A7F80108226BA9EF43A3F0E30495EE17`
- 该构建包含 `2399451` 的公告卡 OK、HUD 标题安全区、Release 去调试叠加层
  三处修复；`2399451` 的 protocol-tests 已全绿（Swift 31 + Python 23）

已完成：新 IPA 经全能签自签安装，OK 按钮、标题安全区、Release 无十字线
三项于 2026-12-11 01:17 在真机复验通过（见上一条目）。

## 2026-12-10 · 真机验证（iPhone 15 Pro / iOS 18.1）与三处修复

真机验证（pymobiledevice3 CoreDevice + HID 真实触摸）：
- 启动 `com.axpro.reimpl`，无 mock 时 probe 超时 → 横幅 60，
  `ax.license.status = 60`
- 注入 `AX_MOCK_*` 环境变量并允许本地网络后重试 → 菜单 + 公告卡，
  `ax.license.status = 0`、`ax.notice.revision = 3`、notice payload 落盘
- 收起/悬浮球展开、页签切换、开关持久化、滑块拖拽（1.00 → 1.22）全部通过

修复：
- `AXMenuViewController`：公告卡 `onTap` 从未接线，点 OK 无反应；现在隐藏
  卡片并 `rebuild()`
- `AXHUDViewController`：HUD 标题固定 y=14 被状态栏遮挡；改为
  `safeAreaInsets.top + 4`
- `AXHUDViewController`：Release 包仍绘制调试十字线；参考叠加层收进
  `#if DEBUG`

验证：
- `python -m unittest discover -s pytests -q` → Ran 23 tests, OK
- `python tools/swift_syntax_check.py .` → 36 files, 0 structural error
- 真机截图：`dist/device-launch.png`、`device-mock-ok.png`、
  `device-collapsed.png`、`device-reopen.png`、`device-tab-skill.png`、
  `device-toggle-off.png`、`device-relaunch.png`、`device-zoom.png`

待办：
- 重新构建 IPA → 全能签重签 → 真机复验 OK 按钮、标题安全区、Release 无十字线

## 2026-12-10 · 模拟器启动冒烟与截图证据

新增：
- workflow `Simulator launch smoke test`：boot 模拟器 → 安装 Debug `.app` →
  `simctl launch com.axpro.reimpl` → 8 s 后 `launchctl list` 校验进程存活 →
  `simctl io screenshot`
- 新 artifact `AXProMax-simulator-launch`（2,941,725 B PNG）

验证（run 48566090122，commit `5fa07f2`，两 job 全绿）：
- 模拟器 33 项测试通过，`TEST SUCCEEDED`
- 日志 `AXProMax process alive 8s after launch`
- 截图可见：顶部 `AX HUD · REIMPL`、授权横幅“正在校验授权…”、
  演示页 “AX Pro Max / 功能复刻 · HUD 宿主演示 / 切换 HUD 菜单”
- IPA 121,873 B，SHA-256 `CDC7127B…4AFFB817`；主二进制哈希与上一构建一致
  （`2EE7972A…16AACF7D`），差异仅来自 zip 元数据

## 2026-12-10 · CI 构建打通：unsigned IPA 产出

修复：
- `reimpl/app/project.yml`：XcodeGen 不支持 target 级 `resources:`；改为
  `sources` 条目 + `type: folder` + `buildPhase: resources`，fixtures 进入
  `AXKitTests.xctest/Fixtures/`
- `TestSupport.swift`：`FixtureLoader` 依次尝试 `subdirectory:"Fixtures"`、
  bundle 根、`bundleURL/Fixtures`、`resourceURL/Fixtures`，SPM 下仍走
  `Bundle.module`
- workflow：两个 job 固定 `macos-15-intel`（当前 token 账号唯一可用的 macOS
  runner）；Python 测试改 venv 规避 PEP 668
- `AXDER`：`Data` 切片保留非零 startIndex 导致 `readTLV` 越界（SIGILL），
  改 `Data(raw)` 重建
- `AXKVTests`：换行断言改 `components(separatedBy:)`，保留尾部空段

验证（run 48563387442，commit `a014ca3`）：
- `swift test` → Executed 31 tests, 0 failures
- `xcodebuild test`（iPhone simulator）→ Executed 33 tests, 0 failures,
  TEST SUCCEEDED
- Python → Ran 23 tests, OK
- `xcodebuild archive` → ARCHIVE SUCCEEDED；IPA 121,873 B
- 产物 `dist/AXProMax-unsigned.ipa`，SHA-256 `D11FB6A0…C6CD273B`；
  bundle `com.axpro.reimpl` 1.6.0；thin arm64；unsigned

未完成：
- 真机安装（全能签自签）后的启动 / HUD / 触摸验证
- 内核符号与 HID 注入（iOS 18.1 未越狱，BLOCKED）

## 2026-12-10 · P3 收尾：notice 超时、UIView 构造、参考 CLI

修复：
- `AXNoticeClient` 改用 `config.noticeRequestTimeout`（此前误用
  `probeRequestTimeout`，会让 notice 请求继承 probe 的 3 s 超时）
- 4 个 UIView 子类改为显式 `(frame: .zero)` 构造，避免
  “自定义 designated init 后不再继承 `init()`” 的编译风险：
  `AXHUDCanvasView`、`AXStatusBannerView`、`AXCaptureShield`、`AXNoticeCardView`
- `AXMenuModel` 去掉 `#if canImport(UIKit)` 包裹：它只依赖 Foundation/AXCore，
  解除后 `swift test` 在 macOS 上也能覆盖逐行持久化用例

新增：
- `reimpl/axproto/notice.py`：Python `NoticeClient`，与 Swift 版同规则
  （AXUI-V1、`ax.ui.notice`、±300 s、body ≤ 32 KiB、revision 单调）
- `axproto.codec.normalize_notice`：五字段缺省 0/""、类型错误 → 65，
  与 Swift `AXNotice.init(from:)` 的 `decodeIfPresent` 对齐
- `reimpl/tools/axcli.py`：probe/notice 命令行，支持 PEM / SPKI / PKCS#1
  三种公钥输入，`--json` 输出
- Python 测试 18 → **23**：notice 客户端 ok / stale / cache / replay /
  字段类型五条

验证：
- `python -m unittest discover -s pytests -v` → **23/23 PASS**
- `python tools/swift_syntax_check.py reimpl` → **36 files, 0 structural error**
- `axcli.py` 对本地 Mock 实跑：ok → `status=0`，denied → `status=100`

## 2026-12-10 · P1–P3 复刻实现 + 交付骨架

新增：
- `PROTOCOL.md`：probe / notice / KV 完整规格（端点、头、信封、签名、
  超时、状态码、未决项）
- `reimpl/Sources/AXCore/`：`AXProtocolConfig`、模型、状态码、时钟、`AXStore`
- `reimpl/Sources/AXTransport/`：DER、信封、RSA-PSS 验签、HTTP、
  `AXLicenseClient`、`AXNoticeClient`、`AXKVEnvelope`
- `reimpl/Sources/AXHUD/`：图层池、六原语渲染器、full/compact 几何、触摸路由
- `reimpl/Sources/AXMenu/`：7 页菜单模型、公告卡、UIKit 面板
- `reimpl/Sources/AXApp/`：启动协调器、App/SceneDelegate、HUD 宿主窗口、
  演示宿主
- `reimpl/app/`：`main.swift`、`Info.plist`、XcodeGen `project.yml`
- `reimpl/Tests/AXKitTests/`：6 个 XCTest 文件 + 已签名 fixtures
- `reimpl/pytests/test_fixtures.py`：fixture 与参考实现交叉验证
- `reimpl/tools/gen_fixtures.py`：内存生成测试密钥、签名 fixtures
- `reimpl/tools/swift_syntax_check.py`：Windows 侧结构自检
- `.github/workflows/ios.yml`：macOS `swift test`、模拟器测试、unsigned IPA
- `reimpl/README.md`、`TEST_REPORT.md`、`DIFF_REPORT.md`

修复：
- 状态码分层：字段类型/长度/JSON 结构 → 65；签名/nonce/scope/时间窗 → 100
- `AXMenuModel` 每行独立存储 key，修复滑条共用 `menuSettings` 互相覆盖
- `AXStore` 增加 `hasValue` 与 Double 存储，修复“0 值被默认值覆盖”
- notice 五字段改为可选、缺省空串（与 `FUN_10111f4e8` 的部分结论一致）
- `AXNoticeClient` 补签名长度上限检查
- `AXHUDRenderer` 文本宽度钳制，避免负宽度
- 公钥解析兼容 PKCS#1 与 SPKI：样本内嵌的是 270 B PKCS#1 RSAPublicKey，
  早期按 SPKI 解析会在 `AXLicenseClient` 初始化时失败
- `ready` 同时接受 JSON bool 与 NSNumber 0/1，对齐 `boolValue` 语义

验证：
- `python -m unittest discover -s pytests -v` → **18/18 PASS**
- `python tools/swift_syntax_check.py reimpl` → **35 files, 0 structural error**
- `project.yml` / `Info.plist` / fixtures JSON 解析通过

未完成：
- Swift/Xcode 本机编译（Windows 无工具链）→ 待 CI 首跑
- 模拟器/真机截图与触摸透传 → 待设备
- 内核符号、远程调用、HID 注入 → 设备未越狱，标记 BLOCKED

## 2026-12-10 · P0 目标识别与建档

新增：
- `TARGET_PROFILE.md`：样本哈希、Info.plist、包结构、段表、签名/权限、保护机制、
  能力面证据、1.5.3→1.6.0 差异、产品定性（含置信度）
- `PROJECT.md`：目标、边界、范围分级（MUST/SHOULD/OPTIONAL/NOT NOW/UNCONFIRMED）、
  阶段状态、ADR、验收口径
- `ARCHITECTURE.md`：原版架构推断 + 复刻分层架构 + 关键接口 + 状态机 + 帧模型
- `MODULES.md`：M001–M012 模块表（职责/证据/产物/验收/状态）
- `TODO.md`：T1–T12 可执行任务与阻塞清单

分析产物（`analysis/`）：
- `analysis/tools/macho_probe.py`：Mach-O/胖二进制载入命令、段表、cryptid、dylib
- `analysis/tools/objc_dump.py`：arm64e + chained fixups 的类/方法导出
- `analysis/tools/class_report.py`：类方法可读化
- `analysis/tools/dump_cfstr.py`：CFString（UTF-8/UTF-16）导出
- `analysis/tools/cgbi2png.py`：CgBI PNG 转标准 PNG
- `analysis/out/`：`macho_probe.json`、`objc_classes.json`、`class_report.txt`、
  `cfstrings2.txt`、`kw_strings.txt`、`string_diff.txt`、`icon60.png`、`icon76.png`

关键结论：
- 样本为 ad-hoc 签名的 arm64e 单二进制 App，冒充 `com.apple.music`，`cryptid=0`
- 自定义保护段 `__AX*` + `AXSLV001` 封条 + `AXIMANF1` 清单 + 加密字符串表
- 具备 HUD 渲染/交互、授权 probe/notice、XPF 内核符号、异常端口远程调用、HID 注入面
- 1.6.0 相对 1.5.3：服务端 IP→域名、RSA 公钥轮换、清单加头、116,224 B 差异

未完成：
- 授权请求字段级格式（待 T1 反编译）
- 菜单文案全集（待运行时）
- 内核层真机验证（待设备）
