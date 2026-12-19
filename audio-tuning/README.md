# Optional stock audio tuning variants

Stock-ZUI tuning pieces kept in this repo, installed next to the R3
defaults so one OTA can test the stock DSP path without a rebuild.
`vendor/lenovo/p11_pro_plus` is a non-git unpacked tree and is never
modified at build time.

| File (this repo) | Installed destination | Selected by |
|---|---|---|
| `mixer_paths_dsp.xml` | `/vendor/etc/mixer_paths_dsp.xml` (always) | HAL at `platform_init` from `persist.vendor.audio.path` (see below) |
| `default_volume_tables_stock_speaker.xml` | `/vendor/etc/default_volume_tables_stock_speaker.xml` (always, unused at runtime) and, with `BOARD_AUDIO_STOCK_VOLUME_CURVE=true`, also as the default `/vendor/etc/default_volume_tables.xml` | Build switch only |

The vendor default `/vendor/etc/mixer_paths.xml` (`SPK1..4 PCM
Source=ASP` in `speaker`/`speaker-mono`) and the frameworks/av
default `/vendor/etc/default_volume_tables.xml` are never filtered
out for the mixer variant; only the volume-curve build switch
replaces its default entry (see Mechanism).

## DSP test path: runtime selection (no rebuild)

Both mixer variants ship in every image.  The audio HAL
(`hardware/qcom-caf/sm8250/audio`, `hal/msm8974/platform.c`
`platform_init`) reads the persist property once at HAL start:

| `persist.vendor.audio.path` | Mixer loaded | Speaker chain |
|---|---|---|
| unset, `asp`, or anything else (default) | existing stock chain ending in `/vendor/etc/mixer_paths.xml` | ASP passthrough (R3 behaviour, unchanged) |
| `dsp` | `/vendor/etc/mixer_paths_dsp.xml` (resolved via the vendor config path; falls back to the ASP chain with a warning if missing) | CS35L41 DSP1 protection firmware (stock EQ/DRC/PDL/Protect Lite/PICL) |

The property is consulted only during HAL initialisation, so a
change takes effect after a **reboot** (or audioserver restart);
there is no init-time file deployment because `/vendor` is read-only
— selection happens HAL-side, which is also where the safety gate
lives.

### Safety gate (DSP mode only)

With `dsp` selected, `start_output_stream` refuses speaker /
SPEAKER_SAFE streams (`-EAGAIN`, before routing; the speaker stays
silent and AudioFlinger retries on the next write) until **all** of
the following hold on all four amplifiers (HAL
`speaker_rotation_dsp_test_ready()`):

* `SPKn PCM Source=DSP`, `SPKn DSP Booted=1`,
  `SPKn DSP1 Firmware=protection` (the existing three-condition gate);
* calibration worker finished for every speaker (`CAL_R/CAL_STATUS/
  CAL_CHECKSUM/CAL_AMBIENT` written from
  `/mnt/vendor/persist/audio/spk_{1..4}_{cal_r,ambient}` — state DONE,
  not pending/gave-up);
* `SPKn DSP1X protection cd CSPL_STATE == 0` (`CSPL_ST_RUNNING`).

The refusal is logged once (ALOGE, rate-limited) and kicks the
calibration worker; there is no bypass and no forced-DSP entry
point.  Uncalibrated/invalid data or a protection fault therefore
keeps the speaker silent in DSP mode.  ASP mode is unaffected.
Note the first-playback race this creates: if playback starts
before the DSP finishes booting/calibrating, that stream start is
refused and retried by the framework; playback proceeds once the
gate passes.  CH_BAL rotation writes keep their matching name
spellings and existing gates.

### Operating the test path

`persist.*` properties require root to set.  From a rooted adb
shell (test flashing is the integrator's responsibility; this repo
change is HAL + config only):

```sh
# enter DSP test mode (takes effect after reboot)
adb root
adb shell setprop persist.vendor.audio.path dsp
adb reboot

# verify: logcat should show
#   platform_init: persist.vendor.audio.path=dsp, loading DSP mixer file: .../mixer_paths_dsp.xml
adb logcat -s msm8974_platform audio_hw_primary audio_hw_speaker_rotation

# restore ASP (default) — survives reboot because the prop is persist
adb root
adb shell setprop persist.vendor.audio.path asp
adb reboot
```

Deleting the prop (`adb shell setprop persist.vendor.audio.path ""`
may not clear a persist entry on all builds) or setting any value
other than exactly `dsp` also selects ASP.

## Stock speaker volume curve

`BOARD_AUDIO_STOCK_VOLUME_CURVE=true` (build-time only, default
`false`): only `DEFAULT_DEVICE_CATEGORY_SPEAKER_VOLUME_CURVE`
points become the stock values `1,-4600 / 20,-3600 / 60,-1800 /
100,0` (R3: `1,-5800 / 20,-4000 / 60,-1700 / 100,0`).
Media/assistant/headset/earpiece curves keep R3 values.

Runtime selection by `persist.vendor.audio.path` is **not**
implemented: audioserver loads `default_volume_tables.xml` through
the single fixed `<xi:include>` path in
`audio_policy_configuration.xml` — there is no alternate search
path or property hook, and `/vendor` is read-only.  Deploying the
stock file at runtime would need either a frameworks/av change
(prop-aware include path) or an init bind-mount plus SELinux rules
with an audioserver-start race; both are out of scope here.  The
stock file is nevertheless always installed to
`/vendor/etc/default_volume_tables_stock_speaker.xml` so the exact
bytes are on-device for a future mechanism.  The stock curve was
tuned against the stock DSP chain: pair the build switch with the
DSP test path, not with ASP.  Enable from the command line without
editing any file: `m BOARD_AUDIO_STOCK_VOLUME_CURVE=true` (the
environment form works too).  Do **not** set the switch in
`BoardConfig.mk`: product makefiles are evaluated before
`BoardConfig.mk`, so a value defined there arrives after
`audio-tuning.mk` has already tested it and has no effect.  That is
why the `?=` defaults live in `audio-tuning.mk`.

## Deprecated: BOARD_AUDIO_CIRRUS_DSP_MIXER

Formerly replaced the default `mixer_paths.xml` with the DSP
variant at build time (8 `PCM Source` lines).  Superseded by the
runtime property above; the variable stays defined (enabling it
prints a warning and changes nothing) so existing command lines
keep working.  The old warning still applies: the R3 kernel cannot
start the CS35L41 HALO DSP reliably, so the DSP path is only
meaningful together with a kernel implementing the stock HALO
start sequence.

## Cirrus stream-type (fast-switch) note

The HAL now caches the stock `streamtype` parameter
(music/ring/voicecall, from `out_set_parameters`, property
`vendor.audio.debug.streamtype` overrides) and, on speaker routes
with the DSP gate ready, selects the proven stock Delta File
(`spk{n}_fast_switch1.txt` for music/voicecall,
`spk{n}_fast_switch2.txt` for ring).  `SPKn Fast Use Case Switch
Enable` is deliberately **not** written: the stock table values
could not be recovered from the available static evidence, and
enabling downloads delta coefficients into the running protection
DSP — a tuning change that must not be guessed.  See
`hal/audio_extn/speaker_rotation.c` (`cirrus_stream_type_apply`).

## Mechanism (why distinct destinations + PRODUCT_COPY_FILES)

`device.mk` includes `audio-tuning/audio-tuning.mk` **after**
`$(call inherit-product, vendor/lenovo/p11_pro_plus/p11_pro_plus-vendor.mk)`.
At that point `PRODUCT_COPY_FILES` already holds the vendor
`mixer_paths.xml` entry and the `default_volume_tables.xml` entry
installed by `device.mk` itself from `frameworks/av/...`.  The
always-installed variants use distinct destinations, so no entry
is filtered and no duplicate destination can occur; only the
volume-curve switch filters its default entry out and installs
the variant instead.  No pre-build script touches the vendor tree
(build-script hooks do not exist in the current build entry, and
the effective configuration must stay in git).  Note:
`default_volume_tables.xml` is installed as a vendor copy file,
not consumed as an overlayable framework resource, so overlay/RRO
selection does not apply to it.

Files in this directory are deliberately **not** under the existing
`audio/` directory: `device.mk` installs everything under `audio/`
to `/vendor/etc` via `find-copy-subdir-files`, which would have
published these variants unconditionally (with colliding default
destinations).

## Regenerating the variants

`audio-tuning/tools/generate_variants.py` (run on nixos in the
android source tree) regenerates both variant files from their
hash-checked bases and refuses to run if a base hash differs from
the R3 values recorded in the script:

```sh
~/work/audio-r3/device-tuning/audio-tuning/tools/generate_variants.py
~/work/audio-r3/device-tuning/audio-tuning/tools/generate_variants.py --check
```

* mixer base: `vendor/lenovo/p11_pro_plus/proprietary/vendor/etc/mixer_paths.xml`
  (SHA-256 `c68ddda8…`) — exactly the 8 `PCM Source` lines change;
  the initial `<ctl>` defaults stay `ASP`.

Three variants are generated, all from that one hash-checked base:

* `mixer_paths_dsp.xml` — the 8 PCM Source changes above (stock DSP
  slot mapping untouched).
* `mixer_paths_asp_chfix.xml` — the ASP channel fix: SPK2/SPK3
  `ASPRX1 Slot Position` 0->1 and `ASPRX2 Slot Position` 1->0
  (4 lines).  Applied to the vendor input tree by
  `generate_variants.py --apply-asp-to-vendor`
  (hash-asserted, idempotent, keeps a `.xml.orig` backup);
  a PRODUCT_COPY_FILES filter-out in `audio-tuning.mk` cannot
  work in the soong product-config pass (vendor entries are
  merged after device.mk evaluation, with
  TARGET_COPY_OUT_VENDOR still a placeholder), so the fix is
  applied to the vendor file itself.  Re-run the apply step
  after any vendor re-extract.  Background: in ASP passthrough every amp is
  fed from ASPRX1, and with the stock slots all four amps listen
  to frame slot 0 (left), so right-only content was silent on
  every speaker.  Live-verified on 2026-12-20 by temporarily
  swapping the same slots with tinymix (left-only tone then came
  from SPK1/SPK4 only, right-only from SPK2/SPK3 only).
  Caveat: the kernel `cs35l41_restore()` path rewrites the RX
  slot registers unconditionally from `right_channel=false`
  (all amps RX1=0/RX2=1); after an amp reset the HAL must
  re-open the mixer (restart audioserver / reboot) for the fixed
  slots to be reapplied.  The DSP variant does not inherit this
  fix — it is generated from the untouched base.
* volume base: `frameworks/av/services/audiopolicy/config/default_volume_tables.xml`
  (SHA-256 `9b865f9f…`) — exactly the 3 speaker-curve points change.

`--check` fails if a committed variant no longer matches its base.

## Related diagnosis

`SPEAKER_SAFE_ACDB_DIAGNOSIS.md` records why the `SPEAKER_SAFE`
ACDB mapping (HAL default 14 vs XML `SPEAKER=15`) is intentionally
kept at 14 pending on-device HAL log evidence, and lists the exact
log points for the HAL workstream.  The HAL now emits those log
points for speaker routes under the `TB-J716F diag:` prefix
(`send_app_type_cfg_for_device` write-back values and
`platform_send_audio_calibration` request + loader return);
AFE port/topology ID remain internal to `libacdbloader`.
