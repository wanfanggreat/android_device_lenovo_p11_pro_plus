// Copyright (C) 2027 The LineageOS Project
//
// SPDX-License-Identifier: Apache-2.0

package org.lineageos.p11parts;

import android.app.Service;
import android.content.BroadcastReceiver;
import android.content.ContentResolver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.database.ContentObserver;
import android.hardware.Sensor;
import android.hardware.SensorEvent;
import android.hardware.SensorEventListener;
import android.hardware.SensorManager;
import android.net.Uri;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.IBinder;
import android.os.Looper;
import android.os.PowerManager;
import android.provider.Settings;
import android.util.Log;

import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;

/**
 * Background sunlight HBM control, migrated from frameworks/base
 * LenovoHbmController (commit 60e85136).
 *
 * <p>Original gates, all required: ro.config.lgsi.high_brightness,
 * zui_screen_enhance_enabled == 1, automatic brightness enabled, a valid
 * ambient lux reading {@code >= 10001}, display STATE_ON, and throttled
 * brightness at maximum. Enable was delayed 300 ms and sysfs writes were
 * guarded by a generation counter (anti-ABA) with at most 3 retries
 * (500 ms apart) on failure; disallowing wrote the off value when enabled.
 *
 * <p>Mapping differences forced by living outside system_server:
 * <ul>
 *   <li>STATE_ON becomes PowerManager.isInteractive() (screen on/off
 *       broadcasts re-evaluate promptly).</li>
 *   <li>Throttled brightness at PowerManager.BRIGHTNESS_MAX (1.0f,
 *       normalized) becomes Settings.System.SCREEN_BRIGHTNESS_MODE ==
 *       SCREEN_BRIGHTNESS_MODE_AUTOMATIC and SCREEN_BRIGHTNESS {@code >=}
 *       255. The Settings scale peaks at the same maximum, but it is the
 *       last brightness the framework published for the setting, not the
 *       live throttled/clamped state DisplayPowerController decided on;
 *       transient differences are possible around brightness changes.</li>
 *   <li>Ambient lux comes from this app's own TYPE_LIGHT listener instead
 *       of AutomaticBrightnessController's valid-lux snapshot.</li>
 *   <li>The setting is read through HbmState (Global/System mirrored; see
 *       there for why both tables are observed).</li>
 * </ul>
 * Kernel node and values are unchanged from the framework controller:
 * "/sys/class/ref/ref/brightness_crtl", "1" to enable, "0" to disable.
 */
public class LenovoHbmService extends Service {
    private static final int MIN_LUX = 10001;
    private static final int ENABLE_DELAY_MS = 300;
    private static final int RETRY_DELAY_MS = 500;
    private static final int MAX_RETRIES = 3;
    private static final int BRIGHTNESS_MAX_SETTINGS = 255;
    private static final String NODE = "/sys/class/ref/ref/brightness_crtl";

    private Handler mHandler;
    private Handler mIoHandler;
    private HandlerThread mIoThread;
    private SensorManager mSensorManager;
    private PowerManager mPowerManager;
    private boolean mPropertyEnabled;

    // The fields below are confined to the main thread (sensor listener,
    // observers and receivers are all delivered there); only the file
    // write itself runs on the IO thread and posts its result back.
    private boolean mAllowed;
    private boolean mEnabled;
    private boolean mAmbientLuxValid;
    private float mAmbientLux;
    private int mGeneration;
    private int mRetries;

    private final Runnable mEnable = () -> {
        if (mAllowed && !mEnabled) {
            setEnabled(true);
        }
    };

    private final SensorEventListener mLightListener = new SensorEventListener() {
        @Override
        public void onSensorChanged(SensorEvent event) {
            if (event.sensor.getType() != Sensor.TYPE_LIGHT
                    || event.values.length == 0) {
                return;
            }
            mAmbientLux = event.values[0];
            mAmbientLuxValid = true;
            evaluate();
        }

        @Override
        public void onAccuracyChanged(Sensor sensor, int accuracy) {
            // No framework equivalent to mirror; readings stay usable.
        }
    };

    private final ContentObserver mSettingsObserver =
            new ContentObserver(new Handler(Looper.getMainLooper())) {
                @Override
                public void onChange(boolean selfChange, Uri uri) {
                    super.onChange(selfChange, uri);
                    evaluate();
                }
            };

    private final BroadcastReceiver mScreenReceiver = new BroadcastReceiver() {
        @Override
        public void onReceive(Context context, Intent intent) {
            evaluate();
        }
    };

    @Override
    public void onCreate() {
        super.onCreate();
        mHandler = new Handler(Looper.getMainLooper());
        mIoThread = new HandlerThread("LenovoHbmIo");
        mIoThread.start();
        mIoHandler = new Handler(mIoThread.getLooper());

        // The framework controller read this ro.* property once at
        // construction; it cannot change after boot.
        mPropertyEnabled = HbmState.isSupported();
        Log.i(HbmState.TAG, "service created, " + HbmState.PROPERTY_SUPPORTED
                + "=" + mPropertyEnabled);

        mSensorManager = getSystemService(SensorManager.class);
        mPowerManager = getSystemService(PowerManager.class);
        Sensor lightSensor = mSensorManager == null ? null
                : mSensorManager.getDefaultSensor(Sensor.TYPE_LIGHT);
        if (lightSensor == null) {
            Log.w(HbmState.TAG, "no TYPE_LIGHT sensor, HBM can never trigger");
        } else if (!mSensorManager.registerListener(mLightListener, lightSensor,
                SensorManager.SENSOR_DELAY_NORMAL, mHandler)) {
            Log.w(HbmState.TAG, "failed to register TYPE_LIGHT listener");
        }

        ContentResolver resolver = getContentResolver();
        resolver.registerContentObserver(
                Settings.System.getUriFor(HbmState.KEY_SETTING), false,
                mSettingsObserver);
        resolver.registerContentObserver(
                Settings.Global.getUriFor(HbmState.KEY_SETTING), false,
                mSettingsObserver);
        resolver.registerContentObserver(
                Settings.System.getUriFor(Settings.System.SCREEN_BRIGHTNESS_MODE),
                false, mSettingsObserver);
        resolver.registerContentObserver(
                Settings.System.getUriFor(Settings.System.SCREEN_BRIGHTNESS),
                false, mSettingsObserver);

        IntentFilter screenFilter = new IntentFilter();
        screenFilter.addAction(Intent.ACTION_SCREEN_ON);
        screenFilter.addAction(Intent.ACTION_SCREEN_OFF);
        registerReceiver(mScreenReceiver, screenFilter, Context.RECEIVER_NOT_EXPORTED);

        evaluate();
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        return START_STICKY;
    }

    @Override
    public void onDestroy() {
        if (mSensorManager != null) {
            mSensorManager.unregisterListener(mLightListener);
        }
        getContentResolver().unregisterContentObserver(mSettingsObserver);
        try {
            unregisterReceiver(mScreenReceiver);
        } catch (RuntimeException e) {
            Log.w(HbmState.TAG, "screen receiver was not registered", e);
        }
        mHandler.removeCallbacksAndMessages(null);
        mIoThread.quitSafely();
        super.onDestroy();
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    private void evaluate() {
        boolean allowed = mPropertyEnabled
                && HbmState.isEnabled(this)
                && mPowerManager != null && mPowerManager.isInteractive()
                && getSystemInt(Settings.System.SCREEN_BRIGHTNESS_MODE, 0)
                        == Settings.System.SCREEN_BRIGHTNESS_MODE_AUTOMATIC
                && getSystemInt(Settings.System.SCREEN_BRIGHTNESS, 0)
                        >= BRIGHTNESS_MAX_SETTINGS
                && mAmbientLuxValid
                && mAmbientLux >= MIN_LUX;
        update(allowed);
    }

    // Port of LenovoHbmController.update(): on disallow, cancel a pending
    // enable and write the off value if currently enabled; on allow,
    // schedule the enable after the same 300 ms delay.
    private void update(boolean allowed) {
        mAllowed = allowed;
        if (!allowed) {
            mRetries = 0;
            mHandler.removeCallbacks(mEnable);
            if (mEnabled) {
                setEnabled(false);
            }
        } else if (!mEnabled && !mHandler.hasCallbacks(mEnable)) {
            mHandler.postDelayed(mEnable, ENABLE_DELAY_MS);
        }
    }

    // Port of LenovoHbmController.setEnabled(): generation-guarded async
    // write; a failed enable retries while still allowed, at most
    // MAX_RETRIES times. Failures are logged, never fatal.
    private void setEnabled(boolean enabled) {
        final int generation = ++mGeneration;
        mEnabled = enabled;
        mIoHandler.post(() -> {
            try {
                writeNode(enabled);
                if (enabled) {
                    mHandler.post(() -> {
                        if (mGeneration == generation) {
                            mRetries = 0;
                        }
                    });
                }
            } catch (IOException e) {
                Log.w(HbmState.TAG, "Failed to set HBM=" + enabled, e);
                // A panel transition can reject the write. Retry while
                // still allowed.
                mHandler.post(() -> {
                    if (mGeneration != generation) {
                        return;
                    }
                    mEnabled = !enabled;
                    if (enabled && mAllowed && mRetries < MAX_RETRIES
                            && !mHandler.hasCallbacks(mEnable)) {
                        mRetries++;
                        Log.i(HbmState.TAG, "retrying HBM enable, attempt="
                                + mRetries + " of " + MAX_RETRIES);
                        mHandler.postDelayed(mEnable, RETRY_DELAY_MS);
                    }
                });
            }
        });
    }

    private static void writeNode(boolean enabled) throws IOException {
        byte[] value = (enabled ? "1" : "0").getBytes(StandardCharsets.UTF_8);
        try (FileOutputStream out = new FileOutputStream(NODE)) {
            out.write(value);
            out.flush();
        }
    }

    private int getSystemInt(String name, int def) {
        try {
            return Settings.System.getInt(getContentResolver(), name, def);
        } catch (RuntimeException e) {
            Log.w(HbmState.TAG, "read System " + name + " failed, using default "
                    + def, e);
            return def;
        }
    }
}
