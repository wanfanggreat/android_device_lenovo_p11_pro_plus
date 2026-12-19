# DolbySettings（独立设置应用 + QS 磁贴）

设备专属的最小 Dolby Atmos 控制面应用（`org.lineageos.dolbysettings`，模块名
`DolbySettings`）：平台签名、priv-app、安装到
`/system_ext/priv-app/DolbySettings/`。它**只读写原厂设置键**，从不创建
`AudioEffect`——应用键值是原厂 daxService 的活（见下「控制链」）。
本目录源码不编译验证（按任务约束由主代理集成构建）。

## 控制链（原厂证据）

原厂链条是三段式：UI 写键 → daxService 监听键并建临时全局 Effect →
DMS/libswdap 处理。本应用复刻第一段，daxService（经
`dolby/patch-daxservice.sh` 修补的原厂 APK）负责第二段：

- daxService `DaxService.SettingObserver` 监听
  `content://settings/global/dlb_dap_state` 与 `…/dlb_dap_profile`
  （`java/system_ext/system_ext/priv-app/daxService/daxService.apk/sources/com/dolby/daxservice/DaxService.java:820-821,869-918`）；
  键变化时新建 `DolbyAudioEffect(1, 0)` 调 `setProfile(i)` / `setDsOn(z)` 后释放。
- 原厂 ZuiSettings `DolbyAtmosPreferenceFragment` 同样以
  `Settings.Global.putInt("dlb_dap_state", 1/0)` 做总开关
  （`…/ZuiSettings.apk/sources/com/android/settings/dolby/DolbyAtmosPreferenceFragment.java:54,61,226-232`），
  其 `setDolbyMode()` 写 `Settings.System "dolby_effect_common"`
  （同文件 `:53,168,286-303`）；原厂 SystemUI `QDolbyAtmosTile` 点击也只翻转
  `dlb_dap_state`（见 `working/07-dolby-atmos-stock.md` §3.3）。
- 因此本应用与原厂 UI 行为同构，且不会与 daxService 重复创建全局 Effect。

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
| DAP Effect UUID（仅检测注册用） | `9d4921da-8225-4f29-aefa-39537a04bcaa` | `com/dolby/dax/DolbyAudioEffect.java:14` |
| 参数编码（仅知识，本应用不用） | set=`setParameter(5,…)`、get=`getParameter(id+5,…)`；`setDsOn`→param 0；`setProfile`→param `167772160`（`0x0A000000`） | `DolbyAudioEffect.java` `setBoolParam/getIntParam/setDsOn/setProfile` |

模式选择时的联动：原厂 `setDolbyMode()` 在关机状态下先把 DsOn 置开再设
profile；本应用等价地在选模式后若键值为关则写 `dlb_dap_state=1`
（`DolbySettingsActivity`），不直接建 Effect。

## 功能与状态口径

- **总开关**：写 `dlb_dap_state`；**模式**：写 `dlb_dap_profile` +
  `dolby_effect_common` 双键。
- **持久化/开机恢复**：键本身存于系统设置，跨重启不丢；界面与磁贴每次显示时
  回读键值（Activity `onStart`、Tile `onStartListening/onClick`）。
  `DolbySettingsApplication` 仅在进程启动时打日志读键值，不启动服务、不建 Effect。
- **路由变化同步**：Activity 监听 `AUDIO_BECOMING_NOISY` 广播刷新；
  Activity/Tile 均以 `ContentObserver` 监听两把 Global 键与 System 键，
  外部改键（系统设置/磁贴/他端）即时回显。
- **文案区分**（P3.4）：页面分「请求状态（设置键值）」=键回读原文，与
  「服务检测（间接）」=daxService 包是否存在 + `AudioEffect.queryEffects()`
  里 DAP UUID 是否注册。两处都不宣称“已生效/正在处理”；日志 tag 统一
  `DolbySettings`，开关/模式写入、键监听、路由广播、检测结果均记日志。
- **不可用态**：daxService 包不存在 → 控件置灰禁用、显示“不可用”文案，
  磁贴 `STATE_UNAVAILABLE` 且点击不写键。包存在但 Effect 未注册时控件仍可用
  （键的消费者可能后启动），仅在检测行如实显示“未注册”。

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

## 权限

只声明 `WRITE_SECURE_SETTINGS`（manifest），并在
`privapp-permissions-org.lineageos.dolbysettings.xml` 白名单授权该项：
`SettingsProvider.mutateGlobalSetting` 对 Global 写入强制
`WRITE_SECURE_SETTINGS`（`frameworks/base/packages/SettingsProvider/…/SettingsProvider.java:1658`），
System 写入在持该权限时放行（同文件 `:2134` 起）。平台签名 priv-app +
白名单是本仓惯例（参照 TvFeedbackConsent 的 `prebuilt_etc` +
`required` 写法，此处经本模块 `Android.bp` 的 `required` 引入，无需改
`device.mk` 的 PRODUCT_COPY_FILES）。包可见性只对 `com.dolby.daxservice`
用 `<queries>` 单包声明，不申请 `QUERY_ALL_PACKAGES`。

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
