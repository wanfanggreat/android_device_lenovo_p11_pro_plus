# daxService A17 兼容补丁（staging，未入 vendor 树）

修复 R4 实机 `com.dolby.daxservice` 303 次崩溃循环：
`NoSuchMethodError: IPackageManager.setComponentEnabledSetting(ComponentName;III)V`
（栈顶 `DaxApplication.ensureVqeAvailabilityForUser` ← `onCreate`）。

## 根因（精确接口差异）

| 维度 | 原厂 APK 编译时（Android 13） | LOS24 A17 运行时 |
|---|---|---|
| 类 | `android.content.pm.IPackageManager`（framework.jar） | 同名类仍在 |
| 方法 | `setComponentEnabledSetting(ComponentName, int, int, int)` | **签名变更**：`setComponentEnabledSetting(ComponentName, int newState, int flags, int userId, String callingPackage)`（`frameworks/base/core/java/android/content/pm/IPackageManager.aidl:389-390`，新增 `callingPackage`） |
| 描述符 | `(Landroid/content/ComponentName;III)V` | `(Landroid/content/ComponentName;IIILjava/lang/String;)V` |

方法未被删除，是描述符不匹配导致接口方法解析失败。且原厂代码
`catch (Exception e)` 捕获不了 `NoSuchMethodError`（`Error` 子类），异常直达
`Application.onCreate` 使进程死亡、被 AMS 反复重启。

## 修复（smali，仅 `DaxApplication.ensureVqeAvailabilityForUser` 一处方法，5 处替换）

1. `ActivityThread.getPackageManager()`（隐藏 API）→
   `Context.getPackageManager()`（公开 API），赋给同一局部变量，空检查逻辑不变。
2. 两处 `IPackageManager.setComponentEnabledSetting(CN,III)` →
   `PackageManager.setComponentEnabledSetting(CN,II)`（公开 API，`PackageManager.java:10136`；
   A17 实现 `ApplicationPackageManager.java:3324-3328` 以调用方用户 + `mContext.getOpPackageName()`
   填回新签名）。丢弃的 `userId` 在单用户持久应用的 `onCreate` 路径上即当前用户；
   `USER_SWITCHED` 路径为已知限制（公开 API 无按用户变体，见下方风险）。
   同 UID 改自身组件无需 `CHANGE_COMPONENT_ENABLED_STATE` 权限。
3. `.catch Ljava/lang/Exception;` → `.catch Ljava/lang/Throwable;`（+ 处理器内
   `printStackTrace` 接收者类型同步改为 Throwable），使残留 linkage Error 也降级为
   原厂既有的“打印堆栈后继续”行为，与原代码 best-effort 语义一致。

完整 diff 见 `out/smali-diff.txt`（每次运行由脚本重新生成）。

## 用法

```sh
# nixos，FHS 构建环境内运行（系统裸 java 不存在；不需要、也不要改系统工具链）：
~/build/env/los24/result/bin/los24-build -c 'bash device/lenovo/p11_pro_plus/dolby/patch-daxservice.sh'
# 可选参数：patch-daxservice.sh [输入APK] [输出APK]
```

- 输入默认 = vendor 本地树原 APK，先断言 SHA-256 =
  `1bd3303f783d1c7844db6a4f887e1814f38ce55d087ef48ad4ac85ed5a263fd0`，不一致立即退出。
- 工具：源码树自带 `prebuilts/extract-tools/common/smali/{baksmali,smali}.jar` 2.3.3
  （SHA-256 见脚本头部注释），以 `smali -j 1 -a 28` 回编（dex 039，与原厂一致；
  `-j 1` 保证跨运行字节确定性）。无需下载任何外部工具。
- 输出 = `out/daxService-patched.apk`（脚本目录下），并生成 `out/smali-diff.txt`。
  仅替换 `classes.dex`，其余条目逐字节原样复制；原厂 Lenovo 签名条目
  （`META-INF/CERT.SF|CERT.RSA|MANIFEST.MF`）被剥除，产物为未签名状态。
- 幂等：每次自原厂输入重建，zip 元数据固定；两个连续运行的输出 SHA-256 一致
  （验证时为 `38d68986673a92f35b99c07c55e292a2a39aa27472960834b5eba88d89f6269b`，
  注：该值对应当前脚本与工具版本，变更后以当次运行输出为准）。
- 脚本内含回读校验：patched dex 中公开 API 调用恰 2 处、全 dex 无残留
  `IPackageManager->setComponentEnabledSetting`、`catch Throwable` 在位；
  并用 `out/host/.../aapt2 dump badging` 复查包名/版本。
- 不覆盖 vendor 树原文件；不修改任何仓库。

## 接入构建（由主代理落地，本目录不执行）

1. 运行脚本生成 patched APK，核对其 SHA-256（见运行日志尾行）。
2. 将 patched APK 覆盖到 vendor 本地树：
   `vendor/lenovo/p11_pro_plus/proprietary/system_ext/priv-app/daxService/daxService.apk`
   （覆盖前主代理按其流程备份/记录）。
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
`ActivityThread.getPackageManager` ×1（全 dex 中 IPackageManager 的唯一引用点）。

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
- `ServiceManager.getService` ×2（`DaxService`/`AudioServerWatchDog`，A17
  `ServiceManager.java:150` 签名一致）。
- HIDL 通路（`HwBinder.getService` 等）签名在 A17 仍保留，与本补丁无关。

## 已知限制

- `USER_SWITCHED` 路径传入的非当前用户 userId 在公开 API 下被忽略（tile 启停语义
  按调用方用户执行）。该应用 `singleUser=true` 且常驻主用户，实际多用户场景下
  VQE tile 可能不随切换用户更新；原厂行为（按目标用户禁用/启用 tile）无法用公开 API 等价实现。
- VQE 本体在当前顶层 `audio_effects.xml` 中被注释，`isVqeEffectAvailable()` 大概率为 false，
  故预期走“禁用 VqeTileService”分支；补丁后该分支经公开 API 正常执行。

## 验证证据（本机离线）

- 输入 SHA-256 `1bd3303f…263fd0`（断言通过）；输出 SHA-256
  `38d68986673a92f35b99c07c55e292a2a39aa27472960834b5eba88d89f6269b`；连跑两次一致。
- smali diff：`out/smali-diff.txt`（5 行替换）。
- 独立回读 patched dex：`PackageManager;->setComponentEnabledSetting(CN;II)` 恰 2 处、
  `com/dolby/` 下零 `IPackageManager` 引用、`.catch Ljava/lang/Throwable;` 在位。
- `aapt2 dump badging`：`com.dolby.daxservice` versionCode 33 / versionName 13 /
  min·targetSdk 33 不变；APK 条目对照原厂仅消失 3 个签名条目。
- `apksigner verify` 对 patched 产物报 `DOES NOT VERIFY / Missing MANIFEST.MF`（预期，
  构建时平台重签）。
- vendor 树原 APK 未被改动（脚本前后 SHA-256 均为 `1bd3303f…263fd0`）。
- 未构建、未刷机、未写设备；实机崩溃是否消除、DaxService 后续初始化（尤其
  startWatchingRoutes 段）是否放行，需主代理构建刷机后实机采集确认。
