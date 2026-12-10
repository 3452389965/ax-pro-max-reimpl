# PROTOCOL — AX Pro Max 授权/公告协议（静态还原）

> 证据等级：本文所有端点、字段、校验规则均来自 1.6.0 主二进制 `__AXTEXT` 段的反编译，
> 每条给出函数地址与字符串 VA。未在真机抓包验证的部分单独标注 `[运行时未验证]`。
> 反编译产物：`analysis/out/decomp_at.txt`、`analysis/out/decomp_kv.txt`；
> 字符串/CFString 映射：`analysis/out/cfstr_xref.txt`、`analysis/out/ptr_scan2.txt`。

## 1. 总览

```
App 启动
  └─ probe（同步，4s 上限）            → 授权/就绪状态（0/60/65/100）
  └─ notice（异步，成功后落盘）        → 公告卡（revision/title/badge/content/button）
  └─ KV（KVRESP-V1 / KVLAUNCH-V1）    → 远程配置块（base64，RSA-PSS 验签后缓存）
```

三条通道共用同一套信封：

```
{
  "nonce":     "<32 hex>",
  "payload":   "<JSON 字符串>",
  "signature": "<base64(RSA-PSS-SHA256)>"
}
```

签名对象不是 JSON 本身，而是**带协议前缀的换行拼接文本**：

```
probe : "AXNET-V1\n" + payload + "\n" + nonce
notice: "AXUI-V1\n"  + payload + "\n" + nonce
```

证据：`0x101135500` = `AXNET-V1\n%@\n%@`（长度 14），`0x101135980` = `AXUI-V1\n%@\n%@`（长度 14），
分别在 `FUN_10111b3a8`（probe 响应校验）与 `FUN_10111effc`（notice 响应校验）中作为
`stringWithFormat:` 的格式串，随后 `dataUsingEncoding:4` 交给
`SecKeyVerifySignature(kSecKeyAlgorithmRSASignatureMessagePSSSHA256, …)`。

## 2. 传输层（请求拦截器）

`FUN_101116c7c`（`__AXTEXT`，0x101116c7c–0x10111763c）是 NSURLProtocol 风格的请求重写器：

1. 读取 `HTTPBody` / `HTTPBodyStream`（上限 `0x100000` = 1 MiB；超限报
   `request body too large`，状态 413/0x19d）。
2. 计算 body 的 SHA-256，转 64 位小写 hex（`%02x` × 32）。
3. 写入/校验 `X-Body-SHA256`；与已有值不一致时抛
   `Signed request body mismatch`（状态 400）。
4. 强制 `scheme = https`、`host = spacex.xiaoyu.blog`、`port = 443`。
5. 补默认头：

| Header | 值 | 证据 |
| --- | --- | --- |
| `X-App-Key` | `ak_opus_card_152_20261101` | `0x101134e00` / `0x101134f40` |
| `X-Version` | `1.4.1` | `0x101134f60` / `0x101134f80` |
| `X-Protocol-Version` | `3` | `0x101134fc0` / `0x101134fa0` |
| `User-Agent` | `Tips/1 CFNetwork/1496.0.7 Darwin/23.5.0` | `0x1011353c0` |
| `Accept` | `application/json` | `0x101135400` / `0x101135420` |
| `Cache-Control` | `no-cache` | `0x101135440` / `0x101135460` |

6. `Content-Length` / `Transfer-Encoding` 置空后交给 `NSURLSession`（超时 20s）。
7. 若全局开关 `0x10118890f0 == 1`，注入代理字典（`192.168.65.1` 一组键，
   `HTTPProxy/HTTPPort/HTTPSProxy/HTTPSPort/…`），即“假服务器”调试模式。

## 3. probe（授权探针）

### 3.1 请求

构造：`FUN_10111ae34`（0x10111ae34–0x10111b344）

```
GET https://<host>/api/v1/client/probe?app_key=<app_key>&nonce=<nonce>
```

格式串 `0x1011353a0` = `https://%s/api/v1/client/probe?app_key=%s&nonce=%@`（长度 50）。

- `nonce`：`NSUUID.UUIDString` 去掉 `-`，32 个 hex 字符（`stringByReplacingOccurrencesOfString:@"-" withString:@""`）。
- `host` / `app_key`：默认 `spacex.xiaoyu.blog` 与 `ak_opus_card_152_20261101`（`0x10113085d`、`0x101130703`）。
- 方法：GET；无 body；请求超时 3s，资源超时 4s（`0x4008000000000000` / `0x4010000000000000`）。
- 同步等待：`dispatch_semaphore_wait` 4s；超时即状态 60。

### 3.2 响应

校验：`FUN_10111b3a8`（0x10111b3a8–0x10111bb54）

HTTP 层：

1. `NSHTTPURLResponse` 且 `statusCode == 200`。
2. `URL.scheme == "https"`、`URL.host == "spacex.xiaoyu.blog"`、`URL.path == "/api/v1/client/probe"`。
3. body 长度 `<= 0x2000`（8192）。
4. body 必须是 JSON object，且 **恰好 3 个 key**。

信封层：

| key | 类型/约束 | 校验 |
| --- | --- | --- |
| `nonce` | string，长度必须 `== 32` | 与本次请求 nonce 全等 |
| `payload` | string，`<= 0x1000`（4096） | 作为 JSON 再解析 |
| `signature` | string，`<= 0x400`（1024） | base64 解码后验签 |

验签：

```
SecKeyVerifySignature(
    embeddedKey,
    kSecKeyAlgorithmRSASignatureMessagePSSSHA256,
    UTF8("AXNET-V1\n" + payload + "\n" + nonce),
    base64_decode(signature),
    NULL)
```

payload（JSON object，**恰好 5 个 key**）：

| key | 类型 | 规则 |
| --- | --- | --- |
| `schema` | 整数（`NSConstantIntegerNumber`） | 只校验类型，不校验数值 |
| `scope` | string | 必须等于 `ax.transport.probe`（`0x101135560`） |
| `app_key` | string | 必须等于 `ak_opus_card_152_20261101`（`0x101134e00`） |
| `ready` | bool（NSNumber） | `boolValue` 必须为真 |
| `issued_at` | number（epoch 秒） | `abs(now - issued_at) <= 120.0` |

### 3.3 状态码

`FUN_10111ae34` 把结果写入 `0x1011888f90`（int），并由 `FUN_10111b3a8` 写
`*(param_1+0x30)->+0x18`：

| 值 | 含义 | 触发点 |
| --- | --- | --- |
| `0` | 成功 | 全部校验通过 |
| `60` (0x3c) | 超时 | 信号量 4s 超时；或 `NSURLErrorTimedOut (-1001)` |
| `65` (0x41) | 传输/格式错误 | 非 200、非 JSON、长度越界、字段类型不符 |
| `100` (0x64) | 拒绝 | 验签失败、nonce 不匹配、scope/app_key 不符、ready=false、时间窗越界 |

复刻实现的映射：`AXProtocolError.payloadType` / `.malformedEnvelope` /
`.http` / `.transport` / `.key` → 65；`.badSignature` / `.nonceMismatch` /
`.payload` → 100；`.timedOut` → 60。Python `EnvelopeError.status` 同规则。

注意：复刻版为本地 Mock 增加了 `AXProtocolConfig.scheme`（默认 `https`），
`.mock(...)` 用 `http`。原版 `FUN_101116c7c` 强制 https + host 白名单的行为
已记录在本节，复刻版在默认配置下保持一致。

## 4. notice（公告）

### 4.1 请求

构造：`FUN_10111d184`（0x10111d184–0x10111d440）

```
GET https://<host>:<port>/api/v1/client/notice?nonce=<nonce>
```

格式串 `0x101135860` = `https://%s:%d/api/v1/client/notice?nonce=%@`（长度 43）。

- 单次触发（`0x1011889352` 守卫），非主线程时先 `dispatch_async(main)`。
- 请求超时 4s，session 配置 5s。
- 成功后回调块 `0x10111ec6c` → `FUN_10111effc`。

### 4.2 响应

校验：`FUN_10111effc`（0x10111effc–0x10111f448）

1. body `<= 0x8000`（32768），JSON object，**恰好 3 key**。
2. `nonce` 为 string 且长度 `== 32`，与请求 nonce 全等。
3. `payload` string `<= 0x6000`（24576）；`signature` string `<= 0x400`。
4. 验签：`RSA-PSS-SHA256(UTF8("AXUI-V1\n" + payload + "\n" + nonce))`。
5. payload 为 JSON object：

| key | 类型 | 规则 |
| --- | --- | --- |
| `schema` | 整数 | 仅类型校验 |
| `scope` | string | 必须等于 `ax.ui.notice`（`0x1011359a0`） |
| `issued_at` | number | `abs(now - issued_at) <= 300.0` |
| `notice` | object | 交给 `FUN_10111f4e8` 应用 |

`notice` 对象字段（字符串常量证据：`revision 0x101135880`、`title 0x1011358a0`、
`badge 0x1011358c0`、`content 0x101135900`、`button 0x101135940`）：

```
{
  "revision": <int>,        // 递增版本，用于去重/缓存
  "title":    "<string>",
  "badge":    "<string>",   // 角标文案
  "content":  "<string>",   // 正文
  "button":   "<string>"    // 按钮文案
}
```

字段的必填/可选与长度上限在 `FUN_10111f4e8` 内逐项校验 `[部分未验证]`；
复刻实现按“全部可选、缺省空串”处理，并保留 revision 单调性判断。

## 5. KV 通道

### 5.1 响应信封

`FUN_101114c4c` 是 `SecKeyVerifySignature` 的包装：当算法为 RSA-PSS 且待验数据以
ASCII 头 `KVRESP-V1\n` 或 `KVLAUNCH-V1\n` 开头时：

1. 先执行原始验签（公钥同上）。
2. 验签通过后，取第 12 字节起的 base64 文本解码，长度 `<= 0x4000`（16384）。
3. 解码结果写入全局缓冲 `0x1011892e0`（长度 `0x1011892e8`），供配置模块读取。

字节级证据：`*plVar3 == 0x562d50534552564b` = `KVRES` + `P`，`0xa31` = `\n1`；
`0x48434e55414c564b` = `KVLAUN`，`0x0a31562d` = `\n1-V`。

### 5.2 请求信封

`FUN_101114a60` 是 ECDSA 签名包装：

- 仅当密钥支持 `kSecKeyAlgorithmECDSASignatureMessageX962SHA256` 时介入。
- 把待签数据按 `\n` 切成 8 段；要求：
  - 段 0 == `KVREQ-V3`
  - 段 2 包含 `/api/v1/app/`
  - 段 3 == `ak_131ac113-bc18-4f18-9`
- 把段 3 替换为 `ak_opus_card_152_20261101`，重新以 `\n` 拼接后签名。

`[部分未验证]`：其余 5 段的语义（时间戳、随机数、路径、body 摘要等）尚未定位到
构造点；复刻实现保留 8 段结构并把未定位段作为透传字段。

## 6. 密钥与算法

| 项 | 值 |
| --- | --- |
| 响应验签 | RSA-2048，公钥 DER 270 B（**PKCS#1 RSAPublicKey**，非 SPKI），`e=65537` |
| 公钥 DER SHA-256 | `106c35ca5b8f2396ebeaad8f93aae31adbd06466e7c74e54ce6ce3db0c647534` |
| 模数 SHA-256 | `d9921b27cb1a93a744d026117faed19aa13de8300cf82185079d2d2b6a69687a` |
| 签名算法 | `kSecKeyAlgorithmRSASignatureMessagePSSSHA256`（PSS / MGF1-SHA256 / salt=32） |
| 设备密钥 | ECDSA P-256（`kSecAttrKeyTypeECSECPrimeRandom`），X9.62 SHA-256 |
| 设备私钥存储 | Keychain，`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` |
| KDF | PBKDF2（`CCKeyDerivationPBKDF`）`[参数未定位]` |

内嵌公钥原文（base64，360 字符，`0x101135240`）：

```
MIIBCgKCAQEA4ER3NIDBhc2HT2Ts4LkA959xUktn7bGL8wOJZBhXkHXQ12Bzivf6SVX34o+vSGep0sZDy9/VsQRW/8FsNn4cyb/fnJ4GKVIx2lf8joYsLeCwC8BjTIcxNpluSAEJbJEfZc/h0LDcaEuIBpoPcxaA6BHQSjs1w1ncrl2M3IM80o2wd3xabULQAhRrJIguJ70SpWivL3uEQ5JxWj3D2w3O1lRt5wZHZ8nw6De2txfDO2fUCSHwqem0CAnI12wq2wz/yTjn3UbgbU2kvCmD7FnySAtvd1GOTgmt9ROdqvb0Sew74rTqch+cIwq0ca3vn3ZFyS+aKlZJ/oggRcpQ390p3QIDAQAB
```

> 复刻版不复用该公钥对应的私钥（不可得）。Mock 服务端与复刻客户端使用自建密钥对，
> 公钥通过 `AXProtocolConfig.publicKeyBase64` 注入；原公钥仅用于兼容性比对测试。

## 7. 状态机

```
Uninitialized
  └─ probe.start ──────────────► Probing
Probing
  ├─ status 0   + ready=true ──► Authorized
  ├─ status 0   + ready=false ─► Denied
  ├─ status 60 ────────────────► GracePeriod（若本地票据未过期）否则 Timeout
  ├─ status 65 ────────────────► TransportError
  └─ status 100 ───────────────► Denied
Denied / Timeout / TransportError
  └─ 用户重新触发 / 下次启动 ──► Probing
```

## 8. 与复刻实现的映射

| 协议元素 | 复刻模块 |
| --- | --- |
| 信封编解码 | `AXEnvelope`（Swift）/ `axproto.envelope`（Python 参考实现） |
| RSA-PSS 验签 | `AXSignatureVerifier` / `axproto.verify_envelope` |
| probe | `AXLicenseClient.probe()` / `mockserver` `/api/v1/client/probe` |
| notice | `AXNoticeClient.fetch()` / `mockserver` `/api/v1/client/notice` |
| KV | `AXKVEnvelope` / `axproto.kv` |
| 状态码 | `AXLicenseStatus`（0/60/65/100） |

## 9. 未确认项

1. `schema` 的具体数值（只校验类型）。
2. `notice` 对象的必填字段与长度上限（`FUN_10111f4e8` 未逐行展开）。
3. KVREQ 8 段中除 0/2/3 外各段语义。
4. 真机抓包下的实际 host/port（静态默认 `spacex.xiaoyu.blog:443`）。
5. `PBKDF2` 的 salt/iterations 与设备私钥的生成时机。

## 10. 资源容器：`__AXPAD` / `__ax_manifest` / `__axseal` / `__axresid`

> 2026-12-11 静态实测。脚本 `analysis/tools/axres.py`，
> 输出 `analysis/out/axres_report.txt` 与 `analysis/out/axres_index.csv`。

### 10.1 `__AXPAD` 不是一整块 16.5 MB 密文

| 项 | 值 |
| --- | --- |
| 段 | `__AXPAD`，vmaddr `0x10118c000`，file off `0x110c000`，vmsize = filesize `0xfc8000` |
| 4 KiB 分块 | `D 0x000000..0x7a9000`（块熵 7.997）、`M 0x7a9000..0x7aa000`、`Z 0x7aa000..0xfc8000`（全 0） |
| 有效密文 | `0x7a9000` = 8,032,256 B |
| 零填充 | `0x81e000` = 8,511,488 B |
| 静态引用 | `__TEXT,__text` 与 `__AXTEXT,__text` 对 `0x10118c000` 的 ADRP 均 **0 处** |

段名 `PAD` 与实测布局一致：后 8 MB 是段尾零填充，不属于密文。
此前「16.5 MB 未解析」的判断应修正为「8 MB 密文 + 8 MB 零」。

### 10.2 `__ax_manifest` 实际是 1309 条资源的索引

头部 `AXIMANF1` / ver 1 / count 43 / off_a `0x2128` / off_b `0x2148`。
`count=43` 与真实条目数不符；可解析的是从 `0x1008` 起、步长 12 B 的索引表：

```
struct ax_res_index { uint32_t target; uint32_t kind; uint32_t id; };  // kind 恒为 1
```

- 条目数 **1309**，`id` 从 `0x5d06` 连续递增到 `0x6222`
- `target` 单调递增，范围 `0xd3dd50..0x1029920`，全部落在 `__DATA,__data`
- 表尾 `0x4d64`；其后至 `0x50030` 为 0

每个 `target` 指向 32 B 对象头，1309 条字段高度一致：

| 偏移 | 值 | 判读 |
| --- | --- | --- |
| +0x00 | `0x1bf`（1309/1309 相同） | 类型/魔数 |
| +0x04 | `0xc0156ae1`（恒定） | 校验或 PAC 标记 |
| +0x08 | 1992..2000 | 单条载荷长度 |
| +0x0c | 0 | 保留 |
| +0x10 | 指针（如 `0xea96f0`） | 载荷地址 |
| +0x18 | 1..0x414 | 序号/容量 |
| +0x1c | 0x0b..0x50 | 长度 |

载荷为高熵字节（80 B 样本熵 6.10），非明文。
1309 × ~2 KB ≈ 2.6 MB，与被占用的 3.03 MB `__DATA,__data` 吻合。

### 10.3 `__axseal` / `__axresid` 与代码常量一一对应

| 位置 | 内容 |
| --- | --- |
| `__DATA,__axseal` @ `0x105b908` | `AXSLV001` + ver 2 + count 71 + 32 B `build` |
| `build` | `bb46cd46b2cf10303ec230c2ba81676fb4f3324fd08d38e6abc372facd07daf6` |
| `__DATA,__axresid` @ `0x105b998` | 32 B `33168dae920eee3d4e47133865914c8fca6b2e6237bd55b03a9f17d62b3172e4` |

两个值在 `__AXTEXT,__cstring` 各出现一次同值十六进制串（`0x10b0ddb` / `0x10b0e28`），
并与 KV 请求字段 `build` / `resource_id` 同名 → 请求里这两个字段取自这里。

### 10.4 静态找不到解密点的原因

- `__TEXT,__text`（13.0 MB）与 `__AXTEXT,__text`（84 KB）对 `__AXPAD`、
  `__ax_manifest`、`__AXOLD` 的 ADRP 引用均为 **0**
- `__AXTEXT,__cstring` 出现 `_dyld_get_image_header` / `_dyld_get_image_name` /
  `_dyld_get_image_vmaddr_slide` / `_dyld_shared_cache_contains_path`
- 同段出现 `CCCrypt` / `CCHmac` / `CCKeyDerivationPBKDF` / `CC_SHA256*` / `inflate`
  的符号名（与 `__AXOLD` 的 dlsym 名字表同源）

→ 资源面走「运行时按段名自省取址 + dlsym 解析密码学函数」，不存在直接地址引用。
「ADRP 0 处」与自省路径互相印证，不是漏扫。

### 10.5 已排除的密钥假设

取 `__AXTEXT,__cstring` 中两个 32 B 十六进制常量作 AES-256 密钥，
对 `__AXPAD` 头部与两条资源载荷分别试 CBC（iv=0 / iv=头 16 B）、CTR、ECB，
全部未命中 zlib / gzip / bplist / JSON / ASCII 任一判据（`analysis/tools/aes_try.py`）。

结论：这两个常量是**请求字段**（`resource_key` / 校验值），不是资源 AES 密钥。
资源密钥来自授权会话（卡密 + `resource_id` + 服务端 KV），静态不可得。

## 11. 真机会话实测（2026-12-11）

设备 iPhone16,1 / iOS 18.1 (22B83) / 未越狱，UDID `<DEVICE_UDID>`。
原始容器 `com.opus.axpro.public160`，复刻容器 `com.axpro.reimpl`。

### 11.1 复刻件为什么点不动（已测量）

`dist/reimpl-prefs.plist` 实测：

| 键 | 值 | 含义 |
| --- | --- | --- |
| `ax.license.status` | **60** | probe 超时 |
| `ax.notice.dismissed` | 3 | 公告已读 |
| `ax.notice.payload` | Mock 公告 | 上一次 Mock 会话残留 |

`AXHUDViewController.toggleMenu()` 第一行 `guard phase.isReady`，`.unavailable` 不满足，
菜单永不展开 → 点「切换 HUD 菜单」无反应。

### 11.2 服务端当前不可达

```
Resolve-DnsName spacex.xiaoyu.blog → 62.3.24.56
HTTPS GET /api/v1/client/probe → 10 s 超时（PC 侧同样超时）
```

原版仍可用，说明 1.6.0 **不依赖 probe 成功**。

### 11.3 原版是公益版：任意非空卡密

原版容器缓存了服务端签发的公告信封 `AX.UI.RemoteNotice.Public160.v1`（872 B），
base64 解码后（`dist/orig-notice-payload.json`）：

```json
{"issued_at":1796759423,
 "notice":{"badge":"AX自签公益免费版 · v1.6.0","button":"我已了解",
  "content":"本版本为公益免费版本\n输入任意非空卡密即可激活\n请勿购买或付费获取本公益版\nAX正版官方频道：@OpusAstraAI",
  "revision":1,"title":"AX Pro Max 公益版"},
 "schema":1,"scope":"ax.ui.notice"}
```

→ 授权判定是**客户端非空校验**，服务端只负责公告。

`[未验证]`：用内嵌 PKCS#1 公钥对该信封做 RSA-PSS-SHA256 验签，
`AXUI-V1\n<b64>\n<nonce>`、`AXUI-V1\n<json>\n<nonce>`、去前缀、预哈希等 60+ 组合全部失败
（`analysis/tools/brute_sig.py`）。公告可能由另一把密钥签发，或原版不校验公告签名。

### 11.4 原版的内核态（决定性证据）

`dist/orig-prefs.plist` 中 `darksword.*` 共 12 个键：

| 键 | 值 |
| --- | --- |
| `darksword.kernelcache_path` | `.../Documents/kernelcache` |
| `darksword.symbol_offsets_build` | `22B83` |
| `darksword.allprocoff` | `59617400` |
| `darksword.rootvnodeoff` | `59618960` |
| `darksword.kernprocoff` | `11214856` |
| `darksword.physical_read.layout.v11` | `sptm=True`、`kernelPointerMask=0xFFFF...8000`、`imageRanges` |
| `AX.HUD.PhysicalTouchSenderID` | `4294969830` |

→ 原版在未越狱 iOS 18.1 上跑的是 **内核读写原语（DarkSword）+ 物理触摸注入**，
不是 App 层模拟。复刻件没有这一层，也不应携带。

### 11.5 应用真实用途：王者荣耀英雄数据 HUD

`Cache.db` 69 条响应全部是 `game.gtimg.cn/images/yxzj/img201606/heroimg/<id>.jpg`
与 `summoner/<id>.jpg`（116/620/621/189/182/…）。
结合 `__ax_manifest` 的 1309 条资源（每条 4 B..1044 B 密文，非块对齐），
资源库应为**按英雄 ID 索引的出装/技能/铭文数据**，短密文即单条中文标签。

### 11.6 资源载荷实测（修正 §10.2 的字段判读）

32 B 对象头的正确布局：

| 偏移 | 类型 | 值 |
| --- | --- | --- |
| +0x00 | u32 | `0x1bf` 恒定 |
| +0x04 | u32 | `0xc0156ae1` 恒定 |
| +0x08 | u32 | 1992 或 2000（仅两种） |
| +0x0c | u32 | 0 |
| +0x10 | u32 | 载荷文件偏移 |
| +0x14 | u32 | 变长标志（`0x0100000`/`0x0500000`/`0x3100000`…） |
| +0x18 | u32 | 载荷长度 4..1044，82 种取值 |
| +0x1c | u32 | 0 |

载荷长度非 16 对齐（4/5/6/7/9/10/11/13…），排除 AES-CBC/ECB，
指向流式加密（CTR 类）或按条 XOR。每条独立密钥材料尚未定位。
