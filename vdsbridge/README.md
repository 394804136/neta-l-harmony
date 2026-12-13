# 车辆数据桥（com.netal.vdsbridge）

**不 root 也能读到车况**的取数工具：绑定车机上「美式」（`io.github.netamade`）那份 App 的车辆数据共享服务，按 0.5 秒一轮轮询拿 56 字节快照，落地成 JSON，再由本机 `:26001` 的极简 HTTP 接口对外提供。

配套 6 个探测 Activity，用来扫 VHAL 属性面（哪些可读、哪些真有值）。

## 它解决什么问题

车况真值最干净的路子是 `carpd`（root 直读 car_service）。但不是所有场景都能拿 root，或者不想让一个 root 进程常驻。这时还有第二条路：车机上已经有一个以 vendor 权限跑着的「美式」，它对外暴露了 AIDL 服务，普通 App 只要声明它那条 `normal` 级权限就能 bind。

```
美式进程（uid 有 CAR_VENDOR_EXTENSION）
   └─ IVehicleDataService.transact(2)  →  56 字节快照
        [8]  0=正常  65535=过渡
        [9]  锁态 1=已闭锁 2=已解锁
        [10] 电源 1=下电 2=上电
        [11..12] 快照时间戳（毫秒，int64）
本 App（普通 uid）
   └─ 0.5 秒轮询一次 → 变化即入库 → GET http://127.0.0.1:26001/state
```

代价是：数据受制于人（美式不主动推，只能轮询），字段只有锁态/电源，想要 55 项还是得走 `carpd`。两条通道互补：`carpd` 给全量真值，`vdsbridge` 给「零 root 的锁态与电源」。

## 装与跑

```bash
ANDROID_SDK=$HOME/android/sdk ./build.sh      # → build/vdsbridge.apk（29 KB，无需 res）
```

```bash
adb install -r build/vdsbridge.apk
adb shell am start-foreground-service -n com.netal.vdsbridge/.VdsService
curl -s http://127.0.0.1:26001/state
```

首次启动要点：允许定位权限（`DriveUploader` 行驶中上报位置用），并确认车机上装着美式且版本没换（换版本后 binder 描述符/字段偏移可能变，`transact(2)` 会拿到空或错位数据）。

`BootReceiver` 监听开机广播自启；`VdsService` 是 `foregroundServiceType=dataSync` 的前台服务，`stopWithTask=false`。

## 目录

| 文件 | 作用 |
|---|---|
| `VdsCore.java` | 绑服务、`transact(2)` 解析 56 字节快照、本地 HTTP `:26001`、状态/日志文件 |
| `VdsService.java` | 前台服务，5Hz 轮询驱动 |
| `VdsActivity.java` / `BootReceiver.java` | 透明入口、开机自启 |
| `DriveUploader.java` | 行驶中把位置上报到 `/phoneloc`（内网优先、失败换公网） |
| `ProbeMatrix/Props/Sub/6/Car/Sweep.java` | 探测用：矩阵/单属性/子类型/6 组/直读 VHAL/全量扫描 |

`ProbeCar` 那次试验的结论值得记下来：**普通 uid 用反射调 `android.car.Car`/`CarPropertyManager` 读不到私有属性**（`CapBnd=0`，没有 vendor 权限），所以这条路只能走 AIDL 借道，不能自己直读。

## 需要自己填的占位符

| 位置 | 内容 |
|---|---|
| `DriveUploader.java` | `LAN` / `WAN` 两个上报地址（`192.168.1.10:2999`、`neta.example.com:10845` 都是占位） |
| `ProbeSweep.java` | `BASES` 探测用的服务地址 |

其余没有外部依赖，也不需要密钥。

## 已知限制

- 只对 `io.github.netamade` 这一个 App 的私有 AIDL 有效；它升级可能改描述符、改字段偏移，届时手动对齐
- 美式不推流，只能轮询；0.5 秒能跟上锁态变化，但比 `carpd` 的 200ms 慢
- 只有锁态、电源、过渡位三个语义字段，别指望从这里拿电量/胎压
- 依赖 `usesCleartextTraffic` 与明文 `:26001`，只在车机本机/内网用，别暴露到公网
