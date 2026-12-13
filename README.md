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
- **车辆数据桥**（`vdsbridge/`，Android App）：不 root 的取数通道，借第三方共享服务读锁态/电源

> 仅用于车主自用与学习，与原厂无任何关系。**不提供任何服务端、凭证或证书**；仓库里所有服务器地址、密钥、车端标识都是占位符。

## 想把它跑起来

三条路线，按你要的功能挑一条：

| 路线 | 要补什么 | 得到什么 |
|---|---|---|
| **A 纯蓝牙** | 只改车机蓝牙 MAC | 无感解锁、离车上锁。不联网也能开门 |
| **B A + 自建后端** | 再加一台 HTTP 服务器（几个只读端点） | 车况实时、远程车控、寻车、360 取图 |
| **C B + 更新/备份/分享** | 再加版本、备份、分享接口 | 全部功能 |

**📖 [用 AI 把你的 App 还原出来 → docs/RESTORE-WITH-AI.md](docs/RESTORE-WITH-AI.md)**

那份文档里有：占位符逐项清单、可直接粘给 AI 的提示词、自建后端的接口契约（字段名与代码里的解析一致）、
以及装上去之后按什么顺序自检。最短路径只有三步：

```
① core/AutoUnlock.ets 改成你的车机 MAC
② 用自己的调试证书签名（发布签名的 HAP 不能用 hdc 安装，报 9568322）
③ 装到手机上，靠近车
```

## 功能

| 模块 | 手机端 | 手表端 | 车机端 |
|---|---|---|---|
| 蓝牙数字钥匙 | BLE 直连车机，靠近解锁、离车上锁，支持熄屏/后台 | 同左，抬腕即扫 | BLE 直连，前台服务常驻 |
| 远程车控 | 闭锁、解锁、空调、尾门；蓝牙优先、失败回落云端 | 解锁 / 闭锁 | 闭锁、解锁、空调、寻车 |
| 车况实时 | 55 项 VHAL 真值（门窗、空调、座椅、充电、胎压、挡位等），秒级刷新 | 电量/续航/门锁摘要 | 同手机端 |
| 360 环视 | 云端拍照取图 + 车机拼接图，标注拍摄时间 | — | 取图 |
| 保活 | 车钥匙长时任务 + 独立定位长时任务 + 挂起自动重挂 + WorkScheduler 跨重启巡检 | 长时任务 | 前台服务 + 开机自启 |

三端共用同一套车控协议：BLE 握手与加密帧、云端接口、钥匙下发流程一致，界面与保活手段按平台各自重写。

**开门不需要联网。** 解锁路径（会话/自动解锁/钥匙数据）对云端的引用是 0 处，车端本地就有白名单副本；
断网、掉线、未登录都能开。只有「刚签发或刚改期限的新钥匙」需要车机联网从云端同步一次。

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
vdsbridge/                车辆数据桥（Android App，零 root：AIDL 读共享服务 → 本地 :26001）
docs/                     还原指南、后端契约
AppScope/                 应用级配置（版本号、图标）
```

## 占位符一览

| 换什么 | 在哪 | 不改的后果 |
|---|---|---|
| 云端凭证 `APP_ID/APP_KEY/APP_SECRET` | `core/Api.ets`、`android/src/.../Api.java` | 发码返回 `30255`，界面显示「密钥失效」 |
| 服务器地址 `HOSTS[]` | `core/{Updater,Share,Accounts,Backup,CarLoc}.ets`、`android/.../{Updater,Backup,ParkApi,Crash,ShareClient,AccountsClient}.java` | 车况/更新/备份不可用（蓝牙不受影响） |
| 蓝牙 MAC 与广播名 | `core/AutoUnlock.ets`、`AutoUnlock.java` | 自动解锁扫不到车 |
| 备份口令 | `core/Backup.ets`、`Backup.java` | 备份写不进去 |
| 明文 HTTP 放行 | `resources/base/profile/network_config.json`、`android/res/xml/network_security_config.xml` | 用 `http://` 连内网会被系统拦 |

末尾那句「不改的后果」是排查时最有用的：**能发码失败就是凭证，能开车门但车况空白就是地址。**

## 后端接口

客户端只用 HTTP，主要几个（完整契约见 [docs/RESTORE-WITH-AI.md](docs/RESTORE-WITH-AI.md)）：

```
GET  /car/status      车况快照
GET  /lock            锁态/电源（秒级）
GET  /car             车辆位置
GET  /car/set?op=&value=   远程写（回读校验）
GET  /findcar/*       360 取图
GET  /charge/live     充电实时（可选）
GET  /versions.json   自更新（可选）
/acct/* /backup* /share*   账号、备份、分享（可选）
```

服务端实现不在本仓库内，也不提供。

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
- 云端接口凭证需自行取得，仓库内不含真实凭证；拿不到就只能走纯蓝牙路线
- 首次签钥匙必须联网；签完之后纯蓝牙通道不受云端影响

## 许可

MIT
