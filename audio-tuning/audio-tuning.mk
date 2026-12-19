#
# Copyright (C) 2026 The TB-J716F Project
#
# SPDX-License-Identifier: Apache-2.0
#
# Optional stock audio tuning variants.  All switches default to false
# (see the AUDIO section of BoardConfig.mk); with every switch off the
# installation is byte-identical to R3.
#
# This file is included from device.mk AFTER
# $(call inherit-product, vendor/lenovo/p11_pro_plus/p11_pro_plus-vendor.mk),
# so PRODUCT_COPY_FILES already contains the vendor install entries and
# the frameworks/av default_volume_tables.xml entry installed by
# device.mk.  When a switch is on, the default entry for the same
# destination is filtered out first and the variant kept in this repo is
# installed instead: no duplicate destination, and the non-git vendor
# tree under vendor/lenovo/p11_pro_plus is never modified.  See
# audio-tuning/README.md for the mechanism rationale and regeneration.

# BOARD_AUDIO_STOCK_VOLUME_CURVE=true: /vendor/etc/default_volume_tables.xml
# with only DEFAULT_DEVICE_CATEGORY_SPEAKER_VOLUME_CURVE replaced by the
# stock ZUI points (1,-4600 / 20,-3600 / 60,-1800 / 100,0).  Media,
# assistant, headset, earpiece and every other curve keep their R3
# values.  Source of the default entry: frameworks/av (device.mk).
ifeq ($(BOARD_AUDIO_STOCK_VOLUME_CURVE),true)
$(warning BOARD_AUDIO_STOCK_VOLUME_CURVE=true: installing stock speaker volume curve)
PRODUCT_COPY_FILES := $(filter-out %default_volume_tables.xml:$(TARGET_COPY_OUT_VENDOR)/etc/default_volume_tables.xml,$(PRODUCT_COPY_FILES))
PRODUCT_COPY_FILES += $(LOCAL_PATH)/audio-tuning/default_volume_tables_stock_speaker.xml:$(TARGET_COPY_OUT_VENDOR)/etc/default_volume_tables.xml
endif
