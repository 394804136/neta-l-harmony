# 车机端（Android）

给哪吒 L 车机或备用安卓手机用的车钥匙 App，包名 `com.netal.key`，Java 手写、无 Gradle、无第三方依赖（约 8.4k 行）。

## 能做什么

- **蓝牙钥匙**：扫描车端数字钥匙模块 → GATT 连接 → 握手验签 → 收发加密帧；靠近自动解锁、离车上锁
- **云端兜底**：蓝牙不可用时走官方云接口下发指令（闭锁 / 解锁 / 空调 / 寻车），带冷却与拒绝码处理
- **车况**：电压、电量、续航、门窗、胎压、充电功率与剩余时间
- **保活**：前台服务 + 开机自启 + 桌面小部件（`WidgetProvider`）+ 崩溃日志上传
- **钥匙管理**：用手机号登录 → 申请/接收车主的钥匙分享 → 本地保存 P-256 设备密钥与 KEY_DATA

## 构建

```bash
cd android                    # 本文件所在目录
ANDROID_SDK=$HOME/android/sdk ./build.sh
```

依赖：`build-tools;33.0.2`、`platforms;android-33`、JDK 8+、`zip`。
首次构建会在 `keys/release.jks` 生成自签名证书（口令 `changeit`），换成自己的即设 `KEYSTORE=/path/to/your.jks`。
产物：`../dist/netaL-android-<版本>.apk`（`DIST` 变量可覆盖）。

## 装到车机

1. 车机开「未知来源安装」，用文件管理器点 APK，或 `adb install -r`。
2. 首次启动授予蓝牙、定位、通知权限；定位权限是 Android 扫 BLE 的硬要求。
3. 登录 → 签钥匙 → 「开始守护」，之后每 30~60 秒自查一次链路。

## 需要自己填的占位符

| 位置 | 内容 |
|---|---|
| `Api.java` | `APP_KEY` / `APP_SECRET` / `APP_ID`（云端凭证） |
| `Backup.java` | `BACKUP_TOKEN` 与备份服务地址 |
| `Updater.java`、`ParkApi.java`、`Crash.java`、`ShareClient.java`、`AccountsClient.java` | `HOSTS`（更新/日志/泊车/分享服务地址） |
| `AutoUnlock.java`、`Tboe.java`、`BleSession.java` | 车端 BLE MAC 与蓝牙名（占位符 `AA:BB:CC:DD:EE:FF`） |
| `res/xml/network_security_config.xml` | 允许明文 HTTP 的内网地址 |

## 协议要点

- 车端服务 UUID `0000fff0-…`，通知 `fff1`，写 `fff2`；帧为 8 字节头 + MTU-11 分片，收齐后拼包解 Base64
- 握手 `msgId=0`：7 个字段（版本、时间戳、8 位挑战码、`md5(keyID+挑战码)`、设备 ID、机型、256），车端用设备公钥验签
- 加密帧用协商出的会话密钥做 AES，发送序号单调递增，防重放

## 已知限制

- 只按自己的车写了车端行为，别的车型/年款字段可能不同
- 云接口随官方版本变化会失效；蓝牙通道不依赖云（但首次签钥匙必须联网）
- 车机上没有 Google 服务，任何依赖 GMS 的库都不能用（本 App 没有）
