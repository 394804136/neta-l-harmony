# 用 AI 把你的 App 还原出来

这个仓库是一套**能跑的整车控制客户端**，但故意抽掉了三样东西：服务器地址、云端凭证、车端标识。
所以你直接编译只会得到一个能安装、登录不了的壳。

这份文档的作用：把你需要补的东西列成一张清单，并给一段可以直接粘给 AI 的提示词，
让 AI 按仓库里的接口契约把它接回你自己的后端。

---

## 0. 先想清楚要走哪条路线

| 路线 | 需要补什么 | 能用的功能 |
|---|---|---|
| **A. 只要蓝牙钥匙** | 只填车机 MAC | 靠近解锁、离车上锁、钥匙管理。不联网也能开门 |
| **B. A + 车况/车控** | MAC + 一台自己的 HTTP 服务器（跑本文第 3 节的端点） | 上面全部 + 车况实时、空调、锁车、寻车、360 取图 |
| **C. B + 更新/备份/分享** | 再加 `/versions.json`、`/backup`、`/acct`、`/share` | 全部功能，含自更新与换机恢复 |

大多数人只需要 A 或 B。路线 C 里的备份与分享是我自己加的功能，原厂没有，不实现也不影响开车门。

---

## 1. 占位符总表

**一个都不能漏**。漏掉的表现写在最后一列，方便对号入座。

| 位置 | 常量 / 值 | 换成什么 | 不改会怎样 |
|---|---|---|---|
| `entry/src/main/ets/core/Api.ets` | `APP_ID` / `APP_KEY` / `APP_SECRET` | 你自己的云端凭证（见下节说明，仓库不提供） | 发验证码返回 `30255 签名不一致`，App 显示「密钥失效」 |
| `entry/src/main/ets/core/AutoUnlock.ets` | `AA:BB:CC:DD:EE:FF`、`HOZON_KEY_00000` | 你车机的蓝牙 MAC 与广播名 | 自动解锁永远扫不到车 |
| `entry/src/main/ets/core/Updater.ets` `Share.ets` `Accounts.ets` `Backup.ets` `CarLoc.ets` | `HOSTS[]`、`neta.example.com:10845`、`192.168.1.10:2027`、`10.0.0.1:2027` | 你的服务器地址（公网 / 局域网 / 组网各一条，客户端会按顺序试） | 车况、更新、备份全拉不到；蓝牙解锁不受影响 |
| `entry/src/main/ets/core/Backup.ets` | `CHANGE_ME_BACKUP_TOKEN` | 你后端 `/backup` 的共享口令 | 备份写不进去 |
| `entry/src/main/resources/base/profile/network_config.json` | 明文 HTTP 放行域名 | 你要用的内网/组网 IP | 用 `http://` 连局域网会被系统拦掉 |
| `android/src/com/netal/key/*` | 同上（`Updater` / `Backup` / `ParkApi` / `Crash` / `ShareClient` / `AccountsClient` 的 `HOSTS`） | 同上 | 车机端同样拉不到数据 |
| `android/res/xml/network_security_config.xml` | 明文 HTTP 放行 | 同上 | 同上 |

`wear/`（手表）与 `entry/` 共用 `core/` 的实现，改手机端即可，不用改两遍。

### 关于云端凭证

`APP_ID/APP_KEY/APP_SECRET` 是**厂商云**（车控、车况、钥匙签发）的接入凭证，不在本仓库内，也不会提供。
你要么自己取得合规的凭证，要么只在路线 A（纯蓝牙）上使用。
拿不到凭证不影响蓝牙钥匙——**开门这条路完全不经过云端**。

---

## 2. 直接粘给 AI 的提示词

把仓库地址和你自己的信息填进去，整段贴给任意能读代码的 AI（Cursor / Claude Code / Codex 都行）：

```
这是一个 HarmonyOS + Android 的汽车数字钥匙客户端仓库：<仓库地址>

我要把它还原成能在我自己的环境里跑起来的版本。请你：

1. 通读 docs/RESTORE-WITH-AI.md 与 entry/src/main/ets/core/ 下的代码，列出所有待替换的
   占位符（服务器地址、凭证、蓝牙 MAC、备份口令），逐个指出文件与行号。

2. 我的环境是：
   - 后端地址（公网）：https://<我的域名>:<端口>
   - 后端地址（局域网）：http://<我的内网IP>:<端口>
   - 车机蓝牙 MAC：<XX:XX:XX:XX:XX:XX>，广播名：<我的车机名>
   - 我有没有厂商云端凭证：<有 / 没有>
   请直接改文件，不要只给 diff 说明。

3. 如果没有云端凭证：把所有依赖云端的入口（登录、远程车控、云端车况、360 取图）改成
   明确不可用（隐藏或禁用，不要留一个点了没反应的按钮），保证纯蓝牙路线可用。

4. 按 docs/RESTORE-WITH-AI.md 第 3 节的契约，给我一份最小后端实现（Python 或 Node 都行），
   只要我路线里需要的端点；返回 JSON 的字段名必须与客户端解析代码一致，不许自创字段。

5. 改完告诉我：哪些功能现在可用、哪些不可用、验证每一条的命令或操作步骤。
```

第 2 步里那句「直接改文件，不要只给 diff」很重要——AI 很爱交一份说明就收工。

---

## 3. 自建后端契约

客户端只用 HTTP，不需要 WebSocket。所有响应都是 JSON，字段名**按代码里的解析来**，
下面只列客户端真正会读的字段；完整字段见各端点对应的 `.ets` 文件。

### 3.1 车况（路线 B 必需）

```
GET /car/status[?wait=15]
```

- `wait` > 0 表示长轮询：请求挂住最多 wait 秒，等车端状态变化再返回（空闲时省电）。
  实现不了就直接忽略这个参数、立即返回，客户端不会报错。
- 返回：

```json
{
  "ok": true,
  "doorsOpen": 0, "hood": 0,
  "doors":   { "trunk": 0 },
  "windows": { "frontLeft": 0, "frontRight": 0, "rearLeft": 0, "rearRight": 0 },
  "lock":    { "text": "已闭锁" },
  "charge":  { "stateText": "未充电", "gun": false, "powerKw": 0, "charging": false, "state": 0 },
  "climate": { "power": 0, "ac": 0, "tempLeft": 22.0, "tempRight": 22.0 },
  "occupants": { "seatFrontLeft": 0, "seatFrontRight": 0, "buckleFrontLeft": 1 },
  "sunroof": { "closed": true },
  "env": { "insideTemp": 18.0, "outsideTemp": 12.0 },
  "drive": { "gear": 0, "odo": 12345 },
  "tires": [240, 240, 240, 240]
}
```

`0` / `1` 表示「关/开」，未知用 `-1`（客户端会显示「未上报」而不是「关」）。
`ok:false` 时客户端读 `err` 字段作为错误文案，并自动切下一个地址。

数据从哪来：本仓库 `carpd/` 在车机上以 root 读 VHAL，`vdsbridge/` 免 root 读锁态；
两者都不联网，需要你自己的服务去取。拿不到就别硬编——返回 `ok:false` 更诚实。

### 3.2 锁态（秒级，路线 B 推荐）

```
GET /lock   →   { "ok": true, "locked": 1, "power": 2, "lockText": "已闭锁",
                  "powerText": "上电", "stateTs": 1767000000000,
                  "ageMs": 300, "stale": false, "staleMs": 0, "reason": "" }
```

`locked`: 1 已闭锁 / 2 已解锁 / 0 未知；`power`: 1 下电 / 2 上电。
`stale:true` 表示车机已下电、这是最后一次有效值——锁车即下电，这条很常见，不要当故障。

### 3.3 车辆位置

```
GET /car   →   { "ok": true, "address": "某市某区某路", "lat": 30.0, "lng": 104.0, "ageSec": 120 }
```

### 3.4 远程写（空调、座椅、车窗）

```
GET /car/set?op=hvacPower&value=1      →  { "ok": true, "readback": "1", "err": "" }
```

`op` 是车端属性名（`hvacPower` / `hvacTempL` / `hvacTempR` / `hvacBlower` / `seatHeatFL` …）。
`readback` 是写完回读到的值，客户端用它判断是否真的生效——**必须回读，不要直接回 ok**。
建议后端自己做白名单与熔断（例如只允许 P 挡、车速 0 时写空调）。

### 3.5 360 取图（可选）

```
POST /findcar/pull          →  { "ok": true, "dir": "20261213-2210" }
GET  /findcar/latest?since=<ms>  →  { "ok": true, "dir": "...", "ts": 1767..., "images": ["..."] }
GET  /findcar/ack?dir=<dir> →  { "ok": true }
```

### 3.6 充电实时（可选）

```
GET /charge/live?since=<ts>&limit=600 → { "ok": true, "list": [ { "ts": 1767..., "soc": 62, "kw": 7.1, "volt": 380, "amp": 18.6 } ] }
```

### 3.7 配置同步（可选）

```
GET  /cfg?k=<key>   →  任意 JSON（客户端只做原样保存与恢复）
POST /cfg?k=<key>   ←  任意 JSON
```

### 3.8 自更新（可选，路线 C）

```
GET /versions.json?vc=<当前版本码>   →   { "latest": { "versionCode": 6154, "versionName": "b6154",
                                    "url": "https://…/app.hap", "notes": "…" },
                                "history": [ … ] }
```

`latest.versionCode` 大于客户端当前版本才提示更新；`url` 必须能直接下载到 `.hap`/`.apk`。

### 3.9 备份与账号（可选，路线 C）

```
GET  /acct/exists?name=<备份名>  → { "role": "admin" | "user" }   // 未登记返回空对象
GET  /acct/list                  → { "list": [ { "name": "…", "role": "…" } ] }
POST /acct/add|del|promote       ← { "name": "…", "by": "…" }
POST /backup?name=<名>           ← 备份二进制（口令见请求头）
GET  /backup?name=<名>           → 备份二进制
GET  /backup/list                → { "list": [ … ] }
POST /share / GET /share/list / GET /share/get / POST /share/revoke
```

这组是我自己加的功能，接口形态不固定，按 `core/Accounts.ets`、`core/Backup.ets`、`core/Share.ets`
里的解析实现即可。**不实现就把对应页面隐藏**，别留空壳入口。

---

## 4. 构建与自检

```bash
# 鸿蒙（手机）
# DevEco Studio 5.x，compileSdk 26 → entry-default-signed.hap
# 注意：发布签名的 HAP 不能用 hdc install（报 9568322），调试请用调试签名

# 安卓（车机端，无 Gradle）
cd android && ANDROID_SDK=$HOME/android/sdk ./build.sh
```

装上去按这个顺序验，能省掉一半排查时间：

1. **只开蓝牙、关 WiFi** → 靠近车，看能否解锁。这一步过了说明钥匙链路是通的，与后端无关。
2. 打开车况页 → 有数字 = 后端通了；全「未上报」= 后端返回了 `ok:true` 但字段名不对。
3. 看日志里的地址顺序 → `[loc] 拉取位置失败 <你的地址>` 说明这条地址不通，客户端会自动试下一条。
4. 点空调 → 看 `readback` 是否等于你写的值；`ok:true` 但没反应，多半是后端没真下发。

---

## 5. 边界

- 仓库**不提供**服务器、凭证、证书，也不提供任何「一键部署」的服务端实现。
- 只能用在你自己的车上。别人的车你签不出钥匙——车端白名单只认车主账号签发的公钥。
- 逆向所得的接口随时可能被厂商改动；改了就按 `core/Api.ets` 的签名实现重新对齐。
- 一切后果自负，详见根目录 `README.md` 的声明。

---

## 附：最短路径

只有一台车、只想要无感解锁，**不用碰后端**：

```
1. entry/src/main/ets/core/AutoUnlock.ets → 改成你的车机 MAC
2. DevEco 里用自己的调试证书签名
3. 装到手机上，打开 App，靠近车
```

云端相关的页面会显示「未配置」，忽略即可。
