# carpd —— 车机侧车况守护

车机上跑的一个小 daemon：以 root 身份通过 `car_service` 直接读 VHAL，把 55 项车况汇总成 JSON 走一个极简 HTTP 接口，给手机端 / 手表端 / 服务端取数。配套一个看护脚本，负责「车机重启、下电、进程被杀之后自己回来」。

代码 400 行，零依赖，编译产物是一个 15 KB 的 dex。

## 为什么不能用普通 App 干这件事

```
普通 App 进程                       carpd（app_process64，adbd 的 root seclabel 下）
  uid=u0_aXX, CapBnd=0                 uid=0, 能进 car_service
  读私有属性 → SecurityException        ICarProperty.getProperty 直接通
  拿不到 CAR_VENDOR_EXTENSION 属性      area/propId 全开
```

车机上 1434 项属性里只有 637 项对普通 App 可见，其余 747 项要 vendor 权限；而车况里最值钱的那批（门锁位、充电枪、胎压、挡位、座舱温度）大多在后半段。所以这份代码注定要以 root 跑，不能塞进 APK。

## 部署

```bash
# 1. 编 dex（本机 Linux，需要 android-33 SDK 与 JDK 8+）
ANDROID_SDK=$HOME/android/sdk ./build.sh        # → carpd.dex

# 2. 推到车机（车机只有 shell，没有 adb push 时按 3000 字符分块 base64 追加再解码）
#    或用你能用的任何方式把它放到 /data/local/tmp/carpd.dex
ls -l /data/local/tmp/carpd.dex                 # 确认字节数与本地一致

# 3. 先试跑一个备用端口，确认能连上 car_service
setsid app_process64 -Djava.class.path=/data/local/tmp/carpd.dex:/system/framework/android.car.jar \
  /system/bin CarPropDaemon 26009 > /data/local/tmp/carpd_test.log 2>&1 &
cat /data/local/tmp/carpd_test.log
# 期望：{"ok":true,"listen":26009,"props":55,"writable":12}

# 4. 正式起（26002），然后交给看护
#    把 carpd.sh 一起传到 /data/local/tmp/ 下，然后：
setsid sh /data/local/tmp/carpd.sh &
```

常用：`/data/local/tmp/carpd.log`（进程输出）、`carpd_watch.log`（拉起记录）、`carpd.lock`（boot_id + pid）。

## 接口

单线程 accept，只认第一行请求行，够用就行：

```
GET /props                        全部属性
GET /props?id=soc                 单项（name，或 0x 十六进制 id）
GET /set?op=hvacPower&value=1     白名单内写入
GET /writelog                     最近 200 条写入（含写后回读值）
```

返回形如：

```json
{"ok":true,"pollAt":1765600000000,"err":"","props":{
  "lockAll":{"id":"0x16204a02","v":1,"ts":1765599999000},
  "soc":{"id":"0x11600389","v":63,"ts":1765599998000},
  "hvacTempL":{"id":"0x25600b1f","v":24.5,"ts":1765599997000}}}
```

`ok` 表示「至少成功轮询过一次」，`pollAt` 是最后一次成功时间；某项的 `err` 非空就是这一项读失败（车端空实现会读到 `null`，`v` 为 `null` 时同样带 `err:"null"`）。判断车况是否新鲜一律用 `ts`，不要用 `ok`。

两条轮询线程：area 0（车身/电池/锁/充电）200ms，area 1（温度/挡位/雨刮等慢变量）2s。车机下电后读到的仍是最后一次成功的值，所以消费方必须按 `ts` 判活，别把旧值当现在。

## 写入守卫

可写白名单 12 项（空调开关/左右设定温度/风量/自动/除霜、四个座椅加热、两个座椅通风），每次写入前先读挡位与车速：

```java
if (gear != 4)      return "不是 P 挡";        // 4 = P
if (speed > 0.5f)   return "车在动";
```

写完 400ms 回读，`/writelog` 里能查到「谁在什么时候把哪项改成什么、实际变成了什么」。这个守卫是硬编码的，不要在消费方绕开它去直接调 ICarProperty —— 那等于放弃唯一的风控点。

## 「留存」是怎么做的

```
carpd.sh
  ├─ 读 /proc/sys/kernel/random/boot_id
  │    lock 文件里 boot_id 一致且 pid 还活着 → 直接退出（防重复拉起）
  │    boot_id 变了（= 车机重启过）          → 清掉上个 boot 的看护，抢锁
  ├─ 每 20 秒 pgrep '[C]arPropDaemon <端口>'
  │    不在 → setsid app_process64 重新拉起，日志记一行
  └─ 可选：/data/local/tmp/easytier/hs.sh 存在就拉起节点，并补网关 /32 路由
```

`pgrep` 的 pattern 用 `[C]arPropDaemon` 是必要的：不加方括号的话 pattern 会匹配到 pgrep 自己所在的命令行，永远判定「进程在」。

至于「车机重启后谁来启动 carpd.sh」——本仓库不含这一段：实际部署里靠车机自己的开机钩子或一条常驻的 adb 通道在开机后执行 `sh /data/local/tmp/carpd.sh`。用什么方式取决于你的车怎么开机自启，脚本本身写成可重复执行（幂等），多启动几次也无害。

## 扩白名单

`PROPS` 每行 `{名称, propId, area}`，加一项就多读一项，代价极低；但**「可读」不等于「有值」**：

1. 先全量枚举可读属性（result 不是 `SEC:android.car.permission.*`）；
2. 再在真正上电/充电时采一份有值 dump；
3. 两个集合取交集，只有交集里的项值得加 —— 本车实测一批看着最值钱的项（热失控、绝缘、母线电压、DTC、精确里程、车外温度）都是空实现，读成功但值恒为 `null`，加进去只会得到一行 `"v":null`。

加的项多了记得同步告诉使用方：`props` 数变了（启动日志里的 `"props":N`）。

## 已知限制

- 只在哪吒 L（HZEP32，骁龙 8155）上跑过，别的车型属性 id 与 area 都不同，`PROPS` 要重做
- 依赖车机私有 `android.car` 实现：全程反射，链接不会失败，但方法签名变了会退化成 `err`
- `/data/local/tmp/carpd.dex` 在车机下电/唤醒后可能被改回旧版本（实测发生过），靠启动日志里的 `props` 数确认当前跑的是哪一版
- 无鉴权：只监听车机内网/组网地址，别往公网暴露 —— 谁能访问 26002 谁就能读车况、在 P 挡下开关空调
