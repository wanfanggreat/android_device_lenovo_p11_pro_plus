# daxService A17 兼容补丁（staging，未入 vendor 树）

修复 R4 实机 `com.dolby.daxservice` 303 次崩溃循环：
`NoSuchMethodError: IPackageManager.setComponentEnabledSetting(ComponentName;III)V`
（栈顶 `DaxApplication.ensureVqeAvailabilityForUser` ← `onCreate`）；
并收窄补丁的异常捕获范围、给音频路由监听段补 LinkageError 捕获。

## 根因（精确接口差异）

| 维度 | 原厂 APK 编译时（Android 13） | LOS24 A17 运行时 |
|---|---|---|
| 类 | `android.content.pm.IPackageManager`（framework.jar） | 同名类仍在 |
| 方法 | `setComponentEnabledSetting(ComponentName, int, int, int)` | **签名变更**：`setComponentEnabledSetting(ComponentName, int newState, int flags, int userId, String callingPackage)`（`frameworks/base/core/java/android/content/pm/IPackageManager.aidl:389-390`，新增 `callingPackage`） |
| 描述符 | `(Landroid/content/ComponentName;III)V` | `(Landroid/content/ComponentName;IIILjava/lang/String;)V` |

方法未被删除，是描述符不匹配导致接口方法解析失败。且原厂代码
`catch (Exception e)` 捕获不了 `NoSuchMethodError`（`Error` 子类），异常直达
`Application.onCreate` 使进程死亡、被 AMS 反复重启。

## 修复（smali，两个方法）

### `DaxApplication.ensureVqeAvailabilityForUser`（5 处替换）

1. `ActivityThread.getPackageManager()`（隐藏 API）→
   `Context.getPackageManager()`（公开 API），赋给同一局部变量，空检查逻辑不变。
2. 两处 `IPackageManager.setComponentEnabledSetting(CN,III)` →
   `PackageManager.setComponentEnabledSetting(CN,II)`（公开 API，`PackageManager.java:10136`；
   A17 实现 `ApplicationPackageManager.java:3324-3328` 以调用方用户 + `mContext.getOpPackageName()`
   填回新签名）。丢弃的 `userId` 在单用户持久应用的 `onCreate` 路径上即当前用户；
   `USER_SWITCHED` 路径为已知限制（公开 API 无按用户变体，见下方风险）。
   同 UID 改自身组件无需 `CHANGE_COMPONENT_ENABLED_STATE` 权限。
3. **收窄捕获**：保留原厂 `.catch Ljava/lang/Exception;` 不动，**新增**
   `.catch Ljava/lang/LinkageError;`（同一 try 区间、同一原厂处理器），处理器内
   `printStackTrace` 接收者由 `Exception` 同步改为共同父类 `Throwable`。
   这取代上一版（`38d68986…`）把捕获拓宽为单个 `Throwable` 的做法：
   现在只有 `LinkageError` 这一类 Error 被额外降级为原厂的
   “打印堆栈后继续”，其余 Error（OOM、AssertionError 等）仍按原厂语义传播。

收窄安全性（以该方法 stock smali 的 try 区间 `:try_start_27 .. :try_end_59` 为准）。
区间内语句只有四类，逐类看其可抛类型：

| 语句（smali） | 可抛 | 收窄后行为 |
|---|---|---|
| `new ComponentName(ctx.getPackageName(), VqeTileService.class.getName())` | `Exception` 系（NPE 等）；类字面量加载失败为 `LinkageError`（`NoClassDefFoundError`） | Exception 照原厂捕获；LinkageError 新增捕获（正是想要的降级） |
| `isVqeEffectAvailable()`：`UUID.fromString(常量)`、`AudioEffect.queryEffects()`、描述符字段访问 | 常量解析失败为 `IllegalArgumentException`（Exception）；`queryEffects()` 失败为 RuntimeException 或返回 null | 均在原厂 Exception 捕获内，行为不变；OOM 等 Error 仍传播（不吞） |
| `new Intent(ctx, VqeService.class)` + `ctx.startService(...)` | `IllegalStateException` 等 RuntimeException | 原厂 Exception 捕获，行为不变 |
| `Log.i(...)` | 正常不抛 | 不变 |

即：需要改语义的只有“链接失败”一类（A17 描述符变化的
`NoSuchMethodError`、类加载 `NoClassDefFoundError`），它们恰是
`LinkageError` 的子类/同类；区间内没有语句依赖“非 LinkageError 的 Error
传播”才能工作（原厂在 Android 13 上这些 Error 本就罕见且会杀进程）。
保留 Exception 捕获使全部原有降级路径字节级不变。

### `DaxService.onCreate` 音频路由监听段（1 处替换，新增一行）

该段 try（smali `:try_start_66 .. :try_end_7a`）内容与证据：

- `ServiceManager.getService("audio")` →
  `IAudioService$Stub.asInterface(...)` → `startWatchingRoutes(observer)`，
  末尾 `iput mAudioService`；这是 `onCreate` 在 `init/initDaxSettings`、
  广播注册、`SettingObserver.register`、`AudioServerWatchDog.setup` 之后的
  最后一段初始化，之后直接 `return`。
- 原厂只 `.catch Landroid/os/RemoteException;`（处理器是
  `StringBuilder.append(Object)` + `Log.w`，与异常具体类型无关）。
  而上述三调用在 A17 均为隐藏/不支持应用使用 API：
  `ServiceManager.getService` 是 `@hide @UnsupportedAppUsage`
  （`frameworks/base/core/java/android/os/ServiceManager.java:148-150`），
  `IAudioService`/`AudioRoutesInfo`/`IAudioRoutesObserver` 均为 `@hide`
  （`media/java/android/media/IAudioService.aidl`、
  `AudioRoutesInfo.java:26`、`IAudioRoutesObserver.aidl:23`），且
  `startWatchingRoutes`/`isBluetoothA2dpOn` 在 A17 的签名与原厂描述符一致
  （`IAudioService.aidl:291,336`，无描述符变化）。
- 判定：签名一致 ⇒ 不会像 `setComponentEnabledSetting` 那样必然因描述符
  不匹配失败；但隐藏 API 运行时拦截（targetSdk 33 的非 SDK API 访问被拒）
  在 ART 解析期表现为 `LinkageError`（`NoSuchMethodError`），且该 try 在
  `onCreate` 内无外层捕获 —— 一旦触发，Error 直达 Service 生命周期使常驻
  进程死亡并可能进入重启循环，前面的初始化成果全部丢失。此修法与
  `DaxApplication` 同原则、成本为新增一行 catch：保留
  `catch(RemoteException)`，新增 `.catch Ljava/lang/LinkageError;` 指向同一
  类型无关处理器；若平台签名 priv-app 实际被放行，新 catch 永不触发，行为不变。
- 未改（仅报告，超出本轮既定范围）：`DaxService$5.dispatchAudioRoutesChanged`
  整段同样只 `catch(RemoteException)`，其中 `isBluetoothA2dpOn()` 若被拦截会把
  LinkageError 抛回 binder 调用方；其宿主当前也在同一 try 内先行调用
  `startWatchingRoutes`，故 onCreate 段不通过时 `$5` 实际不会被回调。
  是否一并补 catch 待主代理按实机日志决定，本轮不扩改。

完整 diff 见脚本输出目录的 `smali-diff.txt`（每次运行由脚本重新生成）。

## 用法

```sh
# nixos，FHS 构建环境内运行（系统裸 java 不存在；不需要、也不要改系统工具链）：
~/build/env/los24/result/bin/los24-build -c 'bash device/lenovo/p11_pro_plus/dolby/patch-daxservice.sh'
# 可选参数：patch-daxservice.sh [输入APK] [输出APK]
```

输入识别（三路）：

- **原厂 APK**（SHA-256 断言
  `1bd3303f783d1c7844db6a4f887e1814f38ce55d087ef48ad4ac85ed5a263fd0`）→ 修补。
- **本脚本已修补的 APK**（不认 SHA 以值认形态：smali 特征探针——公开 API
  调用恰 2 处、`DaxApplication`/`DaxService` 均有 `.catch LinkageError`、
  无残留 `IPackageManager.setComponentEnabledSetting`、无
  `.catch Throwable`）→ 原样复制到输出并提示已修补（幂等）；
  典型场景：产物已落 vendor 树后以树内文件重跑脚本。
- **旧 Throwable 版 patched APK**（SHA-256
  `38d68986673a92f35b99c07c55e292a2a39aa27472960834b5eba88d89f6269b`）→ **拒绝**并提示
  从原厂输入重生成。刻意不按“已修补直接复制”处理：该 APK 正是本轮要收窄的
  旧形态，直接复制会把已证明过宽的捕获带回产物。

工具：源码树自带 `prebuilts/extract-tools/common/smali/{baksmali,smali}.jar` 2.3.3
（SHA-256 见脚本头部注释），以 `smali -j 1 -a 28` 回编（dex 039，与原厂一致；
`-j 1` 保证跨运行字节确定性）。无需下载任何外部工具。

- 输出 = 最后一个参数或 `out/daxService-patched.apk`（脚本目录下），并在其同目录
  生成 `smali-diff.txt`。仅替换 `classes.dex`，其余条目逐字节原样复制；原厂 Lenovo 签名条目
  （`META-INF/CERT.SF|CERT.RSA|MANIFEST.MF`）被剥除，产物为未签名状态。
- 幂等：原厂输入每次自断言字节重建（zip 元数据固定），或已修补输入走复制路径；
  两种路径的重复运行输出 SHA-256 一致（验证值见下）。
- 脚本内含回读校验：patched dex 中公开 API 调用恰 2 处、全 dex 无残留
  `IPackageManager->setComponentEnabledSetting`、`DaxApplication` 中
  `catch(Exception)` 与 `catch(LinkageError)` 在位且无 `catch(Throwable)`、
  处理器接收者为 `Throwable`、`DaxService.onCreate` 中
  `catch(RemoteException)` 与 `catch(LinkageError)` 在位；
  并用 `out/host/.../aapt2 dump badging` 复查包名/版本。
- 不覆盖 vendor 树原文件；不修改除输出与 diff 外的任何文件。

## 接入构建（由主代理落地，本目录不执行）

1. 运行脚本生成 patched APK，核对其 SHA-256（见运行日志尾行）。
2. 将 patched APK 覆盖到 vendor 本地树：
   `vendor/lenovo/p11_pro_plus/proprietary/system_ext/priv-app/daxService/daxService.apk`
   （覆盖前主代理按其流程备份旧 patched 版：当前树内为旧 Throwable 版
   `38d68986…`，备份后替换为本次产物）。
3. 条目不变：`device/lenovo/p11_pro_plus/proprietary-files.txt:1234`、
   `vendor/lenovo/p11_pro_plus/Android.bp` 的 `android_app_import daxService`
   （`certificate: "platform"`，`dex_preopt` 关闭）、
   `p11_pro_plus-vendor.mk` 的 `PRODUCT_PACKAGES` 均不需改。
4. 平台重签：`android_app_import` 以 `certificate: "platform"` 在构建时剥除旧签名并以
   平台证书重签；patched APK 在 staging 中未签名是因为 dex 已变、原 Lenovo 签名必然
   失效。**不要**把 staging 产物直接 sideload 安装测试；如需本机安装冒烟测试，
   先用 testkey（或平台证书）`apksigner sign` 后再装（仅本地验证，和构建产物签名无关）。
5. 注意：重跑 `extract-files`（blob 提取）会用原厂 APK 覆盖 vendor 树文件，届时须重新
   运行本脚本并重新覆盖；建议在 `proprietary-files.txt` 该条目注释旁注明本补丁。

## 其他不兼容调用核查（同一 APK，全 dex smali × A17 源码对照）

已处理（本补丁）：`IPackageManager.setComponentEnabledSetting` ×2 调用点 +
`ActivityThread.getPackageManager` ×1（全 dex 中 IPackageManager 的唯一引用点）；
`DaxService.onCreate` 路由段 LinkageError 捕获（见上）。

仅报告、未处理（A17 签名仍存在同名同描述符，均为 `@UnsupportedAppUsage` 隐藏 API；
平台签名系统应用的放行情况以实机为准，当前证据下无签名不匹配）：

- `IAudioService$Stub.asInterface(ServiceManager.getService("audio"))`、
  `IAudioService.startWatchingRoutes(IAudioRoutesObserver)AudioRoutesInfo`
  （A17 `IAudioService.aidl:336` 签名一致）、
  `IAudioRoutesObserver.dispatchAudioRoutesChanged(AudioRoutesInfo)`
  （A17 aidl 一致）、`AudioRoutesInfo.mainType/bluetoothName` 字段（A17 同名同类型）、
  `IAudioService.isBluetoothA2dpOn()`（A17 `IAudioService.aidl:291` 在）。
  上述 try 块仅 `catch (RemoteException)`，若隐藏 API 放行失败会抛 Error 而非
  RemoteException，`DaxService.onCreate` 中该段会中断后续初始化——风险点，待实机验证。
  （本版已对 onCreate 段补 LinkageError 捕获；`DaxService$5` 回调段未补，理由见上。）
- `ServiceManager.getService` ×2（`DaxService`/`AudioServerWatchDog`，A17
  `ServiceManager.java:150` 签名一致；WatchDog 段本就 `catch(Exception)`，
  且失败仅返回 false 走重试，LinkageError 在该段若触发会被
  `setupAudioServerWatchDog` 的调度路径如何处理待实机，本轮不扩改）。
- HIDL 通路（`HwBinder.getService` 等）签名在 A17 仍保留，与本补丁无关。

## 已知限制

- `USER_SWITCHED` 路径传入的非当前用户 userId 在公开 API 下被忽略（tile 启停语义
  按调用方用户执行）。该应用 `singleUser=true` 且常驻主用户，实际多用户场景下
  VQE tile 可能不随切换用户更新；原厂行为（按目标用户禁用/启用 tile）无法用公开 API 等价实现。
- VQE 本体在当前顶层 `audio_effects.xml` 中被注释，`isVqeEffectAvailable()` 大概率为 false，
  故预期走“禁用 VqeTileService”分支；补丁后该分支经公开 API 正常执行。

## 验证证据（本机离线）

- 输入 SHA-256 `1bd3303f…263fd0`（断言通过）；输出 SHA-256
  `a16d091e16fd3923f7773a023dce736bd8b774a405384a76d17c1a382c463917`；连跑两次一致
  （`cmp` 逐字节相同）。
- smali diff：输出同目录 `smali-diff.txt`（`DaxApplication` 5 处替换 +
  `DaxService` 1 处新增 catch 行）。
- 独立回读 patched dex：`PackageManager;->setComponentEnabledSetting(CN;II)` 恰 2 处、
  全 dex 零 `IPackageManager` 引用、`DaxApplication` 中
  `.catch Ljava/lang/Exception;` 与 `.catch Ljava/lang/LinkageError;` 并存且无
  `.catch Ljava/lang/Throwable;`、处理器 `Throwable.printStackTrace` 在位；
  `DaxService.onCreate` 中 `.catch Landroid/os/RemoteException;` 与
  `.catch Ljava/lang/LinkageError;` 并存（脚本内校验输出 OK）。
- 幂等复制路径：以新 patched APK 为输入重跑，探针通过、输出与输入逐字节一致；
  以旧 Throwable 版 patched APK（`38d68986…`）为输入重跑，按预期拒绝（exit 1）。
- `aapt2 dump badging`：`com.dolby.daxservice` versionCode 33 / versionName 13 /
  min·targetSdk 33 不变；APK 条目对照原厂仅消失 3 个签名条目。
- `apksigner verify` 对 patched 产物报 `DOES NOT VERIFY / Missing MANIFEST.MF`（预期，
  构建时平台重签）。
- vendor 树原 APK 未被改动（脚本前后 SHA-256 均为树内现行 patched 版，本轮未写 vendor 树）。
- 未构建、未刷机、未写设备；实机崩溃是否消除、DaxService 后续初始化（尤其
  startWatchingRoutes 段是被放行还是走新 LinkageError 降级路径），需主代理构建刷机后实机采集确认。
