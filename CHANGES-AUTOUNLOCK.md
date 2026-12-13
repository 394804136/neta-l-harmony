# 本次改动：接近自动解锁（2026-10-21）

## 一句话

蓝牙解锁不需要"开锁指令"——手机只负责**鉴权并保持会话**，车端按 `握手通过 + 信号强度` 自行开关锁。
所以这次加的是"接近自动解锁引擎"，不是一条命令。

依据：2026-10-21 在小米 MI 5s 上用 `btsnoop` 抓到的完整一轮（走近→解锁→走远→上锁）。
手机侧只有 2 条握手鉴权 `WriteCmd`（特征 `0xfff2`）+ 车端每秒推送的状态 `Notify`（特征 `0xfff1`），**零条开锁指令帧**。

## 文件清单

| 文件 | 状态 | 说明 |
|---|---|---|
| `entry/src/main/ets/core/UnlockPolicy.ets` | **新增** | 纯决策层：退避曲线、目标车打分/挑选、RSSI 阈值、设备名兜底。**零 @kit 依赖**，可被 node 直接测 |
| `entry/src/main/ets/core/AutoUnlock.ets` | **新增** | 引擎：扫描 → 连接+握手 → armed 心跳 → 掉线指数退避重连；长时任务经 `BackgroundKeeper` 接口注入 |
| `entry/src/main/ets/pages/Index.ets` | 改 | 加「接近自动解锁」开关、状态/信号强度/目标车显示；连接成功后写 `lastCarId` 当白名单 |
| `entry/src/main/module.json5` | 改 | 补 `"backgroundModes": ["bluetoothInteraction"]` —— 缺它 `startBackgroundRunning` 直接失败 |
| `verify/tscheck/UnlockPolicy.ts` | 新增 | `.ets` 镜像 |
| `verify/tscheck/AutoUnlock.ts` | 新增 | `.ets` 镜像 |
| `verify/tscheck/policy.test.mjs` | 新增 | 纯 node 测试，8 项断言 |
| `verify/tscheck/tsconfig.build.json` | 改 | include 追加两个模块 |
| `PROGRESS.md` / `README.md` | 改 | 待办 4 标记完成，补一节设计与验证 |

## 状态机

```
idle → scanning → connecting(GATT + msgId0 握手,一体) → armed
                   ↑                                    │
                   └────── backoff ←── 掉线/失败 ───────┘
paused(用户关闭) / error(缺钥匙)
```

- `armed` 每 4s 读一次 RSSI。低于 `holdRssi(-85dBm)` 连续 3 次 → 主动断开省电，回扫描
- 连接/握手失败 → 退避 `2s→4s→8s→…→60s` 封顶
- 目标车识别：优先 `targetDeviceIds` 精确匹配；否则按名字关键字 `neta/heta/哪吒`
- 判定"在车边"：RSSI ≥ `-70dBm`

## 怎么用

1. DevEco Studio 打开工程 → `Project Structure > Signing Configs` 勾自动签名（**当前唯一阻塞**）
2. 装机后：登录 → 签钥匙 → 扫一次车点「连」（记住 deviceId）→ 打开「接近自动解锁」
3. 带着手机走远再走近，看日志里的 `[scan] / [state] / [rssi]` 三路事件

## 验证到哪一步

- `tsc -p tsconfig.build.json`：**0 报错**（TS 5.9.3）
- `node policy.test.mjs`：**8 passed / 0 failed**
  - 退避序列 `2000/4000/8000/16000/32000/60000/60000` + 负数归零
  - 白名单优先于关键字、多设备择优、`-70` 边界、空名兜底 deviceId
- 未做：真机运行。卡在 `hdc install → 9568320 no signature file`

## 还没解决的问题

1. **装机签名**（本机不处理）：`build-profile.json5` 无 `signingConfigs`
2. HarmonyOS 后台扫描限制：长时任务能保住连接，但持续扫描可能被系统限流，"走到车边"的响应会比 Android 版慢

## 已修正：GATT 订阅对象

原 `Ble.ets` 只找 `0xfff2` 并对其订阅通知。抓包证据（characteristic declaration，type `0x2803`）显示：

```
handle 0x000E  props 0x10 (NOTIFY)          value handle 0x000F  UUID 0xfff1
handle 0x0011  props 0x0C (WRITE|WRITE_NO)  value handle 0x0012  UUID 0xfff2
```

通知和写入是两个不同特征。现已改为：

- `TboeConst` 增加 `NOTIFY_CHAR_UUID`（0xfff1）/ `WRITE_CHAR_UUID`（0xfff2），保留 `CHAR_UUID` 作兜底
- `Ble.pickCharacteristics()` 优先在 `fff1` 服务内找 notify/write 特征，找不到再全局找
- 只有单特征的老固件：notify 或 write 缺失时互相回退，行为与改动前一致
- 写帧用 `writeChr.serviceUuid / characteristicUuid`，不再写死常量
- 连接日志会打印 `特征选定: notify=… write=…` —— 真机连上看这一行就知道选对没

## 抓到的那一轮原始证据（供对照）

```
14:12:28.843  旧连接丢弃 reason=0x3E（蓝牙栈重启）
14:12:29.7    服务发现：3 组 primary service + 16 次 read-by-type
14:12:30.755  MTU 协商 = 251
14:12:30.761  WriteReq 0x0010 = 0100（订阅通知 CCCD）
14:12:31.304  WriteCmd 0xfff2 鉴权包 #1  seq=29   ts=1792563151  seid=29515790
14:12:32.260  WriteCmd 0xfff2 鉴权包 #2  seq=4095
14:12:31..14:14:33  46 条 Notify 0xfff1（车辆状态）
```

握手体（protobuf，81 字节）：
`{1:29, 2:毫秒时间戳, 3:seid, 4:md5Hex(keyID+挑战码), 5:deviceID}` —— 与工程 `buildHandshakeBody` 逐位一致；
外层 `{1: body, 2: Base64(DER ECDSA 签名)}`，签名 71 字节 → 96 字符。

两轮对比：`4` 和 `2` 每轮变，`5`（deviceID，`d3371de6c353dd29`）两轮完全相同 —— 同一台手机，不是随机 nonce。
