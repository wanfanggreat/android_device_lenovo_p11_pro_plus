#
# Copyright (C) 2026 The TB-J716F Project
#
# SPDX-License-Identifier: Apache-2.0
#
# Optional stock audio tuning variants kept in this repo (the vendor
# tree under vendor/lenovo/p11_pro_plus is a non-git unpacked tree and
# is never modified at build time).  See audio-tuning/README.md.
#
# Installation model (R4.8 final, single mixer source):
#   * /vendor/etc/mixer_paths.xml is installed ONLY by device.mk,
#     from audio-tuning/mixer_paths_asp_chfix.xml (default,
#     TB_AUDIO_MIXER_VARIANT=asp) or audio-tuning/mixer_paths_dsp.xml
#     (TB_AUDIO_MIXER_VARIANT=dsp).  proprietary-files.txt no longer
#     lists vendor/etc/mixer_paths.xml, so the regenerated vendor
#     makefile installs no mixer entry.  This file installs NO mixer
#     file: mixer_paths_dsp.xml is kept here as a source file only
#     and is never installed to a distinct
#     /vendor/etc/mixer_paths_dsp.xml destination.  The stock HAL
#     loads only /vendor/etc/mixer_paths.xml and has no runtime
#     property consumer for mixer selection; switching variant
#     requires a rebuild with TB_AUDIO_MIXER_VARIANT.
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
# time.  It is superseded by TB_AUDIO_MIXER_VARIANT in device.mk
# (asp default / dsp, build-time only; no runtime selection).  The
# variable is kept defined so existing command lines do not break;
# enabling it only prints a warning.  WARNING unchanged: the DSP path
# is only usable together with a kernel that implements the stock
# CS35L41 HALO start sequence, and the HAL safety gate keeps the
# speaker silent until calibration completes on all four amplifiers.
#
# BOARD_AUDIO_STOCK_VOLUME_CURVE=true: /vendor/etc/default_volume_tables.xml
# with only DEFAULT_DEVICE_CATEGORY_SPEAKER_VOLUME_CURVE replaced by the
# stock ZUI points (1,-4600 / 20,-3600 / 60,-1800 / 100,0).  Media,
# assistant, headset, earpiece and every other curve keep their R3
# values.  Source of the default entry: frameworks/av (device.mk).
# The stock curve was tuned against the stock DSP chain: pair it with
# the DSP test path (TB_AUDIO_MIXER_VARIANT=dsp), not with ASP.

BOARD_AUDIO_CIRRUS_DSP_MIXER ?= false
BOARD_AUDIO_STOCK_VOLUME_CURVE ?= false

# Mixer: NO install here (see Installation model above).  The ASP
# channel fix (SPK2/SPK3 slot swap) is carried by
# mixer_paths_asp_chfix.xml in this directory and installed by
# device.mk as /vendor/etc/mixer_paths.xml; the vendor input tree is
# no longer patched in place and no PRODUCT_COPY_FILES filter-out is
# used for the mixer.  The DSP source file mixer_paths_dsp.xml is
# likewise installed only via device.mk when
# TB_AUDIO_MIXER_VARIANT=dsp, never as a separate vendor file.
#
# Always-installed volume variant at a distinct destination.
PRODUCT_COPY_FILES += $(LOCAL_PATH)/audio-tuning/default_volume_tables_stock_speaker.xml:$(TARGET_COPY_OUT_VENDOR)/etc/default_volume_tables_stock_speaker.xml

ifeq ($(BOARD_AUDIO_CIRRUS_DSP_MIXER),true)
$(warning BOARD_AUDIO_CIRRUS_DSP_MIXER=true is deprecated and ignored: select the mixer variant at build time with TB_AUDIO_MIXER_VARIANT=dsp in device.mk (see audio-tuning/README.md))
endif

ifeq ($(BOARD_AUDIO_STOCK_VOLUME_CURVE),true)
$(warning BOARD_AUDIO_STOCK_VOLUME_CURVE=true: installing stock speaker volume curve as the default /vendor/etc/default_volume_tables.xml (pair with TB_AUDIO_MIXER_VARIANT=dsp))
PRODUCT_COPY_FILES := $(filter-out %default_volume_tables.xml:$(TARGET_COPY_OUT_VENDOR)/etc/default_volume_tables.xml,$(PRODUCT_COPY_FILES))
PRODUCT_COPY_FILES += $(LOCAL_PATH)/audio-tuning/default_volume_tables_stock_speaker.xml:$(TARGET_COPY_OUT_VENDOR)/etc/default_volume_tables.xml
endif
