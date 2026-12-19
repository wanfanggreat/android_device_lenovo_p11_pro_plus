# DolbySettings（独立设置应用 + QS 磁贴）

设备专属的最小 Dolby Atmos 控制面应用（`org.lineageos.dolbysettings`，模块名
`DolbySettings`）：平台签名、priv-app、安装到
`/system_ext/priv-app/DolbySettings/`。它**只读写原厂设置键**，从不创建
`AudioEffect`——应用键值是原厂 daxService 的活（见下「控制链」）。
本目录源码不编译验证（按任务约束由主代理集成构建）。

## 控制链（原厂证据）

本应用的完整写入链（与原厂同构，借道设置键让 daxService 执行，
不直调 DMS、不自建全局 Effect）：

`DolbySettings 写 Global 键 → SettingsProvider 落库并通知 →
daxService.SettingObserver.onChange → 临时 DolbyAudioEffect(1,0)
调 setDsOn/setProfile → AudioEffect.setParameter(5,…) →
libswdap/DMS 处理`；反向由 DMS 回调经 daxService 的
`profile_change`/`ds_state_change` 广播把实际 profile/state 回写
Global 键（下表行 4）。路径中唯一无消费者的键是 System 键，见下表
第 3 行结论：本应用先写 Global、后尽力写 System 镜像，System 写失败
仅降级为 Global-only 并在 UI/日志标注。

路径前缀（`D:\tb_j716f_zui15` 内）：
`DAX=java/system_ext/system_ext/priv-app/daxService/daxService.apk/sources/`，
`ZS=java/system/system/system/priv-app/ZuiSettings/ZuiSettings.apk/sources/`，
`ZUI=java/system/system/system/priv-app/ZuiSystemUI/ZuiSystemUI.apk/sources/`。

## 三键消费端证据表

| 键 | 监听者/读者（类.方法，文件:行） | 转换 → DMS/Effect 调用 | 缺省与本应用处理 |
|---|---|---|---|
| `Settings.Global dlb_dap_state`（1 开/0 关） | daxService `DaxService$SettingObserver.register/onChange`（`DAX/com/dolby/daxservice/DaxService.java:820-821,825-828,876-883`，注册于 `onCreate:937-939`）；原厂 UI 侧仅回读显示：ZuiSettings `DolbyAtmosPreferenceFragment.getDolbyAudioDsOnValue/syncDolbySwitchPreferenceStatus`（`ZS/com/android/settings/dolby/DolbyAtmosPreferenceFragment.java:82-89,177-181,225-229,389-393`）、ZuiSystemUI `QDolbyAtmosTile.getDolbyAtmosModeOpenStatus`（`ZUI/com/android/systemui/qs/tiles/QDolbyAtmosTile.java:100,251-253`） | `onChange` 以缺省 1 读键（`:877`），与常驻 Effect 的 `getDsOn()` 不同才新建 `DolbyAudioEffect(1,0)`（session 0=全局，`DolbyAudioEffect.java:20-25`）调 `setDsOn(z)` 后释放（`:879-888`）→ `setBoolParam(0,z)`+`AudioEffect.setEnabled(z)`（`DAX/com/dolby/dax/DolbyAudioEffect.java:130-133`）→ `setParameter(5,[paramId=0,1,z])`（`:88-93`）。此路径不直接调 IDms；IDms 只在初始化/路由/回调中使用（`DaxService.java:514,522,528,998-999`） | 缺省 1（`:877`、ZS `:226`、ZUI `:252`）。本应用 `setRequestedOn` 写此键即触发上链；开关回读以此键为准（请求状态，不冒充已生效） |
| `Settings.Global dlb_dap_profile`（0 Dynamic/1 Movie/2 Music/3 Custom 内部） | 同一 `SettingObserver`（`:820,826,868-875`）；模式常量 `DolbyEffectController.PROFILE_*`（`ZS/…/DolbyEffectController.java:8-11`）；原厂 UI 本身不写此 Global 键：ZS `setDolbyMode` 与 ZUI `QDolbyAtmosTile.setDolbyMode` 直接调 Effect 后只写 System 键（ZS `DolbyAtmosPreferenceFragment.java:286-303`、ZUI `QDolbyAtmosTile.java:289-296`） | `onChange` 以缺省 0 读键（`:869`），与常驻 `getProfile()` 不同才新建 `DolbyAudioEffect(1,0).setProfile(i)`（`:870-872`）→ `setIntParam(167772160=0x0A000000,i)`（`DolbyAudioEffect.java:143-149`，先校验 `0<=i<sNumOfProfiles`）→ `setParameter(5,[0x0A000000,1,i])`（`:96-102`）；get 侧为 `getParameter(paramId+5,…)`（`:104-116`）。DMS 侧实际变更再经回调回写本键：`DaxService$1.handleMessage` 对 param `167772160` 发 `profile_change`（`:465-467`），`mIntentReceiver` 以 `mDolbyAudio.getProfile()` 回写（`:151-157`） | 缺省 0（Dynamic）。本应用 `setProfile` 写此键为权威路径；选模式时若关机则联动写 `dlb_dap_state=1`，等价原厂 `setDolbyMode` 的先开 DsOn（ZS `:296-301`、ZUI `:292-295`） |
| `Settings.System dolby_effect_common`（0/1/2） | **原厂真实消费者只有 UI 本身**：ZS `DolbyAtmosPreferenceFragment.onResume` 回读恢复单选（`:168`，写于 `setDolbyMode:303`）；ZUI `QDolbyAtmosDetailView.bindContent/refreshDetailView/initViewVisbility` 回读（`ZUI/…/QDolbyAtmosDetailView.java:64,74,91`，写于 `QDolbyAtmosTile.setDolbyMode:296`，其刷新观察者监听的是另一 System 键 `refresh_state_dobly`，`QDolbyAtmosTile.java:41,78-101`）。**daxService 不监听/不读此键**：`SettingObserver` 只注册两个 Global URI（`DaxService.java:820-821,825-828,857`），daxService 源码无此键名；LOS24 树 `packages/apps/Settings`、`SystemUI`、`SettingsProvider` 亦无引用（本机 grep 无命中），即 LOS24 上无人消费 | 无 → 不产生任何 DMS/Effect 调用。原厂写此键的时机是其 UI 已直接调 `DolbyAudioEffect.setProfile/setDsOn` 之后（ZS `:296-303`、ZUI `:291-296`），仅作 UI 持久化镜像 | 缺省 0。本应用结论：**继续写、但仅作兼容镜像**——先写 Global 权威键、成功后再尽力写 System 键（与原厂 UI 键值语义一致，便于任何日后重引入的原厂同款 UI 回读）；写失败（SecurityException/返回 false）捕获后降级 Global-only，日志与页脚明确标注，不作失败处理、不尝试直调 Effect 补齐（避免与 daxService 重复建全局 Effect） |

参数编码总表（仅证据记录，本应用不使用）：set 为
`setParameter(5, byte[]{paramId(LE32), 1, value(LE32)})`，get 为
`getParameter(paramId+5, …)`（`DolbyAudioEffect.java:88-116`）；
`setDsOn`→param `0` 且 `super.setEnabled(z)`（`:130-133`）；
`setProfile`→param `167772160 (0x0A000000)`（`:148`），
`getProfile` 同 param（`:151-153`）；DAP UUID 在 `:12`。

## 键 / 模式 / 参数 ID 证据表

| 项 | 值 | 原厂出处（`D:\tb_j716f_zui15` 反编译） |
|---|---|---|
| 总开关键 | `Settings.Global` `dlb_dap_state`，1=开 / 0=关，缺省读出值 1 | ZuiSettings `DolbyAtmosPreferenceFragment.java:54,226,232`；daxService `DaxService.java:167,172,877` |
| 模式键（daxService 消费） | `Settings.Global` `dlb_dap_profile`，缺省 0 | daxService `DaxService.java:155-156,820,869`（`profile_change` 回调回写 + SettingObserver 监听） |
| 模式键（原厂 UI 键） | `Settings.System` `dolby_effect_common`，缺省 0 | ZuiSettings `DolbyAtmosPreferenceFragment.java:53,168,303` |
| 模式 0 | Dynamic（AI） | `DolbyEffectController.java:8` `PROFILE_DYNAMIC=0`；`dax-default.xml` profile 0 |
| 模式 1 | Movie | `DolbyEffectController.java:9` `PROFILE_MOVIE=1`；profile 1 |
| 模式 2 | Music | `DolbyEffectController.java:10` `PROFILE_MUSIC=2`；profile 2 |
| 内部模式 3 | Custom（UI 不显式提供；本应用不做选单项，键值为 3 时界面显示“自定义（内部配置 3）”且无选中单选） | `DolbyEffectController.java:11` `PROFILE_NUM=4`；`working/07-…` §3.1 |
| DAP Effect UUID（仅检测注册用） | `9d4921da-8225-4f29-aefa-39537a04bcaa` | `com/dolby/dax/DolbyAudioEffect.java:12` |
| 参数编码（仅知识，本应用不用） | set=`setParameter(5,…)`、get=`getParameter(id+5,…)`；`setDsOn`→param 0；`setProfile`→param `167772160`（`0x0A000000`） | `DolbyAudioEffect.java:88-153`（见上表） |

模式选择时的联动：原厂 `setDolbyMode()` 在关机状态下先把 DsOn 置开再设
profile；本应用等价地在选模式后若键值为关则写 `dlb_dap_state=1`
（`DolbySettingsActivity`），不直接建 Effect。

## 功能与状态口径

- **总开关**：写 `dlb_dap_state`；**模式**：先写权威的
  `dlb_dap_profile`，再尽力写兼容镜像 `dolby_effect_common`
  （失败降级 Global-only，见证据表第 3 行）。
- **持久化/开机恢复**：键本身存于系统设置，跨重启不丢；界面与磁贴每次显示时
  回读键值（Activity `onStart`、Tile `onStartListening/onClick`）。
  `DolbySettingsApplication` 仅在进程启动时打日志读键值，不启动服务、不建 Effect。
- **路由变化同步**：Activity 监听 `AUDIO_BECOMING_NOISY` 广播刷新；
  Activity/Tile 均以 `ContentObserver` 监听两把 Global 键与 System 键，
  外部改键（系统设置/磁贴/他端）即时回显。
- **文案三行区分**（P3.4 + 本轮修正）：①「请求状态（设置键值）」=键回读
  原文；②「服务检测（间接）」第一部分=包存在 + 进程探针（存活/未运行/
  未知）；③同块第二部分=DAP 注册探针（已注册/未注册/未知）。块末固定
  一行「实际启用状态：未知（仅间接探针）」——实际启用只能经进程存活+
  键值间接推断，本应用不自建 Effect 读回，故不确认。任何一处都不宣称
  “已生效/正在处理”；日志 tag 统一 `DolbySettings`，开关/模式写入
  （含降级）、键监听、路由广播、三层可用性探针结果（`availability probe:
  packagePresent=… process=… registration=… usable=…`）均记日志。
- **可用性三层判定**（`DolbyState.probeAvailability`，Activity/Tile/
  Application 共用同一快照）：可用 = 包存在 ∧ 进程存活 ∧ Effect 已注册，
  任一层为否/未知即不可用。进程探针细节：以
  `ActivityManager.getRunningAppProcesses()` 匹配 `processName` 或
  `pkgList` 含 `com.dolby.daxservice`（原厂无 `android:process`/
  `sharedUserId`，进程名即包名，`daxService.apk/resources/AndroidManifest.xml:7,44-52`）；
  A17 的 AMS 在调用方无 `REAL_GET_TASKS` 时按 UID 过滤（树内
  `services/…/am/ProcessList.java:4411-4424` 的 `getRunningAppProcessesLOSP`、
  `services/…/wm/ActivityTaskManagerService.java:3809-3833` 的
  `isGetTasksAllowed`），daxService 为异 UID 故必须先检查
  `checkSelfPermission(REAL_GET_TASKS)`，未授予直接判 UNKNOWN 而非误判
  未运行；授予后列表无此进程才判 NOT_RUNNING，单次 ALIVE 仅代表探针
  时刻存活、并不排除崩溃环（R4 已知情形下探针多半为 NOT_RUNNING/瞬时
  ALIVE，仍以页脚“未知”口径呈现，不宣称稳定工作）。注册探针仅
  `AudioEffect.queryEffects()` 找 UUID（树内
  `media/java/android/media/audiofx/AudioEffect.java:631-633`），只查不建。
- **不可用态**：三层任一未全正 → 控件置灰禁用、磁贴
  `STATE_UNAVAILABLE` 且点击不写键（Tile 以同一快照判定，`onClick`
  只探针一次并复用）。这修正了旧口径“包存在即控件可用”：R4 实机
  daxService 崩溃环（包在、进程不在/不稳）时页面显示进程未运行/
  未知与“服务不可用”页脚，不再误导为可正常工作。
- **System 键降级**：模式写入先 Global 后 System；System 写被拒/
  失败 → 页脚显示“已降级为仅写 Global 键”并记日志，Global 键与
  daxService 消费链不受影响（见证据表第 3 行）。

## 入口集成方式与缺口

系统设置里没有任何“外部应用往声音子页塞一行”的公开机制：AOSP/LOS24 的
`sound_settings.xml` 是 Settings 应用内硬编码的偏好树
（`packages/apps/Settings/res/xml/sound_settings.xml`）。
本应用按可行的最小方式提供三条入口，**不改 frameworks/base 与 Settings 应用**：

1. **设置仪表盘外部磁贴**：Activity 声明
   `com.android.settings.action.EXTRA_SETTINGS` intent-filter 及
   `com.android.settings.category=…category.ia.sound`、title、icon 元数据；
   系统应用会被 SettingsLib `TileUtils`（`frameworks/base/packages/SettingsLib/…/TileUtils.java:80,280-345`，
   要求 `resolved.system`）收进设置仪表盘的声音分类。**缺口**：此为仪表盘分类
   条目，不等于嵌进「声音和振动」页内的偏好行；是否在该分类页显示仍以主代理
   构建后实机为准。
2. **QS 长按**：Activity 声明
   `android.service.quicksettings.action.QS_TILE_PREFERENCES`；
   SystemUI `CustomTile.getLongClickIntent()`（`frameworks/base/packages/SystemUI/…/CustomTile.java:393-408`）
   按包解析该 Activity 作为长按目标。
3. **显式启动**：Activity 导出并声明 `MAIN`/`DEFAULT`（无 `LAUNCHER` 类别，
   不进桌面图标），可经 `am start`/磁贴长按打开。

若产品要求「设置→声音和振动」页内原生一行，需在 Settings 应用
`sound_settings.xml` + 对应控制器里新增入口（frameworks/base 改动），
超出本任务文件边界，列为后续项。

## QS 磁贴与 A17 API

- 同应用 `DolbyTileService`：点击翻转 `dlb_dap_state`（与设置页同一写路径、
  同一键为状态源）；长按走上条 QS_TILE_PREFERENCES 机制进设置页；
  `onStartListening` 注册键监听，QS 打开期间与设置页双向同步。
- A17 API 核对（树内 `frameworks/base/core/java/android/service/quicksettings/TileService.java`）：
  `startActivityAndCollapse(Intent)` 已弃用且在 UPSIDE_DOWN_CAKE+ 抛
  `UnsupportedOperationException`（:421-435），替代为
  `startActivityAndCollapse(PendingIntent)`（:445）。本磁贴无手动拉起
  Activity 的回调路径（TileService 无长按回调），故不用该 API；
  若将来需要手动拉起，必须用 PendingIntent 重载。Tile 状态设置使用
  `Tile.setState/setLabel/setSubtitle/setStateDescription/updateTile`
  （`Tile.java:117,171,187,224,236`）。

## 权限（A17 树核对，`~/android/lineage-24/frameworks/base`）

本应用为平台签名 priv-app，manifest 声明两项权限并在
`privapp-permissions-org.lineageos.dolbysettings.xml` 白名单授权
（经本模块 `Android.bp` 的 `required` 引入，无需改 `device.mk`）：

- `WRITE_SECURE_SETTINGS`：**Global 写必需**——
  `packages/SettingsProvider/src/…/SettingsProvider.java:1658`
  `mutateGlobalSetting` 先 `enforceHasAtLeastOnePermission(
  WRITE_SECURE_SETTINGS)`（无权抛 SecurityException）；**System 写
  由此覆盖**——同文件 `:2134-2144` `mutateSystemSetting` 在持该权限时
  跳过 `WRITE_SETTINGS` app-op 检查，其后 `:2156,2380-2404` 的受限键
  检查对 `PRIVATE_FLAG_PRIVILEGED` 的 priv-app 直接放行。故本应用不
  申请 `WRITE_SETTINGS`：两键共用 `WRITE_SECURE_SETTINGS` 一项即可。
  客户端 `Settings.Global/System.putInt` 返回 boolean，provider 侧
  拒绝以 SecurityException 传播——`DolbyState` 对每个写都捕获
  SecurityException（及 RuntimeException）记日志并返回失败，System
  键失败时 UI 降级 Global-only（见上），Global 键失败时回读值不变、
  页面如实回显；读键异常同样捕获并回落原厂缺省值，不崩溃。
- `REAL_GET_TASKS`（`signature|privileged`，定义见树内
  `core/res/AndroidManifest.xml:3816-3818`）：仅供进程探针解除 AMS
  的 UID 过滤（见上「可用性三层判定」）；代码只比对进程名/包名，
  不读任务栈或任何进程内信息。未获授时探针判 UNKNOWN 并按不可用
  呈现。平台签名满足 signature 分支、白名单满足 privileged 分支，
  第三方应用不可获得。
- 包可见性只对 `com.dolby.daxservice` 用 `<queries>` 单包声明，
  不申请 `QUERY_ALL_PACKAGES`。

## 为何不移植 AudioFlinger `EffectDapController`

原厂 `libaudioflinger.so` 的 `EffectDapController` 负责识别 DAP
descriptor、按播放线程/音轨下发 param `0x12`（bypass）/`0x14`（thread）/
`0x15`（track flags）与 offload 更新，`DlbVqeCallback` 向 DMS 通知音轨增删
（`working/07-dolby-atmos-stock.md` §1.2-5、§6）。但**基础 DAP 不依赖它**：
全局 DAP 由 daxService 经标准 `AudioEffect`（session 0）创建，
`libswdap` 的 `DapEffectContext::setParam` 自行处理 param 0/4/5… 并连 DMS
（同文件 §1.2-3）。没有 `EffectDapController` 时缺的是逐轨 bypass/offload
策略与 VQE 音轨通知（VQE 在顶层 `audio_effects.xml` 未启用），不是主处理链。
A17 AudioFlinger 已 AIDL 化，移植成本/风险单独成任务；本任务不移植，
仅记录残余风险：offload 轨的 bypass 行为可能与原厂不同，待实机听感/日志验收。

## 静态核对范围

本目录仅做静态检查（XML 语法、Android.bp 结构、Java 符号与资源 id
对照），未编译、未刷机（按任务约束）。
