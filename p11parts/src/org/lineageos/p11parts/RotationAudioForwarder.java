// Copyright (C) 2027 The LineageOS Project
//
// SPDX-License-Identifier: Apache-2.0

package org.lineageos.p11parts;

import android.app.Service;
import android.content.Intent;
import android.hardware.display.DisplayManager;
import android.media.AudioManager;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.SystemProperties;
import android.util.Log;
import android.view.Display;
import android.view.Surface;

/**
 * Forwards panel rotation to the audio HAL as gsensor_rotation for the
 * four-speaker CS35L41 CH_BAL mapping.
 *
 * <p>Port of the frameworks/base AudioService path (2a9bbd849758, gated by
 * d774e78021), moved here so frameworks/base stays unmodified and the
 * stock Lenovo audio HAL is kept. Gate and value mapping are verbatim:
 * enabled only when {@code SystemProperties.getBoolean(
 * "ro.audio.gsensor_rotation", false)} is true, and rotation 0/1/2/3 maps
 * to {@code gsensor_rotation=270/0/90/180}, sent only on change plus once
 * at start.
 *
 * <p>Deliberate difference forced by living outside system_server: the
 * framework listener reported the sensor-based proposed rotation
 * ({@code WindowOrientationListener.getProposedRotation()}), while this
 * service reads {@code Display.getRotation()} (the applied display
 * rotation) via {@link DisplayManager}, so it follows the settled
 * rotation rather than the sensor proposal.
 */
public class RotationAudioForwarder extends Service {
    private static final String TAG = "P11PartsGsensor";
    private static final String PROPERTY = "ro.audio.gsensor_rotation";

    private DisplayManager mDisplayManager;
    private AudioManager mAudioManager;
    private int mLastRotation = -1;

    private final DisplayManager.DisplayListener mDisplayListener =
            new DisplayManager.DisplayListener() {
                @Override
                public void onDisplayAdded(int displayId) {
                }

                @Override
                public void onDisplayRemoved(int displayId) {
                }

                @Override
                public void onDisplayChanged(int displayId) {
                    if (displayId == Display.DEFAULT_DISPLAY) {
                        forwardCurrentRotation();
                    }
                }
            };

    @Override
    public void onCreate() {
        super.onCreate();
        if (!SystemProperties.getBoolean(PROPERTY, false)) {
            Log.i(TAG, PROPERTY + " is off, gsensor forwarding disabled");
            return;
        }
        mDisplayManager = getSystemService(DisplayManager.class);
        mAudioManager = getSystemService(AudioManager.class);
        if (mDisplayManager == null || mAudioManager == null) {
            Log.w(TAG, "missing DisplayManager/AudioManager, gsensor "
                    + "forwarding disabled");
            mDisplayManager = null;
            mAudioManager = null;
            return;
        }
        mDisplayManager.registerDisplayListener(mDisplayListener,
                new Handler(Looper.getMainLooper()));
        // mLastRotation is -1, so this sends the initial value once,
        // matching the framework init-time send.
        forwardCurrentRotation();
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        if (mDisplayManager == null) {
            // Disabled in onCreate (property off or missing services).
            stopSelf(startId);
            return START_NOT_STICKY;
        }
        return START_STICKY;
    }

    @Override
    public void onDestroy() {
        if (mDisplayManager != null) {
            mDisplayManager.unregisterDisplayListener(mDisplayListener);
        }
        super.onDestroy();
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    private void forwardCurrentRotation() {
        Display display = mDisplayManager.getDisplay(Display.DEFAULT_DISPLAY);
        if (display == null) {
            return;
        }
        int rotation = display.getRotation();
        if (rotation == mLastRotation) {
            return;
        }
        String param;
        switch (rotation) {
            case Surface.ROTATION_0:
                param = "gsensor_rotation=270";
                break;
            case Surface.ROTATION_90:
                param = "gsensor_rotation=0";
                break;
            case Surface.ROTATION_180:
                param = "gsensor_rotation=90";
                break;
            case Surface.ROTATION_270:
                param = "gsensor_rotation=180";
                break;
            default:
                Log.w(TAG, "Unexpected rotation: " + rotation);
                return;
        }
        mLastRotation = rotation;
        mAudioManager.setParameters(param);
        Log.i(TAG, param + " (rotation=" + rotation + ")");
    }
}
