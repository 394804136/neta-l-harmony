# 本机构建环境与打包说明（2026-10-21）

只打包，不签名。产物是 `entry-default-unsigned.hap`。

## 一、装了什么

| 组件 | 版本 | 位置 |
|---|---|---|
| Node.js | 24.20.0 | `C:\tools\node`（已加入用户 PATH） |
| JDK | Microsoft OpenJDK 17.0.20.101 | `C:\Program Files\Microsoft\jdk-17.0.20.101-hotspot`（已设 `JAVA_HOME`） |
| OpenHarmony SDK | 26.0.0.38（API 26） | `E:\ohos-sdk\sdkroot\26.0.0\{ets,js,native,toolchains,previewer}` |
| hvigor | 6.26.8 | 工程内 `hvigor\hvigor-node-modules` |
| hvigor-ohos-plugin | 6.26.8 | 同上 |

SDK 来源：`https://repo.huaweicloud.com/openharmony/os/7.0-Release/ohos-sdk-windows_linux-public_20260829.tar.gz`（3.42 GB，开源 SDK，不需要华为账号）。
hvigor 来源：`https://repo.harmonyos.com/npm/`（不是 npmjs，国内可达）。

**注意 SDK 目录布局**：hvigor 6 要求 `{sdk.dir}/{版本号}/ets`，不是 `default/openharmony/ets`。放错会报 `SDK management mode has changed`。

## 二、怎么构建

双击或执行：

```powershell
powershell -ExecutionPolicy Bypass -File build-hap.ps1
```

产物：`entry\build\default\outputs\default\entry-default-unsigned.hap`（282 KB，sha256 `a43d7966…00b253`）。

脚本内部等价于：

```powershell
$env:DEVECO_SDK_HOME     = 'E:\ohos-sdk\sdkroot'
$env:OHOS_BASE_SDK_HOME  = 'E:\ohos-sdk\sdkroot'
$env:JAVA_HOME           = 'C:\Program Files\Microsoft\jdk-17.0.20.101-hotspot'
$env:NODE_PATH           = '<工程>\hvigor\hvigor-node-modules\node_modules'
node hvigor\hvigor-node-modules\node_modules\@ohos\hvigor\bin\hvigor.js `
     --mode module -p product=default -p buildMode=debug assembleHap --no-daemon
```

`local.properties` 里写了 `sdk.dir=E:/ohos-sdk/sdkroot`。

## 三、为适配本机 SDK 做的配置改动

原来工程是 HarmonyOS SDK 5.0.0(12) 的配置，本机装的是 OpenHarmony 26.0.0，必须改这几处，否则构建失败：

| 文件 | 原值 | 新值 | 原因 |
|---|---|---|---|
| `build-profile.json5` | `compatibleSdkVersion: "5.0.0(12)"`、`runtimeOS: "HarmonyOS"` | `compileSdkVersion/compatibleSdkVersion: "26.0.0"`、`runtimeOS: "OpenHarmony"` | OpenHarmony 项目必须显式给 `compileSdkVersion`；API ≥26 要求字符串 `26.0.0` |
| `hvigor/hvigor-config.json5` | `modelVersion: "5.0.0"` + `hvigorVersion` | `modelVersion: "6.0.0"`，删掉 `hvigorVersion` | 6.x 的 schema 不再接受 `hvigorVersion`；字符串版本号需要 modelVersion ≥6 |
| `oh-package.json5` / `entry/oh-package.json5` | `modelVersion: "5.0.0"` / 无 | `6.0.0` | 同上 |
| `entry/src/main/module.json5` | `deviceTypes: ["phone"]` | `["default"]` | API 26 用 `default` 取代 `phone` |

**如果要把这个工程拿回 Huawei 的 DevEco + HarmonyOS SDK 构建，这四处要改回原值**，否则会报 SDK 不匹配。

## 四、构建过程中修掉的 ArkTS 严格模式错误

第一次跑 `CompileArkTS` 报了 4 个，都是本次新增代码引入的：

1. `AutoUnlock.ets:199/217 structural typing is not supported` —— ArkTS 不支持泛型结构类型推断。
   改法：`UnlockPolicy.pickTarget` 去掉泛型 `<T extends DeviceLike>`，直接用 `DeviceLike`；`ScannedDevice extends DeviceLike`；`attemptConnect(dev: DeviceLike)`。
2. `Index.ets:31 'wantAgent' has no exported member named 'WantAgent'` —— 该类型没导出。
   改法：去掉类型标注，让 `getWantAgent()` 的返回值自己推断。

剩 60 条是 WARN（`Function may throw exceptions`、`showToast deprecated`），既有代码本来就有的，不影响打包。

## 五、关于不签名

`build-profile.json5` 里 `signingConfigs: []`，hvigor 会打一条 WARN 并跳过签名：

```
> hvigor WARN: Will skip sign 'hap'. No signingConfigs profile is configured in current project.
```

产物是 unsigned HAP。**它装不进 HarmonyOS 手机** —— `hdc install` 会报 `9568320 no signature file`。要用的话得在 DevEco 里配华为账号自动签名，或者走企业分发。

## 六、HAP 里有什么

```
module.json                    1919 B
resources.index                 996 B
resources/base/media/app_icon.png 517 B
resources/base/profile/main_pages.json 23 B
ets/modules.abc              140036 B   ← 编译后的 ArkTS 字节码（含 AutoUnlock/UnlockPolicy）
ets/sourceMaps.map            84245 B
rpcid.sc                      59398 B
pack.info                       531 B
pkgContextInfo.json             136 B
```

9 个条目，282 KB。`modules.abc` 140 KB 说明 ArkTS 确实被完整编译进去了。
