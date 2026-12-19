#
# Copyright (C) 2026 The TB-J716F Project
#
# SPDX-License-Identifier: Apache-2.0
#
# Optional stock audio tuning variants kept in this repo (the vendor
# tree under vendor/lenovo/p11_pro_plus is a non-git unpacked tree and
# is never modified at build time).  See audio-tuning/README.md.
#
# Installation model (changed for the DSP test path):
#   * mixer_paths_dsp.xml is ALWAYS installed to the distinct
#     destination /vendor/etc/mixer_paths_dsp.xml, next to (never
#     replacing) the ASP default /vendor/etc/mixer_paths.xml
#     (PCM Source=ASP; the vendor-tree default file itself
#     carries the ASP channel slot fix, applied by the generator
#     script below).  The audio HAL selects
#     between them at
#     platform_init from the persist.vendor.audio.path property
#     ("asp" default / "dsp"); see hal/audio_extn/speaker_rotation.c
#     in hardware/qcom-caf/sm8250/audio.  Both variants therefore
#     ship in every image and one OTA can test either path.
#   * default_volume_tables_stock_speaker.xml is ALWAYS installed to
#     the distinct destination
#     /vendor/etc/default_volume_tables_stock_speaker.xml.  Runtime
#     selection is not implemented (audioserver loads
#     default_volume_tables.xml from the single fixed path included
#     by audio_policy_configuration.xml; there is no property or
#     search-path hook without a frameworks/av change), so the
#     stock curve is only deployed by the build switch below.
#
# This file is included from device.mk AFTER
# $(call inherit-product, vendor/lenovo/p11_pro_plus/p11_pro_plus-vendor.mk),
# so PRODUCT_COPY_FILES already contains the vendor install entries and
# the frameworks/av default_volume_tables.xml entry installed by
# device.mk.  The ?= defaults live here, not in BoardConfig.mk:
# product makefiles are evaluated before BoardConfig.mk (build/make/core/
# envsetup.mk includes product_config.mk before board_config.mk), so a
# value defined only in BoardConfig.mk would arrive after the ifeq
# checks below and never take effect.  ?= still honours a value passed
# in from the command line / environment (m VAR=true reaches kati as
# an environment variable), so the switch can be enabled externally
# without editing any file.
#
# BOARD_AUDIO_CIRRUS_DSP_MIXER is DEPRECATED and now a no-op: it used
# to replace the default mixer_paths.xml with the DSP variant at build
# time.  Runtime selection via persist.vendor.audio.path supersedes
# it (same OTA can A/B both paths, no rebuild).  The variable is kept
# defined so existing command lines do not break; enabling it only
# prints a warning.  WARNING unchanged: the DSP path is only usable
# together with a kernel that implements the stock CS35L41 HALO start
# sequence, and the HAL safety gate keeps the speaker silent until
# calibration completes on all four amplifiers.
#
# BOARD_AUDIO_STOCK_VOLUME_CURVE=true: /vendor/etc/default_volume_tables.xml
# with only DEFAULT_DEVICE_CATEGORY_SPEAKER_VOLUME_CURVE replaced by the
# stock ZUI points (1,-4600 / 20,-3600 / 60,-1800 / 100,0).  Media,
# assistant, headset, earpiece and every other curve keep their R3
# values.  Source of the default entry: frameworks/av (device.mk).
# The stock curve was tuned against the stock DSP chain: pair it with
# the DSP test path (persist.vendor.audio.path=dsp), not with ASP.

BOARD_AUDIO_CIRRUS_DSP_MIXER ?= false
BOARD_AUDIO_STOCK_VOLUME_CURVE ?= false

# Always-installed variants at distinct destinations (no filtering of
# the vendor default entries, so no duplicate destinations).
PRODUCT_COPY_FILES += $(LOCAL_PATH)/audio-tuning/mixer_paths_dsp.xml:$(TARGET_COPY_OUT_VENDOR)/etc/mixer_paths_dsp.xml

# ASP channel fix: the default /vendor/etc/mixer_paths.xml in the
# vendor input tree is patched in place by
# audio-tuning/tools/generate_variants.py --apply-asp-to-vendor
# (SPK2/SPK3 slot swap; see README).  A PRODUCT_COPY_FILES
# filter-out here cannot work: in the soong product-config pass
# TARGET_COPY_OUT_VENDOR is still a placeholder and the vendor
# entries are merged afterwards, so the filter never matches
# (verified on device scheme, 2026-12-20).  After re-extracting
# vendor blobs, re-run the apply step before building.
PRODUCT_COPY_FILES += $(LOCAL_PATH)/audio-tuning/default_volume_tables_stock_speaker.xml:$(TARGET_COPY_OUT_VENDOR)/etc/default_volume_tables_stock_speaker.xml

ifeq ($(BOARD_AUDIO_CIRRUS_DSP_MIXER),true)
$(warning BOARD_AUDIO_CIRRUS_DSP_MIXER=true is deprecated and ignored: mixer_paths_dsp.xml is always installed to /vendor/etc/mixer_paths_dsp.xml and selected at runtime via persist.vendor.audio.path=dsp (see audio-tuning/README.md))
endif

ifeq ($(BOARD_AUDIO_STOCK_VOLUME_CURVE),true)
$(warning BOARD_AUDIO_STOCK_VOLUME_CURVE=true: installing stock speaker volume curve as the default /vendor/etc/default_volume_tables.xml (pair with persist.vendor.audio.path=dsp))
PRODUCT_COPY_FILES := $(filter-out %default_volume_tables.xml:$(TARGET_COPY_OUT_VENDOR)/etc/default_volume_tables.xml,$(PRODUCT_COPY_FILES))
PRODUCT_COPY_FILES += $(LOCAL_PATH)/audio-tuning/default_volume_tables_stock_speaker.xml:$(TARGET_COPY_OUT_VENDOR)/etc/default_volume_tables.xml
endif
