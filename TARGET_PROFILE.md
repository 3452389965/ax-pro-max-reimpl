# TARGET_PROFILE — AX Pro Max v1.6.0

> 本文只记录**本机实测得到**的事实。每条结论带证据路径与置信度。
> 运行时行为一律标 `[运行时未验证]`，不把静态可见当成已发生。

## 1. 样本基本信息

| 项目 | 值 | 证据 |
| --- | --- | --- |
| 文件 | `AX Pro Max_v1.6.0.ipa` | 工作区根目录 |
| 大小 | 18,901,473 B | `Get-Item` |
| MD5 | `11152f7982682d3b9f39c183c9951004` | 实测 |
| SHA-1 | `ce58a92b924f8f409e3e7179919a48b6212566f6` | 实测 |
| SHA-256 | `cc63f8e145ba23f84b99f900aba70c69e43ea25fbc0a5defdaed35fe06392bb5` | 实测 |
| 容器 | ZIP（`50 4b 03 04`），7 个条目 | `analysis/tools` 实测 |
| 主二进制 | `Payload/Tips.app/Tips`，34,543,248 B | 解包 |
| 二进制 SHA-256 | `0e491ee8d25696f060fcd80d6973a8eec99ff7b5acfaa4dfff03edd329c5d0e4` | 实测 |
| Mach-O UUID | `0ec0b5c2-793b-31be-8546-1527ad4b49f9` | `LC_UUID` |

## 2. 应用元数据（Info.plist，bplist00）

| 键 | 值 | 说明 |
| --- | --- | --- |
| CFBundleDisplayName | `AX Pro Max` | 对外名称 |
| CFBundleName / Executable | `Tips` | 马甲 |
| CFBundleIdentifier | `com.apple.music` | **冒充系统音乐**，非真实归属 |
| CFBundleShortVersionString | `1.6.0` | 版本 |
| CFBundleVersion | `1` | build |
| MinimumOSVersion | `16.5.1` | 最低系统 |
| DTPlatformVersion / SDK | `18.0` / `iphoneos18.0` | Xcode 16.0（`DTXcode 1600`） |
| UIRequiredDeviceCapabilities | `arm64e` | 只允许 arm64e 设备 |
| UIBackgroundModes | `audio`, `background-processing`, `background-fetch` | 后台保活面 |
| UIAppFonts | `Rajdhani Bold.otf` | 游戏风字体 |
| UISceneDelegateClassName | `ZeqcgKhNvh` | 随机化类名，二进制中确实存在 |
| UILaunchStoryboardName | `LaunchScreen` | **包内无该资源**（仅 7 个文件） |
| NSAppTransportSecurity | 空 `NSExceptionDomains` | 未开任意明文 |

## 3. 包结构（7 个条目，无 Framework / 无插件 / 无 mobileprovision）

| 路径 | 大小 | 角色 |
| --- | --- | --- |
| `Payload/Tips.app/Tips` | 34,543,248 | 主程序（全部逻辑静态链接） |
| `Payload/Tips.app/Assets.car` | 1,485,311 | 资源目录（BOMStore，压缩） |
| `Payload/Tips.app/Rajdhani Bold.otf` | 26,324 | 字体 |
| `Payload/Tips.app/Info.plist` | 1,848 | 配置 |
| `Payload/Tips.app/AppIcon60x60@2x.png` | 14,409 | CgBI PNG |
| `Payload/Tips.app/AppIcon76x76@2x~ipad.png` | 21,710 | CgBI PNG |
| `Payload/Tips.app/_CodeSignature/CodeResources` | 2,690 | 资源封条 |

## 4. Mach-O 结构

- 类型：thin `MH_EXECUTE`（`0xfeedfacf`），`cputype 0x0100000c`，`cpusubtype 0x80000002` → **arm64e**
- `ncmds = 44`，`sizeofcmds = 0x2138`，`LC_SYMTAB` 存在但 `nsyms = 0`（符号表被清空）
- `LC_MAIN` / `LC_CODE_SIGNATURE` 的 `cmdsize` 为 16（非 Apple 标准 24）→ 载入命令被重写过
- `LC_ENCRYPTION_INFO_64`：`cryptoff 0x4000`，`cryptsize 0xcfc000`，**`cryptid = 0`**（已解密）
- 依赖 21 个系统库：UIKit、Foundation、CoreGraphics、CoreFoundation、CFNetwork、IOSurface、IOKit、Security、SystemConfiguration、QuartzCore、MobileCoreServices、AVFoundation、AVFAudio、Metal、MetalKit、BackBoardServices、libcompression、libz、libobjc、libc++、libSystem

### 段表（关键）

| 段 | vmaddr | 文件偏移 | 大小 | 说明 |
| --- | --- | --- | --- | --- |
| `__TEXT` | 0x100000000 | 0x0 | 0xd00000 | 主代码，`__text` 0xccc934（13.4 MB） |
| `__DATA_CONST` | 0x100d00000 | 0xd00000 | 0x8000 | ObjC 元数据 |
| `__DATA` | 0x100d08000 | 0xd08000 | 0x354000 | 含 `__axseal`(0x90)、`__axresid`(0x20)、`__data`(0x34c778) |
| `__AXOLD` | 0x1010dc000 | 0x105c000 | 0x34000 | 自定义段（只读） |
| `__AXTEXT` | 0x101110000 | 0x1090000 | 0x24000 | 受保护模块代码 + 加密字符串 |
| `__AXCONST` | 0x101134000 | 0x10b4000 | 0x54000 | 含 `__ax_manifest` 0x50030 |
| `__AXDATA` | 0x101188000 | 0x1108000 | 0x4000 | 受保护模块数据 |
| `__AXPAD` | 0x10118c000 | 0x110c000 | 0xfc8000 | 16.5 MB 填充/载荷，未定性 |
| `__LINKEDIT` | 0x102154000 | 0x20d4000 | 0x1d690 | 含签名 SuperBlob |

## 5. 签名与权限

- `LC_CODE_SIGNATURE`：offset `0x20dc530`，size `0x15160`，SuperBlob `0xfade0cc0`，5 个 blob：
  CodeDirectory / Requirements / Entitlements / DER Entitlements / CMS
- CodeDirectory `flags = 0x2` → **ad-hoc 签名**；ident `com.apple.music`；hashType 2（SHA-256）
- Entitlements：
  - `application-identifier = AXZQ149DEV.com.apple.music`
  - `com.apple.developer.team-identifier = AXZQ149DEV`
  - `keychain-access-groups = [AXZQ149DEV.com.apple.music]`
- 无 `embedded.mobileprovision`，无 `get-task-allow` → 侧载/自签分发形态

## 6. 保护机制（已确认 / 疑似）

| 机制 | 判定 | 证据 |
| --- | --- | --- |
| 自定义 Mach-O 段（AX 系） | 已确认 | `__AXOLD/__AXTEXT/__AXCONST/__AXDATA/__AXPAD` |
| 封条 `AXSLV001` v2 | 已确认 | `__axseal`：magic + ver=2 + len=0x47 + 32B SHA-256 + DER ECDSA(P-256) 签名 0x45B |
| 清单 `AXIMANF1` v1 | 已确认 | `__ax_manifest`：magic + ver=1 + count=43 + 表偏移 0x2128/0x2148 + 43×16B 条目 |
| 资源标识 `__axresid` | 已确认 | 32B：`33168dae920eee3d4e47133865914c8fca6b2e6237bd55b03a9f17d62b3172e4`，与 `__AXTEXT` 中 `resource_id` 字符串一致 |
| 字符串加密 | 已确认（数据层） | `__AXCONST,__cfstring` 的 172 个条目中，flags=0x7c8 却解不出 UTF-8（如 0x1011353a0 长度 50 → 随机字节），指向 `__AXTEXT` 的密文；`__DATA,__data` 熵 6.48 |
| 符号表清除 | 已确认 | `LC_SYMTAB nsyms = 0` |
| 类名/选择器随机化 | 已确认 | 26 个可解析类中 17 个为随机名（如 `BYG6trFgTr5X` 95 方法、`Qv8Kp2ZmR5` 52 方法） |
| 反调试（ptrace/sysctl） | 未发现 | 导入表与字符串均未见 `ptrace`/`sysctl` 相关调用；不排除运行时自检 |
| 完整性自校验 | 疑似 | `__ax_manifest` 的 43 条 (offset,size,stream_offset,flags) 表 + 封条签名；语义 `[运行时未验证]` |
| `__AXPAD` 载荷 | 未定性 | 16.5 MB，熵未测出明文结构；不排除纯占位（对齐/膨胀） |

## 7. 能力面证据（静态）

### 7.1 授权 / 网络

| 证据 | 位置 |
| --- | --- |
| `https://%s/api/v1/client/probe?app_key=%s&nonce=%@` | `__AXTEXT,__cstring` |
| `https://%s:%d/api/v1/client/notice?nonce=%@` | 同上 |
| `/api/v1/app/`、`/api/v1/client/probe` | 同上 |
| 头：`X-App-Key` / `X-Version` / `X-Protocol-Version` / `X-Body-SHA256` | 同上 |
| 协议标：`AXNET-V1` / `AXUI-V1` / `KVREQ-V3` / `KVRESP-V1` / `KVLAUNCH-V1` | 同上 |
| 域名：`spacex.xiaoyu.blog`（2 处 ADRP+ADD 引用：VA `0x10111aeec`、`0x10111d28c`）；内网 `api.axpro.local`；IP `38.34.15.91`；代理 `192.168.65.1` | 同上 |
| 字段：`app_key` `nonce` `payload` `signature` `schema` `scope` `issued_at` `challenge` `card_code` `resource_id` `resource_key` | 同上 |
| RSA-2048 公钥（base64，`MIIBCgKCAQEA4ER3...`，DER 270 B = PKCS#1 RSAPublicKey） | 同上；1.5.3 为另一把（已轮换） |
| ECDSA P-256 设备密钥：`SecKeyCreateRandomKey` + `kSecAttrKeyTypeECSECPrimeRandom` + `kSecKeyAlgorithmECDSASignatureMessageX962SHA256` | 导入 + 常量 |
| RSA-OAEP / RSA-PSS：`kSecKeyAlgorithmRSAEncryptionOAEPSHA256` / `RSASignatureMessagePSSSHA256` | 常量 |
| PBKDF2：`_CCKeyDerivationPBKDF` | 导入 |
| `AXZQFakeServer` / `AXZQURLProtocol` / `AXZQBundleEnumerator` | `__AXTEXT` 类名 |

### 7.2 HUD / 交互

| 证据 | 含义 |
| --- | --- |
| `AXHUDCoreAnimationRenderer`（29 方法：line/rect/circle/arc/text/image + `beginFrameWithBounds:contentsScale:` / `endFrame`） | CoreAnimation 图层绘制引擎 |
| `AXHUDReusableLayerPool`（`dequeueLayerOfClass:hostLayer:time:`） | 图层池，按帧复用 |
| `AXHUDMenuRootViewController`、`BYG6trFgTr5X`（95 方法，含 `tabs`/`themeTab`/`switch`/`slider`/`expiryLabel:`） | 菜单容器 + 主面板 |
| `gdr2sae1a`（Metal，`heroTextureUsage` / `skillTextureUsage` / `heroID`） | 英雄/技能纹理渲染 |
| `omfhghy34` / `mjh763hgxc`：`_isSecure`、`_isSystemWindow`、`_ignoresHitTest` | 覆盖在游戏之上的安全窗口 |
| `STPendingTouchAction`、`beginHUDSyntheticInteractionForPointerID:`、`AXHUD.CaptureToggle` | 触摸合成/透传 |
| `hudApplyFullScreenGeometry` / `hudApplyCompactGeometry` / `hudReconcileInteractionGeometry` | 横竖屏几何过渡 |
| `AX.HUD.MenuTheme.v1` / `AX.HUD.Theme.Track.%lu` / `AX.HUD.ReleaseNotes.1.6.0` / `AX.Opus.LaunchNotice.Card.1.6.0` | 主题、公告、更新日志 |

### 7.3 内核 / 跨进程

| 证据 | 含义 |
| --- | --- |
| `libgrabkernel2` 全套错误串 + `https://api.appledb.dev/ios/...` | kernelcache / BuildManifest 下载器 |
| `libpartial` + ZIP64 错误串 | HTTP Range 局部解包 |
| `kernelSymbol.*` / `kernelGadget.*` / `kernelStruct.*` / `xpf_find_*` | XPF 符号定位（含 `kcall_return`、`pacda`、`exception_return_after_check`） |
| `pmap_pin_kernel_pages` / `ppl_enter` / `ppl_trust_cache_rt` / `pmap_image4_trust_caches` | PPL/SPTM 相关符号集 |
| `Qv8Kp2ZmR5`（52 方法）：`thread_set_exception_ports`、`thread_set_state`、`mach_msg`、`trojanMem`、`callThreadAddr`、`vC3tH8qM2w:timeout:exceptionPort:lrMarker:functionName:functionPointer:args:argCount:` | 异常端口劫持线程 + 远程函数调用 |
| `_IOHIDEventSystemClientActivate`、`_BKSHIDEventRegisterEventCallback` | HID 事件注入面 |

### 7.4 反检测

| 证据 | 含义 |
| --- | --- |
| `/.jbroot-`、`roothideinit.dylib`、`libroothide.dylib`、`roothidepatch.dylib`、`/usr/lib/systemhook-` | RootHide 越狱隐藏识别 |
| `DYLD_INSERT_LIBRARIES`、`/usr/lib/SystemHook-vphone.dylib` | 注入/环境探测 |
| `libsigninfix.dylib`、`libcamfix.dylib`、`libvphoneattitude.dylib` | vphone 环境相关修复库名 |
| `_UIScreenCapturedDidChangeNotification`、`isCaptured`、`AX.Capture.NativeLayerPending` | 录屏检测/采集 |
| `AXZQ149.TestDeviceIdentifier`、`AXZQ149DEV.com.apple.music` | 测试设备与团队标识 |

## 8. 版本对比（1.5.3 → 1.6.0）

对照样本：`ipa-破解版归档/AX Pro Max_1.5.3_纯净版.ipa`（主二进制同为 34,543,248 B，
SHA-256 `6192e0f8...`）

| 项 | 1.5.3 | 1.6.0 |
| --- | --- | --- |
| 二进制差异 | — | **116,224 B / 118 段**（集中在 `__AXTEXT` 与载入命令） |
| 服务端 | `156.238.241.71`（硬编码 IP） | `spacex.xiaoyu.blog`（域名） |
| RSA 公钥 | `MIIBCgKCAQEArNxFblMVkJoS...` | `MIIBCgKCAQEA4ER3NIDBhc2...`（**已轮换**） |
| 清单 | 无 `AXIMANF1` 头（表直接起始） | 新增 0x20 字节 `AXIMANF1` 头 |
| 封条 | `AXSLV001` v2，hash `bb46cd46…` | **完全相同**（封条未随版本变） |
| 版本串 | `AX.Opus.LaunchNotice.Card.1.5.3` | `…Card.1.6.0` |
| 测试 UUID | `A1B2C3D4-E5F6-4A7B-8C9D-0E1F2A3B4C5D` | 已移除 |

判读：1.6.0 是**授权面重构 + 服务端迁移**（IP→域名、密钥轮换、清单加头），
不是纯版本号变更。主代码段 `__text`（0x4000–0xcd0934）**零字节差异**，
改动集中在 `__AXTEXT`（受保护模块）与载入命令/展开表。

## 9. 产品定性（置信度分级）

| 结论 | 置信度 | 依据 |
| --- | --- | --- |
| 这是 MOBA 类（王者荣耀系）对局信息 HUD / 辅助工具 | 高（静态） | `heroTextureUsage`/`skillTextureUsage`/`heroID` + HUD 菜单 + 触摸合成；同族样本 KogPro/SpaceX |
| 具备内核符号定位与跨进程调用能力 | 高（静态） | XPF 符号表 + 异常端口线程 + `vm_read_overwrite` 类原语 |
| 具备卡密/授权链路 | 高（静态） | probe/notice 端点、`card_code`、`challenge`、RSA/ECDSA |
| 菜单文案运行时下发或加密存储 | 中高 | 全二进制无 CJK 明文；`__AXTEXT,__ustring` 为密文；有 notice/release notes 通道 |
| `__AXPAD` 是加密载荷 | 低 | 仅凭 16.5 MB 体积推测，未解出结构 |
| 具体游戏内存偏移 | 无法确认 | 静态未见游戏特征串，需运行时 |

## 10. 证据索引（本机可复现）

| 产物 | 路径 |
| --- | --- |
| 解包（1.6.0 / 1.5.3） | `analysis/extracted/`、`analysis/extracted_153/` |
| Mach-O 载入命令 | `analysis/out/macho_probe.json` |
| 类/方法全量 | `analysis/out/objc_classes.json`、`analysis/out/class_report.txt` |
| CFString 导出 | `analysis/out/cfstrings2.txt` |
| 关键字串 | `analysis/out/kw_strings.txt` |
| 版本串差 | `analysis/out/string_diff.txt` |
| 工具 | `analysis/tools/{macho_probe,objc_dump,class_report,dump_cfstr,cgbi2png}.py` |
