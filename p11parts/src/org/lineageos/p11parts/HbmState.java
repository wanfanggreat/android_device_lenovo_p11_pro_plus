// Copyright (C) 2027 The LineageOS Project
//
// SPDX-License-Identifier: Apache-2.0

package org.lineageos.p11parts;

import android.content.Context;
import android.os.SystemProperties;
import android.provider.Settings;
import android.util.Log;

/**
 * Shared access to the sunlight-boost setting and the build property.
 *
 * <p>Behavior spec is frameworks/base commit 60e85136 (LenovoHbmController),
 * which read {@code Settings.System "zui_screen_enhance_enabled" == 1}. The
 * device-tree Settings overlay binds that same key through
 * {@code lineageos.preference.SystemSettingSwitchPreference}, which also
 * writes Settings.System. The QS-tile migration spec names
 * Settings.Global for the same key. To keep the existing Settings switch,
 * the tile and this service on one effective state, the key is mirrored in
 * both tables (same dual-write precedent as DolbySettings in this tree):
 * writes go to both tables, and enabled is the OR of both tables, so a
 * value written through either UI takes effect. Turning off through the
 * tile clears both tables, so it cannot leave a stale mirror behind.
 */
final class HbmState {
    static final String TAG = "LenovoHbmService";

    static final String KEY_SETTING = "zui_screen_enhance_enabled";
    static final String PROPERTY_SUPPORTED = "ro.config.lgsi.high_brightness";

    private HbmState() {
    }

    static boolean isSupported() {
        return SystemProperties.getBoolean(PROPERTY_SUPPORTED, false);
    }

    static boolean isEnabled(Context context) {
        return getSystemInt(context, KEY_SETTING, 0) == 1
                || getGlobalInt(context, KEY_SETTING, 0) == 1;
    }

    static boolean setEnabled(Context context, boolean enabled) {
        int value = enabled ? 1 : 0;
        boolean globalOk = putGlobalInt(context, KEY_SETTING, value);
        boolean systemOk = putSystemInt(context, KEY_SETTING, value);
        boolean ok = globalOk && systemOk;
        Log.i(TAG, "setEnabled on=" + enabled + " global_ok=" + globalOk
                + " system_ok=" + systemOk
                + " readback=" + isEnabled(context));
        return ok;
    }

    private static int getGlobalInt(Context context, String name, int def) {
        try {
            return Settings.Global.getInt(
                    context.getContentResolver(), name, def);
        } catch (RuntimeException e) {
            Log.w(TAG, "read Global " + name + " failed, using default " + def, e);
            return def;
        }
    }

    private static int getSystemInt(Context context, String name, int def) {
        try {
            return Settings.System.getInt(
                    context.getContentResolver(), name, def);
        } catch (RuntimeException e) {
            Log.w(TAG, "read System " + name + " failed, using default " + def, e);
            return def;
        }
    }

    // A17 SettingsProvider: Global mutations enforce WRITE_SECURE_SETTINGS;
    // System mutations accept WRITE_SECURE_SETTINGS as well. This
    // platform-signed priv-app holds it via the privapp allowlist (same
    // precedent as DolbySettings). Denials are caught and logged so the
    // tile degrades instead of crashing.
    private static boolean putGlobalInt(Context context, String name, int value) {
        try {
            return Settings.Global.putInt(
                    context.getContentResolver(), name, value);
        } catch (RuntimeException e) {
            Log.w(TAG, "writing Global " + name + "=" + value + " failed", e);
            return false;
        }
    }

    private static boolean putSystemInt(Context context, String name, int value) {
        try {
            return Settings.System.putInt(
                    context.getContentResolver(), name, value);
        } catch (RuntimeException e) {
            Log.w(TAG, "writing System " + name + "=" + value + " failed", e);
            return false;
        }
    }
}
