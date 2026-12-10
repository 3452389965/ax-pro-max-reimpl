# MEMORY · AX Pro Max 复刻

## 2026-12-11 · 跨应用悬浮窗 + 注入层落地

- 设备已装 `dist/AXProMax-injected.ipa`（159,077 B / `DEA266…7FD4A7`），
  全能签签名日志 `全包 Mach-O embedded，共 2 个`。
- 注入链路已验证：`inject_dylib.py` 改主二进制（ncmds 53→54，空洞 10,224 B），
  `ipa_inject.py` 塞 framework；设备日志
  `[AXGameHook] dylib loaded pid=2528` +
  `[AXGameHook] overlay installed level=3000 bounds={{0,0},{393,852}}`。
- 悬浮图标形态（真图标、可拖、点按开面板）来自注入层 `AXGameHook`；
  跨 App 形态只能是 PiP 视频窗口（`AXPiPOverlay`），两者同时存在时
  PiP 窗口会盖住注入面板上半部分 —— 演示/截图前先关掉「跨应用悬浮窗」。
- 证据文件：`dist/p-09.png`（桌面 PiP）、`dist/p-10.png`（王者荣耀之上 PiP）、
  `dist/i-04.png`（注入球）、`dist/i-05.png`（注入面板 PID/层级）。
- 下一步阻塞：王者荣耀注入需要已砸壳的 `com.tencent.smoba` IPA
  （`LC_ENCRYPTION_INFO_64.cryptid = 0`）；未解密包注入后启动即崩。

## 2026-12-11 · 真机定位「点不动」并修复

- 设备已连：UDID `00008130-0014356C228A001C`，iOS 18.1。
- 实测 `com.axpro.reimpl` 的 `ax.license.status = 60` → probe 超时 →
  `toggleMenu()` 被 `guard phase.isReady` 拦掉。这就是「点击没反应」。
- 服务端 `spacex.xiaoyu.blog → 62.3.24.56`，PC/设备都 10 s 超时。
- 原版仍可用 → 1.6.0 是公益版：容器里 `AX.UI.RemoteNotice.Public160.v1`
  公告明文「输入任意非空卡密即可激活」。
- 原版还带内核态：`darksword.*` 12 键（kernelcache、22B83 符号偏移、
  allprocoff/rootvnodeoff/kernprocoff、physical_read layout v11、sptm=True）
  + `AX.HUD.PhysicalTouchSenderID=4294969830` → 未越狱跑内核读写 + 物理触摸注入。
- 应用用途：`Cache.db` 69 条全是 `game.gtimg.cn/.../heroimg/<id>.jpg`，
  即王者荣耀英雄头像 → HUD 是英雄数据助手。
- 已修：卡密激活页 + `.offline` 降级，probe 失败不再挡菜单。
  构建 48617700016，IPA `dist/AXProMax-fix4.ipa`，
  SHA-256 `FEE7B928…A99CA7`，已写进全能签库 `AXProMax-fix4.ipa`。
- 待用户：全能签里签名安装 fix4，然后点「切换 HUD 菜单」验证。

## 2026-12-11 · 资源容器定性（离线）

- `__AXPAD` 实测 = `0x7a9000` 密文（块熵 7.997）+ `0x81e000` 零填充，
  不是 16.5 MB 整块密文；对 `0x10118c000` 的静态 ADRP 引用 0 处。
- `__ax_manifest`：头 `AXIMANF1` ver1 count43（43 不可信），
  实际 12 B 步长索引 1309 条，id `0x5d06..0x6222`，target `0xd3dd50..0x1029920`，
  每条指向 32 B 头（`0x1bf`/`0xc0156ae1` 恒定，+0x08 长度 1992..2000）。
- `__axseal` build = `bb46cd46…daf6`，`__axresid` = `33168dae…72e4`，
  与 `__AXTEXT,__cstring` 同值十六进制串、与 KV 字段 `build`/`resource_id` 同名。
- 两个 32 B 常量当 AES-256 密钥试 CBC/CTR/ECB 全不中 → 是请求字段，不是资源密钥。
- 资源密钥只能来自授权会话（卡密 + resource_id + 服务端 KV）。
- 设备仍断开：`pymobiledevice3 usbmux list` → `[]`。抓包与容器拉取都做不了。

## 2026-12-11 · 真机验证收尾

### 设备与链路
- iPhone16,1 / iOS 18.1 (22B83) / 未越狱 / UDID 00008130-0014356C228A001C
- 构建：GitHub Actions `ios-ipa.yml`（macos-15 arm64），仓库 3452389965/ax-pro-max-reimpl，token4
- 签名：全能签 signall.nuosike.sign，证书 `iPhone Distribution: James Walker (BN9FBSM8L6)`

### 本次结论（已验证）
- 新 IPA（commit `dbc252f`，run 48603951697）：122,750 B，SHA-256 `6D7605A5…E6B2`
- 主二进制 328,368 B，SHA-256 `BB9A9940…EB9E`；含 `ax.notice.dismissed`，无 `AX HUD` 字符串
- 真机复验：无 HUD 标题、无十字线、公告 OK 立即消失、`ax.notice.dismissed=3`、
  SIGKILL 重启公告不再出现
- 截图：`dist/device-fix3-launch.png` / `device-fix3-notice-ok.png` / `device-fix3-relaunch.png`

### 关键坑（已定位）
- 全能签按库条目 `fileId` 缓存解包快照：同名覆盖 `Resources/IPA/AXProMax-unsigned.ipa`
  后，`Library/Caches/AllInSign/Unzip/27e7c060-…__ais_pkgsnap` 仍是旧二进制
  （`2EE7972A…`），DB `sizeBytes=121873` 未更新 → 装出来还是旧 UI
- 解法：新文件名写入库目录（`AXProMax-fix2/fix3.ipa`），生成新 fileId，强制重新解压

### 待办
- [ ] 真机验证：菜单外点击落到宿主、旋转不越界（TEST_REPORT §7.6 未覆盖）
- [ ] 可选：`FUN_10111f4e8` notice 五字段长度上限；M009 录屏遮挡
- [ ] P4 内核/HID 仍 BLOCKED（未越狱）

### 工具备忘
- 截图：`pymobiledevice3 developer dvt screenshot`
- 触摸：`developer core-device hid tap/drag`（0..1 归一化）
- 写文件：`developer core-device write-file appDataContainer … --identifier signall.nuosike.sign`
- 全能签：签名日志页 → 立即签名 → 系统弹窗「安装」→「返回」
