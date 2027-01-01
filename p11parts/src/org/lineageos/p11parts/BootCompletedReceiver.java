// Copyright (C) 2027 The LineageOS Project
//
// SPDX-License-Identifier: Apache-2.0

package org.lineageos.p11parts;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.util.Log;

/**
 * Starts the HBM and gsensor-rotation services once boot completes
 * (conventional parts pattern).
 */
public class BootCompletedReceiver extends BroadcastReceiver {
    @Override
    public void onReceive(Context context, Intent intent) {
        if (intent == null || !Intent.ACTION_BOOT_COMPLETED.equals(intent.getAction())) {
            return;
        }
        Log.i(HbmState.TAG, "BOOT_COMPLETED received, starting LenovoHbmService "
                + "and RotationAudioForwarder");
        try {
            context.startService(new Intent(context, LenovoHbmService.class));
        } catch (RuntimeException e) {
            Log.w(HbmState.TAG, "failed to start LenovoHbmService", e);
        }
        try {
            context.startService(new Intent(context, RotationAudioForwarder.class));
        } catch (RuntimeException e) {
            Log.w(HbmState.TAG, "failed to start RotationAudioForwarder", e);
        }
    }
}
