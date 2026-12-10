# TODO — 可执行任务清单

> 规则：每条任务有产物与验收判据；做完即勾掉并在 `CHANGELOG.md` 记一行。
> `[x]` 表示代码/离线测试成立；运行时未测量的在行尾标 `[运行时未验证]`。

## P1 协议层

- [x] **T1 反编译授权面函数**
  - 产物：`analysis/out/decomp_at.txt`、`decomp_kv.txt`、`ptr_scan2.txt`
  - 锚点：`FUN_10111ae34`（probe 构造）、`FUN_10111b3a8`（probe 校验）、
    `FUN_10111d184`/`FUN_10111effc`（notice）、`FUN_101114a60`/`FUN_101114c4c`（KV）、
    `FUN_101116c7c`（传输拦截）

- [x] **T2 协议规格文档**
  - 产物：`PROTOCOL.md`（端点、头、信封、签名、状态码、超时、未决项）

- [x] **T3 客户端 + Mock 服务端**
  - 产物：`reimpl/axproto/`、`reimpl/tools/mockserver/server.py`、
    `reimpl/Sources/AXTransport/`
  - 验收：`python -m unittest discover -s pytests -v` → 23/23 PASS

## P2 HUD 引擎

- [x] **T4 渲染器骨架**
  - 产物：`AXHUDRenderer` / `AXHUDLayerPool`
  - 验收：6 原语代码路径成立；像素对比 `[运行时未验证]`

- [x] **T5 几何与交互**
  - 产物：`AXHUDGeometry` / `AXHUDTouchRouter` / `AXHUDHostWindow`
  - 验收：几何单测（full/compact/transition）待 CI；真机透传 `[运行时未验证]`

## P3 菜单与主题

- [x] **T6 面板结构**
  - 产物：`AXMenuModel` / `AXMenuViewController` / `AXNoticeCardView`
  - 验收：7 页签、逐行持久化单测；视觉 `[运行时未验证]`

- [x] **T7 公告与更新**
  - 产物：`AXNoticeClient` + `AXBootCoordinator` 缓存
  - 验收：Mock ok / partial / 坏签名；revision 单调（低版本拒绝）；
    Python `NoticeClient` 与 Swift 版同规则

## P4 设备侧

- [ ] **T8 环境探测**
  - 动作：越狱/RootHide 识别、`isCaptured` 遮挡层
  - 验收：开录屏出现遮挡；日志输出检测结果

- [ ] **T9 内核符号解析**（BLOCKED：需越狱设备）

- [ ] **T10 远程调用与 HID**（BLOCKED：需越狱设备）

## P5 差分测试

- [ ] **T11 用例矩阵**
  - 已完成：协议层静态对齐 + 23 项离线用例
  - 未完成：原版运行时对照（无越狱设备/无原版日志）
  - 验收：通过率 ≥ 90%，未通过项有归因

## P6 交付

- [x] **T12 打包与文档**
  - 产物：`reimpl/app/project.yml`、`.github/workflows/ios.yml`、
    `reimpl/README.md`、`TEST_REPORT.md`、`DIFF_REPORT.md`
  - 验收：CI 首跑后确认 unsigned IPA；本机未执行

- [x] **T13 参考 CLI**
  - 产物：`reimpl/tools/axcli.py`
  - 验收：对本地 Mock 实跑 probe/notice；ok → 0，denied → 100；
    PKCS#1 与 SPKI 两种公钥输入均可解析

## 当前可执行的下一步

1. ~~推仓库触发 CI~~ 已完成：Swift 31/31、Python 23/23、模拟器 33/33。
2. ~~模拟器接 Mock 截首屏~~ 已完成：`dist/shot/simulator-launch.png`。
3. ~~自签装机验证~~ 已完成：iOS 18.1 真机安装、授权失败/成功、页签、
   开关/滑块持久化、公告已读持久化均通过（TEST_REPORT §7.6）。
   宿主透传已验证（收起后点宿主按钮可唤出菜单）；旋转仍未验证：
   `core-device rotate left` 后设备仍报 `portrait`，横屏布局无法测。
4. 可选深挖 `FUN_10111f4e8`，补齐 notice 五字段的必填/长度上限。
5. 可选实现 M009 录屏遮挡（纯 App 层，不依赖越狱）。

## 当前阻塞

| 阻塞 | 需要什么 | 影响任务 |
| --- | --- | --- |
| 无 macOS | GitHub Actions 或一台 Mac | T4–T7 编译/截图验证 |
| 设备未越狱 | iOS 18.1 无法跑内核/HID | T9/T10 |
| 无原版运行时日志 | 原版首屏/菜单截图、启动日志 | T6 像素对比、T11 差分 |
| 服务端不可依赖 | 原版 `spacex.xiaoyu.blog` 不可控 | 用 Mock 替代，已实现 |
