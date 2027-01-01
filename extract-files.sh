#!/bin/bash
#
# Copyright (C) 2016 The CyanogenMod Project
# Copyright (C) 2017-2020 The LineageOS Project
#
# SPDX-License-Identifier: Apache-2.0
#

set -e

DEVICE=p11_pro_plus
VENDOR=lenovo

# Load extract_utils and do some sanity checks
MY_DIR="${BASH_SOURCE%/*}"
if [[ ! -d "${MY_DIR}" ]]; then MY_DIR="${PWD}"; fi

ANDROID_ROOT="${MY_DIR}/../../.."

HELPER="${ANDROID_ROOT}/tools/extract-utils/extract_utils.sh"
if [ ! -f "${HELPER}" ]; then
    echo "Unable to find helper script at ${HELPER}"
    exit 1
fi
source "${HELPER}"

# Default to sanitizing the vendor folder before extraction
CLEAN_VENDOR=true

KANG=
SECTION=

while [ "${#}" -gt 0 ]; do
    case "${1}" in
        -n | --no-cleanup )
                CLEAN_VENDOR=false
                ;;
        -k | --kang )
                KANG="--kang"
                ;;
        -s | --section )
                SECTION="${2}"; shift
                CLEAN_VENDOR=false
                ;;
        * )
                SRC="${1}"
                ;;
    esac
    shift
done

if [ -z "${SRC}" ]; then
    SRC="adb"
fi

function blob_fixup() {
    case "${1}" in
        vendor/lib64/libvendor.goodix.hardware.biometrics.fingerprint@2.1.so)
            "${PATCHELF}" --replace-needed "libhidlbase.so" "libhidlbase-v32.so" "${2}"
            # Stock Goodix blob references legacy gBnConstructorMap;
            # libhidlbase_shim provides it. Use DT_NEEDED (not
            # LD_PRELOAD, which AT_SECURE/secureexec strips) and guard
            # --add-needed, which is not idempotent (see libwvhidl).
            if ! "${PATCHELF}" --print-needed "${2}" | grep -qx 'libhidlbase_shim.so'; then
                "${PATCHELF}" --add-needed 'libhidlbase_shim.so' "${2}"
            fi
            ;;
        vendor/lib64/libwvhidl.so)
            # Stock blob needs CBS_init (old libcrypto); LOS24 does not
            # export CBS_*. libcrypto_shim (hardware/lineage/compat
            # libcrypto/cbs.c, installed to /vendor/lib64 via
            # libcrypto_shim.vendor in device.mk) provides them.
            # --add-needed is not idempotent (re-running duplicates
            # DT_NEEDED, verified with patchelf 0.9), so guard it.
            if ! "${PATCHELF}" --print-needed "${2}" | grep -qx 'libcrypto_shim.so'; then
                "${PATCHELF}" --add-needed 'libcrypto_shim.so' "${2}"
            fi
            ;;
        vendor/lib/hw/audio.primary.p11_pro_plus.so)
            # R4.8: stock ZUI15 HAL installed directly under its final
            # name (elish FIX_SONAME pattern); fix DT_SONAME to match
            # so the linker cannot return a stale copy under the
            # pristine soname (P2 B2). Idempotent --set-soname.
            # patchelf on nixos: nix-shell -p patchelf --run
            #   "patchelf --set-soname audio.primary.p11_pro_plus.so <dst>"
            "${PATCHELF}" --set-soname "audio.primary.p11_pro_plus.so" "${2}"
            ;;
    esac
}

# Initialize the helper
setup_vendor "${DEVICE}" "${VENDOR}" "${ANDROID_ROOT}" false "${CLEAN_VENDOR}"

extract "${MY_DIR}/proprietary-files.txt" "${SRC}" "${KANG}" --section "${SECTION}"

"${MY_DIR}/setup-makefiles.sh"
