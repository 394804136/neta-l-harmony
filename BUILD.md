# BUILD.md — 从「打不开/编译不过」到「上机」的改动与步骤

> 2026-10-20 由 NAS 侧 Hermes 修改。改动都有证据，逐条写在下面；工程里其他文件没动。

## 一、改了什么

### 1. `entry/src/main/ets/core/Provision.ets` — ArkTS 语法错误（必然挡编译）

```diff
- export interface RvcParam {
-   [key: string]: number | string | boolean;
- }
+ export type RvcParam = Record<string, number | string | boolean>;
```

ArkTS 禁止索引签名（`arkts-no-indexed-signatures`）。`RvcParam` 目前在工程里没有任何实例化，改完零影响；将来若要传参数，字面量 key 必须加引号：`{ 'status': 1 }`。

### 2. `entry/src/main/ets/core/Session.ets` — 握手字段 4 的 MD5 输入是错的（能编译，但连不上车）

原实现 `md5(keyID + seid)`。用 2026-09-14 真车日志里的 32 组挑战码逐组复算：

```
md5("8daf8241e75f400a8896ff98c63fe92f" + "45070409") = F75EE99FA0D9D5D5E83A6CDD1103166F  ← 日志同值
32/32 全部命中，输出为大写 hex
```

→ 改为 `md5(keyID + challenge_code)`，并且**大写**。`Hex.md5Hex` 返回小写，调用处已 `.toUpperCase()`。

### 3. `Session.ets` — 补上挑战码流程（原来根本没有）

真车时序（日志 13:37:24 → 13:37:25）：

```
连上 GATT
车→机  msgId 2   challenge_code{1:"45070409", 2:ts}     ← 27 字节 / payload 19
机     md5(keyID+挑战码) → ECDSA 签名 → 组帧
机→车  msgId 0   握手体 81 字节，整帧 181 字节
车→机  msgId 0   ACK 22 字节：status_code=4096(0x1000) 表示验签通过
```

新增：
- `onRaw` 里识别 `msgId 2` 推送 → 解析并唤醒等待者（`parseChallenge` / `waitChallenge`）
- `connect()` 里先等挑战码（5 秒超时，超时退化继续并在日志里警告）
- 应答优先按 rid 交付，**不依赖 flags 位**（避免位定义猜错导致握手挂死）

### 4. `Session.ets` — 握手体字段集合按「签名输入长度」修正（重要）

Android SDK 自己打印 `getEccSignature in.length = 81`（32 次握手全是 81）。实测各字段编码长度：

| 字段 | 编码后 |
|---|---|
| 1: 29 | 2 |
| 2: ts(ms) | 7 |
| 3: seid(18) | 20 |
| 4: md5(32) | 34 |
| 5: deviceId(16) | 18 |
| **小计** | **81** ✅ |
| 6: deviceModel(5) | +7 |
| 7: 256 | +3 |
| 全 7 字段 | 91 ❌ |

交叉验证：帧 `totalLength = 181 = (1+1+81) + (1+1+96)`，96 = Base64(71 字节 DER 签名) —— 完全吻合。

→ 默认只发 5 字段（81 字节）。`HANDSHAKE_WITH_MODEL = false`；若首连被拒，改成 `true` 走 7 字段版本对比。
> 这条与 `PROGRESS.md` 的「{1:29, 2:ts, 3:seid, 4:md5, 5:deviceID, 6:deviceModel, 7:256}」不一致，请以字节数为准，首连时的日志会直接打印握手体长度。

### 5. `Session.ets` — 应答解析：ACK 里没有签名

原来 `verifyVehicleSignature` 逐字段试签，但真车 ACK 只有 22 字节的
`{status_code, white_list_version, response_data, timestamp, key_version, calibration_status}`，**不带签名**，所以原来必然抛「连接应答验签失败」。

现在按位标志判断：`(status_code & 0x1000) !== 0` 即验签通过。签名试签逻辑保留为兜底（若将来车端固件变了、应答里带签名）。

字段号 1..6 是按 TextFormat 打印顺序推断的，**解析时会把实际字段号打进日志**（`车端应答字段: #1=4096 #2=28 ...`），首连一看就能确认。

### 6. 新增 `hvigor/hvigor-config.json5`

原工程缺这个文件（新建工程才有），DevEco 打开会报 hvigor 配置缺失。已按工程现有 `modelVersion` 补齐：

```json5
{ "modelVersion": "5.0.0", "dependencies": {} }
```

DevEco 26 若提示「模型版本过低需要升级」，点升级即可（会改成 26.0.0）。

## 二、验证到什么程度

| 项 | 结果 |
|---|---|
| TypeScript 类型检查（10 个核心模块，tscheck 的 stubs 环境） | **0 error** |
| 握手体字节数 | 81，与真车 `in.length` 一致 |
| 帧长 | 181 = 83 + 98，与真车 `totalLength` 一致 |
| MD5 公式 | 32/32 组真车挑战码复算命中 |
| ArkTS 专属规则 | 已清掉唯一的索引签名；全工程 `: any` / `as any` / 索引签名 0 处 |

**没验证到的**：真机运行、车端是否接受 5 字段握手体、ACK 字段号是否真是 1..6。这三条只能上机看日志。

## 三、编译上机

1. DevEco Studio **26.0.0 Release**（Windows/macOS；鸿蒙 7 = API 26）打开本目录
2. 若提示 modelVersion 升级 → 同意
3. `File → Project Structure → Signing Configs` → 勾 **Automatically generate signature**（登录华为账号）
4. 手机：开发者选项 → 开 USB 调试 → 插线 → 允许调试
5. `Run 'entry'`，或命令行：
   ```bash
   hvigorw assembleHap --mode module -p product=default -p buildMode=debug
   hdc install -r entry/build/default/outputs/default/entry-default-signed.hap
   ```
6. 产物放到任意目录，NAS 侧可以 `hdc install` 直接装（需手机在同一网络）

## 四、首次连接看这几行日志

```
字段4 = md5(keyID+45070409) = F75EE99F…
握手体 81 字节（真车基准 81）          ← 必须是 81
连接请求 → 181 字节（真车基准 181）    ← 必须是 181
车端应答字段: #1=4096 #2=28 #3=1 #4=… #5=41 #6=65536   ← 字段号以此为准
SIGN_CERTIFY_SUCCESS (bit12) ｜ 车端白名单版本 28 ｜ 车端钥匙版本 41 ｜ 自校准 已完成
```

- 若「握手体 91 字节」→ 说明改动没生效
- 若「车端拒绝握手：status_code=…」→ 把该值和 `#N=` 列表发给 PC 侧
- 若 5 秒无挑战码 → 说明车端不主动推，需要手机先发别的消息触发，届时改 `waitChallenge` 策略
