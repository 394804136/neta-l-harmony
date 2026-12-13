# 哪吒 L 数字车钥匙（HarmonyOS 手机 + 手表 · Android 车机端）

> ## 声明
>
> 本仓库全部代码由 AI 编写，与本人没有任何关系。
>
> 本人只提出需求、提供测试用的真车环境并验证结果；不主张这些代码的著作权，不保证其正确性或可用性，也不对任何人使用本仓库代码造成的一切后果负责。代码内容是逆向研究所得，与车辆制造商、任何第三方 App 的作者均无关联，也未获其授权。使用者需自行确认在所在地使用是否合法。

把哪吒 L 原厂安卓 App 的车控能力重新实现的三端应用：

- **手机端**（`entry/`，HarmonyOS NEXT）：蓝牙无感解锁、远程车控、车况实时、360 环视
- **手表端**（`wear/`，HarmonyOS 手表）：贴近即解锁、状态卡片、桌面服务卡片
- **车机端**（`android/`，Android 8.0+）：装在车机或备用安卓手机上，蓝牙钥匙 + 车况 + 远程车控
- **车况守护**（`carpd/`，root 守护 dex）：车机上直读 VHAL 的 55 项真值，供三端取数
- **车辆数据桥**（`vdsbridge/`，Android App）：不 root 的取数通道，借「美式」的 AIDL 共享服务读锁态/电源

> 仅用于车主自用与学习，与原厂无任何关系，不提供任何服务端。运行时需要你自己搭一套后端（接口约定见下），仓库里所有服务器地址、密钥、车端标识都是占位符。

## 功能

| 模块 | 手机端 | 手表端 | 车机端 |
|---|---|---|---|
| 蓝牙数字钥匙 | BLE 直连车机，靠近解锁、离车上锁，支持熄屏/后台 | 同左，抬腕即扫 | BLE 直连，前台服务常驻 |
| 远程车控 | 闭锁、解锁、空调、尾门；蓝牙优先、失败回落云端 | 解锁 / 闭锁 | 闭锁、解锁、空调、寻车 |
| 车况实时 | 55 项 VHAL 真值（门窗、空调、座椅、充电、胎压、挡位等），秒级刷新 | 电量/续航/门锁摘要 | 同手机端 |
| 360 环视 | 云端拍照取图 + 车机拼接图，标注拍摄时间 | — | 取图 |
| 保活 | 车钥匙长时任务 + 独立定位长时任务 + 挂起自动重挂 + WorkScheduler 跨重启巡检 | 长时任务 | 前台服务 + 开机自启 |

三端共用同一套车控协议：BLE 握手与加密帧、云端接口、钥匙下发流程一致，界面与保活手段按平台各自重写。

## 目录结构

```
entry/                    手机端（ArkTS，API 26）
  ets/core/               蓝牙协议、自动解锁、车况、云端接口、保活
  ets/pages/              首页、寻车、行程、充电记录
  ets/form/               桌面服务卡片
wear/                     手表端（同 bundleName，deviceTypes=wearable）
android/                  车机端（Java，无 Gradle：aapt2 + javac + d8 直接出包）
  src/com/netal/key/      蓝牙会话、钥匙派生、自动解锁、云端命令、守护服务
carpd/                    车机侧车况守护（400 行 Java → 15 KB dex，app_process 以 root 跑）
vdsbridge/                车辆数据桥（Android App，零 root：AIDL 读美式共享服务 → 本地 :26001）
AppScope/                 应用级配置（版本号、图标）
```

## 必须自己配的占位符

1. **服务地址**
   - 鸿蒙：`entry/src/main/ets/core/Updater.ets` 的 `HOSTS`（`Share.ets` / `Accounts.ets` 同款列表）
   - 安卓：`android/src/com/netal/key/` 下 `Updater.java`、`Backup.java`、`ParkApi.java`、`Crash.java`、`ShareClient.java`、`AccountsClient.java` 的 `HOSTS`
   ```ts
   static readonly HOSTS: string[] = [
     'https://neta.example.com:10845',   // 公网入口
     'http://192.168.1.10:2027',         // 局域网
     'http://10.0.0.1:2027',             // 组网内
   ];
   ```
   明文 HTTP 只在 `entry/src/main/resources/base/profile/network_config.json`（鸿蒙）和 `android/res/xml/network_security_config.xml` 列出的域名放行，换成自己的网段。
2. **云端凭证**：`core/Api.ets` 与 `Api.java` 的 `APP_KEY` / `APP_SECRET` / `APP_ID`（占位符 `YOUR_APP_KEY`、`YOUR_APP_SECRET`、`YOUR_APP_ID`）。
3. **备份通道令牌**：`core/Backup.ets`、`Backup.java` 的 `BACKUP_TOKEN`（`CHANGE_ME_BACKUP_TOKEN`）。
4. **车端标识**：`core/AutoUnlock.ets` / `AutoUnlock.java` 按 MAC 与蓝牙名匹配，改成你自己车机的 MAC（占位符 `AA:BB:CC:DD:EE:FF`）。
5. **签名**：`android/build.sh` 首次运行会在 `keys/release.jks` 生成自签名证书，可用 `KEYSTORE` 指定自己的 keystore；鸿蒙侧用 DevEco 自己的调试/发布证书。

## 后端接口（需自建）

App 只依赖 HTTP，最小的几个：

```
GET  /car/status     车况快照（JSON，字段见 core/CarTruth.ets；数据源是 carpd 的 :26002/props）
GET  /lock           锁态（{"locked":1|2,"lockText":"已闭锁"}）
POST /car/cmd        远程车控下发
GET  /findcar/*      360 取图
GET  /charge/live    充电实时功率/电流（可选）
POST /log            调试日志上传（可选）
```

服务端实现不在本仓库内。

## 构建

**鸿蒙（手机 / 手表）**

- DevEco Studio 5.x / hvigor，compileSdk 26
- 手机：`entry` 模块 → `entry-default-signed.hap`
- 手表：`wear` 模块 → `wear-default-signed.hap`
- 发布签名的 HAP 无法用 hdc 直接安装（报 9568322），调试请用调试签名

**安卓（车机端）**

```bash
cd android
ANDROID_SDK=$HOME/android/sdk ./build.sh    # 需要 build-tools 33 与 JDK 8+
```

无 Gradle，`aapt2 + javac + d8 + apksigner` 直接出包，产物 `netaL-android-<版本>.apk`。

## 已知限制

- 华为后台策略：熄屏/回收后进程无法自行复活，长时任务是「尽量活」，实测全天留存约 60%~70%
- 长时任务申请过于频繁会被系统判滥用（返回 9800005 并冻结一段时间），代码里做了事件合并、重挂退避与冷静期，但仍可能被判定
- 手表熄屏后 WiFi 休眠，调试用 hdc 会掉线
- 车况真值依赖 `carpd/` 在车机上以 root 运行；它怎么开机自启取决于你的车，仓库只给守护脚本本身
- `vdsbridge/` 只有锁态、电源、过渡位三个语义字段，且绑定的是第三方 App 的私有 AIDL，对方升级就可能失效
- 车机端走官方云 API，凭证需自行申请，仓库内不含真实凭证
- 首次签钥匙必须联网；签完之后纯蓝牙通道不受云端影响

## 许可

MIT
