# Optional stock audio tuning variants

Stock-ZUI tuning pieces kept in this repo.  The mixer install has a
single source (R4.8 final): `device.mk` installs one chosen variant
to `/vendor/etc/mixer_paths.xml` at build time; testing the other
variant requires a rebuild.  `vendor/lenovo/p11_pro_plus` is a
non-git unpacked tree and is never modified at build time.

| File (this repo) | Installed destination | Selected by |
|---|---|---|
| `mixer_paths_asp_chfix.xml` | `/vendor/etc/mixer_paths.xml` | `TB_AUDIO_MIXER_VARIANT=asp` (optional fallback, in `device.mk`) |
| `mixer_paths_dsp.xml` | `/vendor/etc/mixer_paths.xml` (never a separate `/vendor/etc/mixer_paths_dsp.xml`) | `TB_AUDIO_MIXER_VARIANT=dsp` (default, in `device.mk`) |
| `default_volume_tables_stock_speaker.xml` | `/vendor/etc/default_volume_tables_stock_speaker.xml` (always, unused at runtime) and, with `BOARD_AUDIO_STOCK_VOLUME_CURVE=true`, also as the default `/vendor/etc/default_volume_tables.xml` | Build switch only |

`proprietary-files.txt` no longer lists `vendor/etc/mixer_paths.xml`,
so the regenerated vendor makefile installs no mixer entry and no
`PRODUCT_COPY_FILES` filtering is needed for the mixer.  Only the
volume-curve build switch replaces its default entry (see
Mechanism).

## DSP test path: build-time selection (TB_AUDIO_MIXER_VARIANT)

Only one mixer variant is installed per build.  The stock ZUI15 HAL
loads only `/vendor/etc/mixer_paths.xml` and has no runtime property
consumer for mixer selection:

| `TB_AUDIO_MIXER_VARIANT` | Installed source | `/vendor/etc/mixer_paths.xml` | Speaker chain |
|---|---|---|---|
| `asp` (default) | `audio-tuning/mixer_paths_asp_chfix.xml` | `SPK1..4 PCM Source=ASP` in `speaker`/`speaker-mono`, with the SPK2/SPK3 slot fix | ASP passthrough (R3 behaviour, plus channel fix) |
| `dsp` | `audio-tuning/mixer_paths_dsp.xml` | genuine stock file, `PCM Source=DSP` in `speaker`/`speaker-mono`, stock slot values | CS35L41 DSP1 protection firmware (stock EQ/DRC/PDL/Protect Lite/PICL) |

Switching variants requires a rebuild and reflash, e.g.
`TB_AUDIO_MIXER_VARIANT=dsp m bacon`; there is no runtime switching
and no separate `/vendor/etc/mixer_paths_dsp.xml` file.

### Safety gate (DSP-variant builds only)

In a DSP-variant build, `start_output_stream` refuses speaker /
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
keeps the speaker silent in a DSP-variant build.  The ASP-variant
build is unaffected.
Note the first-playback race this creates: if playback starts
before the DSP finishes booting/calibrating, that stream start is
refused and retried by the framework; playback proceeds once the
gate passes.  CH_BAL rotation writes keep their matching name
spellings and existing gates.

### Building the DSP test path

Build with `TB_AUDIO_MIXER_VARIANT=dsp` (see `device.mk`) and flash
that build; the ASP default is `TB_AUDIO_MIXER_VARIANT=asp`.  Any
other value is a build error.  There is no on-device switching:
`/vendor` is read-only and the stock HAL reads only
`/vendor/etc/mixer_paths.xml`.

## Stock speaker volume curve

`BOARD_AUDIO_STOCK_VOLUME_CURVE=true` (build-time only, default
`true`): only `DEFAULT_DEVICE_CATEGORY_SPEAKER_VOLUME_CURVE`
points become the stock values `1,-4600 / 20,-3600 / 60,-1800 /
100,0` (R3: `1,-5800 / 20,-4000 / 60,-1700 / 100,0`).
Media/assistant/headset/earpiece curves keep R3 values.

Selection is build-time only: audioserver loads
`default_volume_tables.xml` through the single fixed `<xi:include>`
path in `audio_policy_configuration.xml` — there is no alternate
search path or property hook, and `/vendor` is read-only.  The stock
file is nevertheless always installed to
`/vendor/etc/default_volume_tables_stock_speaker.xml` so the exact
bytes are on-device for a future mechanism.  The stock curve was
tuned against the stock DSP chain: pair the build switch with the
DSP test path (`TB_AUDIO_MIXER_VARIANT=dsp`), not with ASP.  Enable
from the command line without
editing any file: `m BOARD_AUDIO_STOCK_VOLUME_CURVE=true` (the
environment form works too).  Do **not** set the switch in
`BoardConfig.mk`: product makefiles are evaluated before
`BoardConfig.mk`, so a value defined there arrives after
`audio-tuning.mk` has already tested it and has no effect.  That is
why the `?=` defaults live in `audio-tuning.mk`.

## Mixer variant: TB_AUDIO_MIXER_VARIANT

The default `mixer_paths.xml` variant is selected at build time
only via `TB_AUDIO_MIXER_VARIANT=asp|dsp` in `device.mk` (asp is
the default; dsp changes the 8 `PCM Source` lines in the
`speaker` and `speaker-mono` paths).  The former deprecated
no-op mixer switch has been removed entirely and is no longer
defined or read anywhere — do not use it.  The old warning
still applies: the R3 kernel cannot start the CS35L41 HALO DSP
reliably, so the DSP path is only meaningful together with a kernel
implementing the stock HALO start sequence.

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

## Mechanism (single mixer source + PRODUCT_COPY_FILES)

`device.mk` includes `audio-tuning/audio-tuning.mk` **after**
`$(call inherit-product, vendor/lenovo/p11_pro_plus/p11_pro_plus-vendor.mk)`,
then installs the selected mixer variant itself.  Because
`proprietary-files.txt` no longer lists `vendor/etc/mixer_paths.xml`,
the regenerated vendor makefile contains no mixer entry, so no
filtering is needed and no duplicate destination can occur: the
device.mk `TB_AUDIO_MIXER_VARIANT` install is the only entry
resolving to `/vendor/etc/mixer_paths.xml`, and nothing installs
`/vendor/etc/mixer_paths_dsp.xml`.  Only the volume-curve switch
filters its default entry out and installs the variant instead.
No pre-build script touches the vendor tree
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
  (SHA-256 `c68ddda8…`) — historical R3 base, no longer extracted or
  installed from the vendor tree (the variants below are what
  `device.mk` installs).  Exactly the 8 `PCM Source` lines change;
  the initial `<ctl>` defaults stay `ASP`.

Three variants are generated, all from that one hash-checked base:

* `mixer_paths_dsp.xml` — the 8 PCM Source changes above (stock DSP
  slot mapping untouched).
* `mixer_paths_asp_chfix.xml` — the ASP channel fix: SPK2/SPK3
  `ASPRX1 Slot Position` 0->1 and `ASPRX2 Slot Position` 1->0
  (4 lines).  Installed directly from this repo by `device.mk`
  (`TB_AUDIO_MIXER_VARIANT=asp`) as `/vendor/etc/mixer_paths.xml`;
  the vendor input tree is no longer patched in place (the
  generator's `--apply-asp-to-vendor` mode is not used for the
  build).  Background: in ASP passthrough every amp is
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
