// Copyright (C) 2026 The LineageOS Project
//
// SPDX-License-Identifier: Apache-2.0

package org.lineageos.dolbysettings;

import android.content.Context;
import android.content.pm.PackageManager;
import android.media.audiofx.AudioEffect;
import android.provider.Settings;
import android.util.Log;

import java.util.UUID;

/**
 * Shared access to the stock Dolby control keys.
 *
 * <p>Evidence (ZUI 15.0.485 decompilation in D:\tb_j716f_zui15):
 * <ul>
 *   <li>Stock ZuiSettings DolbyAtmosPreferenceFragment reads
 *       {@code Settings.Global "dlb_dap_state"} (default 1) and writes
 *       1/0 on toggle, and writes {@code Settings.System
 *       "dolby_effect_common"} (0/1/2) from setDolbyMode().</li>
 *   <li>Stock DolbyEffectController: PROFILE_DYNAMIC=0, PROFILE_MOVIE=1,
 *       PROFILE_MUSIC=2 (PROFILE_NUM=4; 3 is the internal Custom profile).</li>
 *   <li>Stock daxService DaxService.SettingObserver watches the URIs
 *       {@code content://settings/global/dlb_dap_state} and
 *       {@code content://settings/global/dlb_dap_profile} and applies them
 *       with a temporary DolbyAudioEffect(1, 0) (setDsOn/setProfile).
 *       daxService also writes dlb_dap_profile back from its profile_change
 *       callback.</li>
 *   <li>DolbyAudioEffect parameter encoding: setParameter(5, ...) for sets
 *       (cmd 5 = EFFECT_CMD_SET_PARAM), getParameter(paramId + 5, ...) for
 *       gets; setDsOn = setBoolParam(0), setProfile =
 *       setIntParam(167772160 = 0x0A000000). This app deliberately does NOT
 *       use that encoding: it never creates an AudioEffect (that would race
 *       daxService's own global effect). It only writes the keys above.</li>
 * </ul>
 */
final class DolbyState {
    static final String TAG = "DolbySettings";

    static final String KEY_STATE = "dlb_dap_state";        // Settings.Global, 0/1
    static final String KEY_PROFILE = "dlb_dap_profile";    // Settings.Global, 0..3
    static final String KEY_UI_MODE = "dolby_effect_common"; // Settings.System, 0/1/2

    static final int PROFILE_DYNAMIC = 0;
    static final int PROFILE_MOVIE = 1;
    static final int PROFILE_MUSIC = 2;
    static final int PROFILE_CUSTOM_INTERNAL = 3;

    static final String DAX_SERVICE_PACKAGE = "com.dolby.daxservice";
    // DAP effect UUID (DolbyAudioEffect.EFFECT_TYPE_DOLBY_AUDIO_PROCESSING).
    static final UUID DAP_EFFECT_UUID =
            UUID.fromString("9d4921da-8225-4f29-aefa-39537a04bcaa");

    private DolbyState() {
    }

    /** Requested state from the stock key; default 1, as in stock code. */
    static boolean isRequestedOn(Context context) {
        int value = Settings.Global.getInt(
                context.getContentResolver(), KEY_STATE, 1);
        return value == 1;
    }

    /** Active DAP profile from the stock global key; default 0, as in stock. */
    static int getProfile(Context context) {
        return Settings.Global.getInt(
                context.getContentResolver(), KEY_PROFILE, 0);
    }

    /** UI mode from the stock system key; default 0, as in stock. */
    static int getUiMode(Context context) {
        return Settings.System.getInt(
                context.getContentResolver(), KEY_UI_MODE, 0);
    }

    static void setRequestedOn(Context context, boolean on) {
        boolean ok = Settings.Global.putInt(
                context.getContentResolver(), KEY_STATE, on ? 1 : 0);
        Log.i(TAG, "setRequestedOn on=" + on + " write_ok=" + ok
                + " readback=" + isRequestedOn(context));
    }

    /**
     * Writes both stock profile keys. The global key is the one consumed by
     * daxService.SettingObserver; the system key mirrors the stock UI mode
     * (and is what the stock settings page reads back).
     */
    static void setProfile(Context context, int profile) {
        boolean okGlobal = Settings.Global.putInt(
                context.getContentResolver(), KEY_PROFILE, profile);
        boolean okSystem = Settings.System.putInt(
                context.getContentResolver(), KEY_UI_MODE, profile);
        Log.i(TAG, "setProfile profile=" + profile
                + " write_global_ok=" + okGlobal
                + " write_system_ok=" + okSystem
                + " readback_global=" + getProfile(context)
                + " readback_system=" + getUiMode(context));
    }

    /** Indirect availability check #1: is the daxService package installed? */
    static boolean isDaxServicePackagePresent(Context context) {
        try {
            context.getPackageManager().getPackageInfo(
                    DAX_SERVICE_PACKAGE, PackageManager.PackageInfoFlags.of(0));
            return true;
        } catch (PackageManager.NameNotFoundException e) {
            Log.i(TAG, "daxService package not found");
            return false;
        } catch (RuntimeException e) {
            Log.w(TAG, "daxService package probe failed", e);
            return false;
        }
    }

    /**
     * Indirect availability check #2: is a DAP effect descriptor registered?
     * This only proves registration in AudioFlinger, not that any instance
     * is created, enabled, or processing audio.
     */
    static boolean isDapEffectRegistered() {
        try {
            AudioEffect.Descriptor[] descriptors = AudioEffect.queryEffects();
            if (descriptors == null) {
                Log.i(TAG, "queryEffects returned null");
                return false;
            }
            for (AudioEffect.Descriptor descriptor : descriptors) {
                if (descriptor != null
                        && DAP_EFFECT_UUID.equals(descriptor.uuid)) {
                    return true;
                }
            }
            return false;
        } catch (RuntimeException e) {
            Log.w(TAG, "queryEffects probe failed", e);
            return false;
        }
    }
}
