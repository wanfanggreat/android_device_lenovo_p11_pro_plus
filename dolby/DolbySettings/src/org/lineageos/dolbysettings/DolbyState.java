// Copyright (C) 2026 The LineageOS Project
//
// SPDX-License-Identifier: Apache-2.0

package org.lineageos.dolbysettings;

import android.app.ActivityManager;
import android.content.Context;
import android.content.pm.PackageManager;
import android.media.audiofx.AudioEffect;
import android.provider.Settings;
import android.util.Log;

import java.util.List;
import java.util.UUID;

/**
 * Shared access to the stock Dolby control keys and service-availability probes.
 *
 * <p>Evidence (ZUI 15.0.485 decompilation in D:\tb_j716f_zui15; full table in
 * README.md):
 * <ul>
 *   <li>{@code Settings.Global "dlb_dap_state"} (default 1) and
 *       {@code Settings.Global "dlb_dap_profile"} (default 0) are consumed by
 *       daxService {@code DaxService.SettingObserver.onChange}, which creates
 *       a temporary {@code DolbyAudioEffect(1, 0)} and calls
 *       {@code setDsOn}/{@code setProfile}.</li>
 *   <li>{@code Settings.System "dolby_effect_common"} has no daxService
 *       consumer: stock writers/readers are ZuiSettings and ZuiSystemUI UI
 *       code restoring the selected radio button. On LOS24 nobody consumes
 *       it, so this app writes it only as a compatibility mirror after the
 *       authoritative Global profile key; a failed System write degrades to
 *       Global-only and is logged/shown, never failing the Global write.</li>
 *   <li>AudioEffect encoding (for reference only; this app never creates an
 *       AudioEffect): sets use {@code setParameter(5, ...)} carrying
 *       (paramId, 1, value); {@code setDsOn} is param 0 plus
 *       {@code setEnabled}; {@code setProfile} is param 167772160
 *       (0x0A000000). Letting daxService apply the keys avoids racing its
 *       global effect.</li>
 *   <li>Availability is three independent layers: package installed, process
 *       alive, DAP effect registered. None of them proves audio is actually
 *       enabled/processing; that remains "unknown" in the UI.</li>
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
    // Signature|privileged; needed so AMS getRunningAppProcesses is not
    // uid-filtered down to this app's own processes only (see probeProcess).
    static final String PERMISSION_REAL_GET_TASKS = "android.permission.REAL_GET_TASKS";
    // DAP effect UUID (DolbyAudioEffect.EFFECT_TYPE_DOLBY_AUDIO_PROCESSING).
    static final UUID DAP_EFFECT_UUID =
            UUID.fromString("9d4921da-8225-4f29-aefa-39537a04bcaa");

    private DolbyState() {
    }

    enum ProcessState {
        ALIVE,
        NOT_RUNNING,
        UNKNOWN
    }

    enum RegistrationState {
        REGISTERED,
        NOT_REGISTERED,
        UNKNOWN
    }

    /** Result of writing the profile keys (Global authoritative, System mirror). */
    static final class ProfileWriteResult {
        final boolean globalOk;
        final boolean systemOk;

        ProfileWriteResult(boolean globalOk, boolean systemOk) {
            this.globalOk = globalOk;
            this.systemOk = systemOk;
        }

        boolean isSystemDegraded() {
            return !systemOk;
        }
    }

    /**
     * Three-layer availability snapshot. {@link #isUsable()} requires all
     * layers positive; any UNKNOWN/NOT_* layer makes the service unusable for
     * control purposes, so a crashed/absent daxService can never be shown as
     * working.
     */
    static final class Availability {
        final boolean packagePresent;
        final ProcessState processState;
        final RegistrationState registrationState;

        Availability(boolean packagePresent, ProcessState processState,
                RegistrationState registrationState) {
            this.packagePresent = packagePresent;
            this.processState = processState;
            this.registrationState = registrationState;
        }

        boolean isUsable() {
            return packagePresent
                    && processState == ProcessState.ALIVE
                    && registrationState == RegistrationState.REGISTERED;
        }

        String toLogString() {
            return "packagePresent=" + packagePresent
                    + " process=" + processState
                    + " registration=" + registrationState
                    + " usable=" + isUsable();
        }
    }

    // --- Key reads (defaults as in stock code) ---

    static boolean isRequestedOn(Context context) {
        return getGlobalInt(context, KEY_STATE, 1) == 1;
    }

    static int getProfile(Context context) {
        return getGlobalInt(context, KEY_PROFILE, 0);
    }

    static int getUiMode(Context context) {
        return getSystemInt(context, KEY_UI_MODE, 0);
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

    // --- Key writes ---
    // A17 SettingsProvider: Global mutations enforce WRITE_SECURE_SETTINGS;
    // System mutations are allowed either with WRITE_SECURE_SETTINGS or via
    // the WRITE_SETTINGS app-op, and privileged apps are exempt from the
    // restricted-settings check. This platform-signed priv-app holds
    // WRITE_SECURE_SETTINGS via the privapp allowlist, covering both. Denials
    // (SecurityException from the provider, or a false return) are caught and
    // logged so the UI can degrade instead of crashing.

    static boolean setRequestedOn(Context context, boolean on) {
        boolean ok = putGlobalInt(context, KEY_STATE, on ? 1 : 0);
        Log.i(TAG, "setRequestedOn on=" + on + " write_ok=" + ok
                + " readback=" + isRequestedOn(context));
        return ok;
    }

    /**
     * Writes the profile keys. The Global key is authoritative (consumed by
     * daxService.SettingObserver) and is written first. The System key is a
     * compatibility mirror only: its stock consumers are the absent ZuiSettings
     * / ZuiSystemUI UIs, so if that write is denied the result is degraded
     * (Global-only) rather than failed.
     */
    static ProfileWriteResult setProfile(Context context, int profile) {
        boolean okGlobal = putGlobalInt(context, KEY_PROFILE, profile);
        boolean okSystem = putSystemInt(context, KEY_UI_MODE, profile);
        ProfileWriteResult result = new ProfileWriteResult(okGlobal, okSystem);
        Log.i(TAG, "setProfile profile=" + profile
                + " write_global_ok=" + okGlobal
                + " write_system_ok=" + okSystem
                + " readback_global=" + getProfile(context)
                + " readback_system=" + getUiMode(context)
                + (result.isSystemDegraded()
                        ? " DEGRADED: System dolby_effect_common not written;"
                                + " continuing Global-only (no LOS24 consumer)"
                        : ""));
        return result;
    }

    private static boolean putGlobalInt(Context context, String name, int value) {
        try {
            return Settings.Global.putInt(
                    context.getContentResolver(), name, value);
        } catch (SecurityException e) {
            Log.w(TAG, "WRITE_SECURE_SETTINGS denied writing Global " + name
                    + "=" + value + "; write degraded", e);
            return false;
        } catch (RuntimeException e) {
            Log.w(TAG, "writing Global " + name + "=" + value + " failed", e);
            return false;
        }
    }

    private static boolean putSystemInt(Context context, String name, int value) {
        try {
            return Settings.System.putInt(
                    context.getContentResolver(), name, value);
        } catch (SecurityException e) {
            Log.w(TAG, "writing System " + name + "=" + value
                    + " denied (WRITE_SECURE_SETTINGS/WRITE_SETTINGS);"
                    + " degraded to Global-only", e);
            return false;
        } catch (RuntimeException e) {
            Log.w(TAG, "writing System " + name + "=" + value + " failed", e);
            return false;
        }
    }

    // --- Availability probes (each layer independent) ---

    static Availability probeAvailability(Context context) {
        boolean packagePresent = isDaxServicePackagePresent(context);
        ProcessState processState = probeProcessState(context);
        RegistrationState registrationState = probeRegistrationState();
        Availability availability = new Availability(
                packagePresent, processState, registrationState);
        Log.i(TAG, "availability probe: " + availability.toLogString()
                + " (installed != usable; actual enabled state stays unknown)");
        return availability;
    }

    /** Layer 1: is the daxService package installed? */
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
     * Layer 2: is a daxService process alive right now?
     *
     * <p>A17 AMS {@code getRunningAppProcesses} is uid-filtered unless the
     * caller holds REAL_GET_TASKS (ProcessList.getRunningAppProcessesLOSP
     * skips other uids; ActivityTaskManagerService.isGetTasksAllowed), and
     * daxService runs under its own uid (no sharedUserId/android:process in
     * its manifest). Without that signature|privileged permission (granted
     * here via platform signature + privapp allowlist) an absent entry would
     * be a false "not running", so the result is UNKNOWN instead. A single
     * ALIVE result is one instant's probe and does not rule out a crash loop.
     */
    static ProcessState probeProcessState(Context context) {
        boolean realGetTasksGranted =
                context.checkSelfPermission(PERMISSION_REAL_GET_TASKS)
                        == PackageManager.PERMISSION_GRANTED;
        if (!realGetTasksGranted) {
            Log.i(TAG, "process probe inconclusive: " + PERMISSION_REAL_GET_TASKS
                    + " not granted; getRunningAppProcesses would be uid-filtered");
            return ProcessState.UNKNOWN;
        }
        try {
            ActivityManager am = (ActivityManager)
                    context.getSystemService(Context.ACTIVITY_SERVICE);
            if (am == null) {
                Log.i(TAG, "process probe inconclusive: no ActivityManager");
                return ProcessState.UNKNOWN;
            }
            List<ActivityManager.RunningAppProcessInfo> running =
                    am.getRunningAppProcesses();
            if (running == null) {
                Log.i(TAG, "process probe inconclusive: running list is null");
                return ProcessState.UNKNOWN;
            }
            for (ActivityManager.RunningAppProcessInfo info : running) {
                if (info == null) {
                    continue;
                }
                if (DAX_SERVICE_PACKAGE.equals(info.processName)) {
                    Log.i(TAG, "daxService process alive pid=" + info.pid
                            + " processName=" + info.processName);
                    return ProcessState.ALIVE;
                }
                if (info.pkgList != null) {
                    for (String pkg : info.pkgList) {
                        if (DAX_SERVICE_PACKAGE.equals(pkg)) {
                            Log.i(TAG, "daxService process alive pid=" + info.pid
                                    + " processName=" + info.processName
                                    + " (matched via pkgList)");
                            return ProcessState.ALIVE;
                        }
                    }
                }
            }
            Log.i(TAG, "daxService process not found in running processes");
            return ProcessState.NOT_RUNNING;
        } catch (RuntimeException e) {
            Log.w(TAG, "process probe failed; treating as unknown", e);
            return ProcessState.UNKNOWN;
        }
    }

    /**
     * Layer 3: is a DAP effect descriptor registered? Query only; this never
     * creates an AudioEffect. Registration proves AudioFlinger knows the
     * effect, not that an instance is created, enabled, or processing audio.
     */
    static RegistrationState probeRegistrationState() {
        try {
            AudioEffect.Descriptor[] descriptors = AudioEffect.queryEffects();
            if (descriptors == null) {
                Log.i(TAG, "queryEffects returned null; registration unknown");
                return RegistrationState.UNKNOWN;
            }
            for (AudioEffect.Descriptor descriptor : descriptors) {
                if (descriptor != null
                        && DAP_EFFECT_UUID.equals(descriptor.uuid)) {
                    return RegistrationState.REGISTERED;
                }
            }
            return RegistrationState.NOT_REGISTERED;
        } catch (RuntimeException e) {
            Log.w(TAG, "queryEffects probe failed; registration unknown", e);
            return RegistrationState.UNKNOWN;
        }
    }
}
