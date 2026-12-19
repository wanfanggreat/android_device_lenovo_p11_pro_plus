// Copyright (C) 2026 The LineageOS Project
//
// SPDX-License-Identifier: Apache-2.0

package org.lineageos.dolbysettings;

import android.app.Application;
import android.util.Log;

/**
 * Process-start marker only.
 *
 * <p>Persistence and boot recovery are handled by the stock Settings keys
 * themselves (they survive reboot); the UI and QS tile re-read them whenever
 * they are shown. This Application intentionally does NOT create a global
 * DolbyAudioEffect or start any service: applying the keys is daxService's
 * job (its SettingObserver creates a temporary effect per change), and a
 * second global effect here would race it.
 */
public class DolbySettingsApplication extends Application {
    @Override
    public void onCreate() {
        super.onCreate();
        try {
            Log.i(DolbyState.TAG, "process start; requestedOn="
                    + DolbyState.isRequestedOn(this)
                    + " profile=" + DolbyState.getProfile(this)
                    + " daxPackagePresent="
                    + DolbyState.isDaxServicePackagePresent(this));
        } catch (RuntimeException e) {
            Log.w(DolbyState.TAG, "process-start state read failed", e);
        }
    }
}
