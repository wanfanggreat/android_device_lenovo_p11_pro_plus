# Optional stock audio tuning variants

Two independent, default-off build switches select stock-ZUI tuning
pieces that R3 (LineageOS) does not ship.  With both switches off the
installed configuration is byte-identical to R3.

| Switch | Default (`?=` in `audio-tuning.mk`) | Acts on | Effect when `true` |
|---|---|---|---|
| `BOARD_AUDIO_STOCK_VOLUME_CURVE` | `false` | `/vendor/etc/default_volume_tables.xml` | Only `DEFAULT_DEVICE_CATEGORY_SPEAKER_VOLUME_CURVE` points become the stock values `1,-4600 / 20,-3600 / 60,-1800 / 100,0` (R3: `1,-5800 / 20,-4000 / 60,-1700 / 100,0`). Media/assistant/headset/earpiece curves keep R3 values. Louder speaker at low/mid indices. |
| `BOARD_AUDIO_CIRRUS_DSP_MIXER` | `false` | `/vendor/etc/mixer_paths.xml` | In paths `speaker` and `speaker-mono` only, `SPK1..4 PCM Source` `ASP` → `DSP` (8 lines). Re-enters the CS35L41 DSP1 chain (EQ/DRC/PDL/Protect Lite/PICL). **Not usable alone:** the R3 kernel cannot start the HALO DSP reliably yet (batch49/50, D-005); enable only with a kernel that implements the stock HALO start sequence. |

Enable a switch from the command line, without editing any file:
`m BOARD_AUDIO_CIRRUS_DSP_MIXER=true`,
`m BOARD_AUDIO_STOCK_VOLUME_CURVE=true`, or the environment form
`BOARD_AUDIO_CIRRUS_DSP_MIXER=true m ...` (both forms reach the build
the same way).  Do **not** set the switches in `BoardConfig.mk`: the
build evaluates product makefiles before `BoardConfig.mk`, so a value
defined there arrives after `audio-tuning.mk` has already tested the
switches and has no effect.  That is why the `?=` defaults live in
`audio-tuning.mk`.  The two switches are independent.

## Mechanism (why PRODUCT_COPY_FILES filtering, not a vendor patch)

`vendor/lenovo/p11_pro_plus` is a non-git unpacked tree (not in the
manifest), so variants cannot live there reproducibly.  Instead:

* `device.mk` includes `audio-tuning/audio-tuning.mk` **after**
  `$(call inherit-product, vendor/lenovo/p11_pro_plus/p11_pro_plus-vendor.mk)`.
  At that point `PRODUCT_COPY_FILES` already holds both default
  entries: the vendor `mixer_paths.xml` entry (from the vendor
  makefile) and the `default_volume_tables.xml` entry (installed by
  `device.mk` itself from `frameworks/av/...`).
* When a switch is on, `audio-tuning.mk` filters the default entry
  for that destination out of `PRODUCT_COPY_FILES` and adds the
  variant kept in this repo (`audio-tuning/mixer_paths_dsp.xml` /
  `audio-tuning/default_volume_tables_stock_speaker.xml`).  No
  duplicate destination is created, and nothing in the vendor tree
  is modified at build time or beforehand.

The rejected alternative — a pre-build script copying the variant
over the vendor tree — would depend on build-script hooks that do
not exist in the current build entry, would be lost on vendor
re-extraction, and would leave the effective configuration outside
git.  Filtering at product-config time is reproducible from this
repo alone.  (Note: `default_volume_tables.xml` is installed as a
vendor copy file, not consumed as an overlayable framework
resource, so overlay/RRO selection does not apply to it.)

Files in this directory are deliberately **not** under the existing
`audio/` directory: `device.mk` installs everything under `audio/`
to `/vendor/etc` via `find-copy-subdir-files`, which would have
published these variants unconditionally.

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
* volume base: `frameworks/av/services/audiopolicy/config/default_volume_tables.xml`
  (SHA-256 `9b865f9f…`) — exactly the 3 speaker-curve points change.

`--check` fails if a committed variant no longer matches its base.

## Related diagnosis

`SPEAKER_SAFE_ACDB_DIAGNOSIS.md` records why the `SPEAKER_SAFE`
ACDB mapping (HAL default 14 vs XML `SPEAKER=15`) is intentionally
kept at 14 pending on-device HAL log evidence, and lists the exact
log points for the HAL workstream.
