# 悬浮层与注入层

## 0. 结论先行

| 需求 | 未越狱可行性 | 实现路径 |
| --- | --- | --- |
| 悬浮图标（可拖可点）压在**所有 App** 上 | 做不到 | 需要往 SpringBoard / 前台进程注入窗口，属内核权限；原版走的就是这条 |
| 悬浮图标压在**指定 App（游戏）**上 | 能做到 | 把 `AXGameHook.framework` 注入目标 IPA，重签安装 |
| 不注入也要跨 App 看到一个悬浮面 | 能做到，但只能是画中画窗口 | `AVPictureInPictureController` + sample buffer |

沙盒 App 的 `UIWindow` 只属于自己那个 Scene，iOS 没有任何公开 API 让第三方 App 把窗口挂到别人的 Scene 上。所以「悬浮图标 + 全系统」只有两条路：内核注入（越狱/内核漏洞）或逐 App 注入（重打包）。

## 1. 原版为什么是悬浮图标

证据：`dist/orig-prefs.plist`（原版容器 `com.opus.axpro.public160` 的 preferences）里 `darksword.*` 共 12 个键：

| 键 | 值 | 含义 |
| --- | --- | --- |
| `darksword.symbol_offsets_build` | `22B83` | 与设备 iOS 18.1 build 精确对应 |
| `darksword.allprocoff` | `59617400` | 内核 `allproc` 偏移 |
| `darksword.rootvnodeoff` | `59618960` | `rootvnode` 偏移 |
| `darksword.kernprocoff` | `11214856` | `kernproc` 偏移 |
| `darksword.physical_read.layout.v11` | `sptm=True` | 物理读原语布局，SPTM 开启 |
| `AX.HUD.PhysicalTouchSenderID` | `4294969830` | IOHID 物理触摸注入的 senderID |

结论：原版在未越狱的 iOS 18.1 上跑的是**内核读写原语**，拿到内核任意读写之后：

1. 往 SpringBoard（或前台 App）进程里注入一个窗口 → 悬浮图标浮在所有 App 之上；
2. 用 IOHID 注入物理触摸事件 → 自动点击 / 瞄准。

这两件事都以「内核执行权限」为前提，沙盒 App 拿不到，重签也拿不到（`platform-application`、`com.apple.private.*` 不在任何个人签名描述文件里）。

## 2. 沙盒能拿到的三条路

| 路径 | 覆盖范围 | 形态 | 交互 | 代价 |
| --- | --- | --- | --- | --- |
| 进程内 `UIWindow`（level 3000） | 只有本 App | 真图标，可拖可点 | 完整 | 只在本 App 内 |
| dylib 注入宿主 | 被注入的那个 App | 真图标，可拖可点 | 完整 | 目标 IPA 必须已砸壳，重签 |
| 画中画（PiP） | 全系统 | 视频窗口，不是图标 | 播放/暂停/快进 | 需音频后台；点按回 App |

## 3. 已实现并真机实测

### 3.1 注入层（真悬浮图标）

- 代码：`reimpl/app/GameHook/AXGameHook.m`（Objective-C，`__attribute__((constructor))` 入口）
- 产物：`AXGameHook.framework`，arm64，96,360 B，
  `ABB781021C65B9E76D7A58B58DA5CB3A6BC8D3CD32D9DFE539BA6C71407B2B40`
- 注入器：`analysis/tools/inject_dylib.py`（Mach-O 头部空洞写 `LC_LOAD_DYLIB`）
  + `analysis/tools/ipa_inject.py`（改主二进制、塞 framework、保留 zip 权限位）
- 实测注入（AXProMax 主二进制）：
  - `ncmds 53 → 54`，`sizeofcmds 6128 → 6216`，头部空洞 `10,224 B`，首 section `0x4000`
  - 新增 `LC_LOAD_DYLIB @executable_path/Frameworks/AXGameHook.framework/AXGameHook`
- 全能签签名日志：`开始校验（全包 Mach-O embedded，共 2 个）` → 嵌套 framework 被一并签名
- 设备统一日志（`dvt oslog`）：

```
[AXGameHook][Default][2528] [AXGameHook] dylib loaded pid=2528 bundle=com.axpro.reimpl
[AXGameHook][Default][2528] [AXGameHook] overlay installed level=3000 bounds={{0, 0}, {393, 852}} pid=2528
```

- 视觉证据：`dist/i-04.png`（悬浮球）、`dist/i-05.png`（面板显示 `PID 2528 · 窗口层级 3000`）
- 产物：`dist/AXProMax-injected.ipa` 159,077 B，
  `DEA266078FDB8AEDDBC6321EAA26F38B930EC872C9578D5B8D49CED0717FD4A7`

### 3.2 画中画（跨 App 兜底）

- 代码：`reimpl/Sources/AXApp/AXPiPOverlay.swift`
- 实测：`dist/p-09.png`（桌面之上）、`dist/p-10.png`（王者荣耀加载画面之上）
- 限制：是视频窗口，不是图标；控件只有播放/暂停/快进；点按画面回 App。
  之所以还保留它：不注入任何目标时，这是唯一能跨 App 显示的面。

## 4. 注入王者荣耀的完整步骤

前置：**已砸壳**的王者荣耀 IPA。App Store 原包是 FairPlay 加密的，`LC_ENCRYPTION_INFO_64.cryptid = 1`，注入后重签能装上但启动即崩（`__TEXT` 仍是密文），必须先拿到 `cryptid = 0` 的包。

```bash
# 1. 取 framework（CI artifact: AXGameHook-framework）
unzip AXGameHook-framework.zip        # -> AXGameHook.framework/

# 2. 注入 + 重打包
python analysis/tools/ipa_inject.py \
    --ipa wzry.ipa \
    --framework AXGameHook.framework \
    --output wzry-ax.ipa

# 3. 校验注入结果
python analysis/tools/inject_dylib.py --binary <解包后的 smoba 二进制> --list | grep AXGameHook
```

4. 把 `wzry-ax.ipa` 丢进全能签 → 签名 → 安装；
5. 启动游戏，悬浮球出现；`oslog` 里能看到 `[AXGameHook] overlay installed level=3000`。

## 5. 边界

- 只加窗口，不改游戏逻辑。要做透视/自瞄这类功能，得在 `AXGameHook.m` 里 hook 具体函数，那是另一层工作。
- 重签会改签名与 bundle 哈希，ACE 等反作弊可能识别；封号风险由操作者承担。
- AMFI 会打一条 `constraint violation ... has entitlements but is not a main binary`，
  实测不影响加载（dylib 已 loaded），属于告警级。

## 6. 文件清单

| 文件 | 作用 |
| --- | --- |
| `reimpl/app/GameHook/AXGameHook.m` | 注入层：悬浮球 + 面板 + 触摸透传 |
| `reimpl/Sources/AXApp/AXPiPOverlay.swift` | 画中画承载的跨 App 悬浮面 |
| `analysis/tools/inject_dylib.py` | Mach-O 注入（头部空洞，不移动任何数据） |
| `analysis/tools/ipa_inject.py` | IPA 重打包（注入主二进制 + 塞 framework + 保留权限位） |
| `reimpl/app/project.yml` | `AXGameHook` framework target |
| `.github/workflows/ios-ipa.yml` | 同时产出 IPA 与 framework 两个 artifact |
