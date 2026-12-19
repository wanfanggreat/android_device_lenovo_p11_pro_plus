# SPEAKER_SAFE ACDB 14/15 诊断（TB-J716F LOS24 R3，只读静态分析，2026-12-19）

结论先行：**不改映射，保留 `SPEAKER_SAFE` = 14（HAL 默认值）。**
静态证据不足以证明“正确映射应为 15”；相反，R3/CAF HAL 与全部 QTI
`audio_platform_info*.xml` 的既有设计就是 `SPEAKER_SAFE` 无 XML 条目、
取 HAL 内建表 14，而 `SPEAKER` 由 XML 覆写为 15。内核日志中
`dev_acdb_id=15` 的写入者未能由静态代码唯一归因（见“未闭合点”）；
在实机抓到 HAL 侧日志（见“给子代理 B / 主代理的日志点”）之前，
把 `SPEAKER_SAFE` 改成 15 会同时改变该设备全部流的 ADM/AFE 校准请求，
属于无证据的调音变更。本文件只记录诊断，不改任何配置行为。
17 个 ACDB 文件保持不动（与 stock 同哈希，见 08 报告）。

## 症状（设备运行日志，2026-12-19 08:12 播放窗口）

`evidence/device/logcat_all.txt:34717-34727`：AFE 端口 `0x1000`
（PRI_MI2S_RX）启动时 `dev_acdb_id[40]=15`，而内核已加载的
`AFE_COMMON_RX_CAL`（cal_type 0）块只有 `acdb_id=14`（48 kHz），
`AFE_TOPOLOGY_CAL`（cal_type 8）无匹配块 →
`AFE set topology id 0x0 ... ret -22`、`no matching cal_block found`；
独立的 `afe_send_hw_delay ... delay_usec 474 status 0` 成功，播放继续。

## 静态写入链（全部为源码/配置直接可见）

1. HAL 设备表默认值：`hardware/qcom-caf/sm8250/audio/hal/msm8974/platform.c`
   - `:839` `[SND_DEVICE_OUT_SPEAKER] = 14`（默认，随后被 XML 覆写）；
   - `:845` `[SND_DEVICE_OUT_SPEAKER_SAFE] = 14`；
   - `:11660` `platform_get_spkr_prot_snd_device()`：保护未启用时原样返回；
     启用时 `SPEAKER_SAFE` 仍返回自身（不映射到 SPEAKER/PROTECTED）。
2. XML 覆写：R3 因卡名 `kona-mtp-snd-card` 走 internal-codec 分支加载
   `audio_platform_info_intcodec.xml`
   （`platform.c:3430-3431`，`PLATFORM_INFO_XML_PATH_INTCODEC_NAME`）。
   该文件 `<acdb_ids>`（第 123 行起）：`SPEAKER=15`、`SPEAKER_REVERSE=15`、
   `SPEAKER_PROTECTED=124`、`SPEAKER_EXTERNAL_1/2=14`、四角 201–208；
   **全文无 `SND_DEVICE_OUT_SPEAKER_SAFE` 条目**（三份 vendor XML 均无，
   stock 与 R3 逐字节同哈希）。
   `hal/platform_info.c:433` `process_acdb_id()` 只覆写 XML 列出的设备，
   故加载后 `SPEAKER→15`，`SPEAKER_SAFE` 保持表默认 **14**。
3. HAL 下发计算：`platform_get_snd_device_acdb_id()`（`platform.c:5043`）
   先过 spkr-prot 映射再查表；`platform_send_audio_calibration()`
   （`platform.c:5340`，`:5369` 取表值）与
   `send_app_type_cfg_for_device()`（`hal/audio_extn/utils.c:1228`；
   `:1294-1300` 同样先映射再取 acdb_id）对 `SPEAKER_SAFE` 均算出 **14**，
   并以 mixer 控件 `Audio Stream %d App Type Cfg` 写入内核
   （`utils.c:1339` 有现成 ALOGI 打印 `acdb_dev_id`，见日志点 1）。
   `audio_extn_utils_send_app_type_cfg()`（`utils.c:1454`）经
   `platform_split_snd_device()`（`platform.c:5836`）拆分设备；
   静态检查该函数：`SPEAKER_SAFE` 本身不拆分，拆分结果也不会变成
   `SPEAKER`（含 `SPEAKER_SAFE_AND_*` 组合时首项仍是 `SPEAKER_SAFE`）。
4. 内核读取：`kernel/lenovo/sm8250/techpack/audio/asoc/msm-pcm-routing-v2.c`
   - `:2572` `msm_pcm_get_dev_acdb_id_by_port_id()`：由 port_id 反查 be_id，
     在 `routing_lock` 下用 `find_first_bit(&msm_bedais[be_id].fe_sessions[0], ...)`
     （`:2599`）取**第一个**活跃 FE 会话的
     `fe_dai_app_type_cfg[fe][SESSION_TYPE_RX][be].acdb_dev_id`（`:2602`）。
     该 cfg 数组由 HAL 的 `Audio Stream %d App Type Cfg` mixer 写入填充。
   - `techpack/audio/dsp/q6afe.c` 在端口启动时经注册回调把结果存入
     `this_afe.dev_acdb_id[afe_port_index]`（`:4503` 等三处），随后
     `afe_find_cal_topo_id_by_port()`（`:3080` 附近，打印 `dev_acdb_id`）
     与 `afe_find_cal()`（`:3516` 附近）按 `acdb_id == dev_acdb_id`
     且采样率匹配查找 cal block；不匹配即上述两条报错。
5. spkr-prot 前提：`persist.vendor.audio.speaker.prot.enable` 未设置时
   `audio_extn_spkr_prot_is_enabled()` 为 false（R3 属性缺失，08 报告 §2.4），
   故第 3 步的映射为恒等，`SPEAKER_SAFE→14`。

## ACDB 文件解析结果（本轮自解析，17 文件未动）

解析方法：`QCMSNDDB` 头 + 8 字节标签分段（`tag[8] + len<u32le> + payload`，
全文件可完整遍历）。对 `MTP_Speaker_cal.acdb`（SHA-256 `4e83d109…`）：

- `DEVCATIN`：设备类别 `2` / `Speaker`（UTF-16LE），单类别文件；
- `AFE LUT0`：首 u32 为条目数 43，每条 16 字节
  `[afe_id, acdb_id, ?, size]`。按第二字段统计：
  `{9:2, 10:2, 14:9, 15:9, 101:7, 124:7, 150:7}`。
  即该文件中 **acdb 14 与 15 的 AFE 校准条目都存在**（各 9 条，
  覆盖 afe_id 11/12/19/42/43/161/171/175）；`AFE CDFT/CDOT` 存在。
- 其余 MTP 文件：General 的 `AFE LUT0` 只有 acdb 32 一条；
  Global 无 `AFE LUT0`；Handlers/Headset/Bluetooth 的条目与 speaker 无关。
- **拓扑块（cal_type 8）未在任何 MTP 文件找到独立的 TOPOLOGY 分段标签**
  （全部分段标签已遍历核对）；拓扑数据应经 datapool 属性由 loader
  下发，其按 (port, acdb_id) 的覆盖范围本轮未解析，标为未知。

含义：文件层面 15 的 AFE 块存在，并不能推出 `SPEAKER_SAFE` 就该用 15
——14 的块同样存在且正是内核当时实际持有的那一块，与 HAL 向
`SPEAKER_SAFE` 请求 14 一致。两个 ID 是两种并存的 speaker 调音
（QTI 设计中 SAFE 与 SPEAKER 本就取不同 acdb_id）。

## 上游/原厂惯例（反对改映射的主要证据）

- 对 `hardware/qcom-caf/` 与 `device/qcom/` 全树检索
  `SPEAKER_SAFE.*acdb_id`：**零命中**。sm8250 同族 lahaina 的
  `audio_platform_info_intcodec.xml` 同样只有 `SPEAKER=15`，
  无 `SPEAKER_SAFE` 的 acdb_id 条目。无条目、取 HAL 默认 14 是 QTI
  全部平台的统一做法，不是 Lenovo 漏配。
- stock 三份 `audio_platform_info*.xml` 与 R3 逐字节同哈希（08 报告），
  stock HAL 同属 QTI 系，默认表亦为 SAFE=14。除非有原厂运行日志证明
  其 `SPEAKER_SAFE` 实际请求 15，否则改映射等于偏离原厂。
- 已知 `dev_acdb_id=15`（事实-运行）与 HAL 静态计算（SAFE=14）矛盾，
  矛盾点在“谁写了那个 FE 会话 cfg / 内核取了哪个 FE”，不在 XML 条目缺失。

## 未闭合点（`dev_acdb_id=15` 的写入者，静态未唯一归因）

按可能性排序，均需实机日志区分：

1. **同 BE 另一 FE 会话的 SPEAKER 流 cfg 被 `find_first_bit` 取到**：
   内核按 port 只看第一个活跃 FE（`routing-v2.c:2599-2602`）。若并发
   存在以 `AUDIO_DEVICE_OUT_SPEAKER`（acdb 15）打开的流，它先写入的
   cfg 会被 AFE 启动读取，而校准块却是按本流的 SAFE（14）下发的。
2. **cfg 未刷新（陈旧值）**：`send_app_type_cfg_for_device()`
   对不在白名单 usecase id 的流直接返回（`utils.c:1263-1285` 附近的
   id 过滤），且只在 select_devices 时调用；若本流未触发写入，
   `fe_dai_app_type_cfg[...]` 保留此前 SPEAKER 流的 15。
3. HAL 实际 out_snd_device 不是 SAFE 而是 SPEAKER（流设备列表差异），
   此时 15 与校准请求本应同源，仍需解释为何校准块只有 14
   （如校准在设备切换后未重发，属 HAL 时序问题，归 B）。

## 给子代理 B（HAL）/ 主代理的实机日志点（按优先级）

均为现有日志或单行可加日志，抓取一次播放即可区分上述假设：

1. `utils.c:1339` 现成 ALOGI（无需改代码）：
   `PLAYBACK app_type %d, acdb_dev_id %d, sample_rate %d, snd_device_be_idx %d`。
   - 若 SAFE 流打印 **14** 而内核仍报 dev=15 → 内核取错 FE/陈旧 cfg
     （假设 1/2），与 XML 无关，改 XML 也是错修；
   - 若打印 **15** → HAL 实际设备是 SPEAKER，再看日志点 2。
2. `utils.c:1243`（ALOGV，入口）与 `:1469`
   （`audio_extn_utils_send_app_type_cfg` 的 ALOGD）打印的
   `usecase->out_snd_device` 设备名，确认本流到底是
   `SND_DEVICE_OUT_SPEAKER_SAFE` 还是 `SND_DEVICE_OUT_SPEAKER`；
   提高 `audio_hw_primary` 日志等级或抓 `logcat -s audio_hw_primary:*`。
3. `platform.c:5340` `platform_send_audio_calibration()` 入口的
   snd_device 与 `:5369` 算出的 `acdb_dev_id`（现有代码只在 <0 时
   ALOGE）；建议 B 在此加一行 ALOGI 或临时提升日志，
   确认校准请求用的 acdb_id 与 cfg 写入值是否一致。
4. libacdbloader 运行日志（原厂 HAL 同款格式）：
   `ACDB -> send_audio_cal, acdb_id = %d, ...`、
   `ACDB -> GET_AFE_TOPOLOGY_ID for adcd_id %d, Topology Id %x`、
   `AUDIO_SET_AFE_CAL cal_type[%d] acdb_id[%d]`。
   确认 loader 被请求的 acdb_id、以及它是否发出 topology/common
   两类块（区分“没请求”与“请求了但文件无块”；文件侧 14/15 的
   AFE 条目本轮已证实存在，拓扑覆盖待此日志）。
5. 内核侧现有 pr_debug：`msm_pcm_get_dev_acdb_id_by_port_id`
   （`routing-v2.c:2604` 打印 FE/session/BE/acdb_id），需内核
   dynamic-debug 或提高 loglevel 才可见；另可由有权限者读
   tinymix 的 `Audio Stream %d App Type Cfg` 当前数组值交叉确认
   （设备 uid 2000 无权，08 报告已注此边界）。
6. 同一次播放的 `dumpsys media.audio_flinger` / `media.audio_policy`
   输出设备（`0x400000 SPEAKER_SAFE` 还是 `0x2 SPEAKER`）与日志点 1 对照。

后续修复门槛：仅当日志点 1+2 证明 HAL 对 SAFE 流写入 15、且日志点 4
证明 loader 按 15 请求时无块（或有块但内核列表仍为 14 的时序问题），
才在 device 仓库以 XML 修正版处理；若证明是 FE 取值/陈旧 cfg，
修正应在 HAL（B）或内核 FE 选择逻辑，不在本仓库改映射。

## 证据强度小结

| 结论 | 强度 |
|---|---|
| HAL 静态路径对 SPEAKER_SAFE 算出 14、XML 无覆写 | 事实-源码/配置（行号见上） |
| MTP_Speaker_cal.acdb 中 14、15 的 AFE LUT 条目均存在 | 事实-配置（本轮二进制解析） |
| 拓扑块按 acdb_id 的覆盖范围 | 未知（无独立分段，待 loader 日志） |
| `dev_acdb_id=15` 的具体写入者 | 高置信推断有候选、未闭合（需日志点 1/2/4） |
| 正确映射应为 15 | **证据不足且与上游惯例相反 → 不改** |
