// Copyright (C) 2026 The LineageOS Project
//
// SPDX-License-Identifier: Apache-2.0

package org.lineageos.dolbysettings;

import android.app.Activity;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.database.ContentObserver;
import android.media.AudioManager;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.provider.Settings;
import android.util.Log;
import android.view.View;
import android.widget.CompoundButton;
import android.widget.RadioButton;
import android.widget.RadioGroup;
import android.widget.Switch;
import android.widget.TextView;

/**
 * Dolby Atmos settings page (device-specific, standalone priv-app).
 *
 * <p>It only reads/writes the stock keys handled by {@link DolbyState};
 * daxService applies them. Status text is shown in separate rows: requested
 * state (key values, verbatim), service state (package + process probe),
 * DAP registration state (queryEffects), and the actual enabled state,
 * which indirect probes cannot confirm and which therefore stays "unknown".
 * Controls are enabled only when all availability layers are positive.
 */
public class DolbySettingsActivity extends Activity {
    private Switch mSwitch;
    private RadioGroup mRadioMode;
    private RadioButton mRadioDynamic;
    private RadioButton mRadioMovie;
    private RadioButton mRadioMusic;
    private TextView mTextRequested;
    private TextView mTextServiceStatus;
    private TextView mTextNote;
    private boolean mUpdatingUi;
    private boolean mSystemKeyDegraded;

    private final ContentObserver mSettingsObserver =
            new ContentObserver(new Handler(Looper.getMainLooper())) {
                @Override
                public void onChange(boolean selfChange, android.net.Uri uri) {
                    super.onChange(selfChange, uri);
                    Log.i(DolbyState.TAG, "settings key changed uri=" + uri);
                    refreshUi();
                }
            };

    private final BroadcastReceiver mAudioBecomingNoisyReceiver =
            new BroadcastReceiver() {
                @Override
                public void onReceive(Context context, Intent intent) {
                    // Routing changed (e.g. headphones unplugged): the keys
                    // are unchanged, but re-read and repaint so the page
                    // never shows stale state after a route switch.
                    Log.i(DolbyState.TAG, "AUDIO_BECOMING_NOISY received; refreshing");
                    refreshUi();
                }
            };

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        setContentView(R.layout.activity_dolby_settings);

        mSwitch = findViewById(R.id.switch_dolby);
        mRadioMode = findViewById(R.id.radio_mode);
        mRadioDynamic = findViewById(R.id.radio_dynamic);
        mRadioMovie = findViewById(R.id.radio_movie);
        mRadioMusic = findViewById(R.id.radio_music);
        mTextRequested = findViewById(R.id.text_requested);
        mTextServiceStatus = findViewById(R.id.text_service_status);
        mTextNote = findViewById(R.id.text_note);

        mSwitch.setOnCheckedChangeListener(
                new CompoundButton.OnCheckedChangeListener() {
                    @Override
                    public void onCheckedChanged(CompoundButton button, boolean isChecked) {
                        if (mUpdatingUi) {
                            return;
                        }
                        DolbyState.setRequestedOn(
                                DolbySettingsActivity.this, isChecked);
                    }
                });

        mRadioMode.setOnCheckedChangeListener(
                new RadioGroup.OnCheckedChangeListener() {
                    @Override
                    public void onCheckedChanged(RadioGroup group, int checkedId) {
                        if (mUpdatingUi || checkedId == View.NO_ID) {
                            return;
                        }
                        int profile = DolbyState.PROFILE_DYNAMIC;
                        if (checkedId == R.id.radio_movie) {
                            profile = DolbyState.PROFILE_MOVIE;
                        } else if (checkedId == R.id.radio_music) {
                            profile = DolbyState.PROFILE_MUSIC;
                        }
                        DolbyState.ProfileWriteResult writeResult =
                                DolbyState.setProfile(
                                        DolbySettingsActivity.this, profile);
                        mSystemKeyDegraded = writeResult.isSystemDegraded();
                        if (mSystemKeyDegraded) {
                            Log.i(DolbyState.TAG, "profile write degraded to"
                                    + " Global-only; System compatibility key"
                                    + " not written");
                        }
                        // Stock setDolbyMode() also turns DsOn on when a mode
                        // is picked while off; mirror that intent by key.
                        if (!DolbyState.isRequestedOn(DolbySettingsActivity.this)) {
                            DolbyState.setRequestedOn(
                                    DolbySettingsActivity.this, true);
                        }
                    }
                });
    }

    @Override
    protected void onStart() {
        super.onStart();
        getContentResolver().registerContentObserver(
                Settings.Global.getUriFor(DolbyState.KEY_STATE), false,
                mSettingsObserver);
        getContentResolver().registerContentObserver(
                Settings.Global.getUriFor(DolbyState.KEY_PROFILE), false,
                mSettingsObserver);
        getContentResolver().registerContentObserver(
                Settings.System.getUriFor(DolbyState.KEY_UI_MODE), false,
                mSettingsObserver);
        registerReceiver(mAudioBecomingNoisyReceiver,
                new IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY),
                Context.RECEIVER_EXPORTED);
        refreshUi();
    }

    @Override
    protected void onStop() {
        super.onStop();
        getContentResolver().unregisterContentObserver(mSettingsObserver);
        unregisterReceiver(mAudioBecomingNoisyReceiver);
    }

    private void refreshUi() {
        boolean requestedOn = DolbyState.isRequestedOn(this);
        int profile = DolbyState.getProfile(this);
        DolbyState.Availability availability = DolbyState.probeAvailability(this);
        Log.i(DolbyState.TAG, "refresh requestedOn=" + requestedOn
                + " profile=" + profile
                + " uiMode=" + DolbyState.getUiMode(this)
                + " systemKeyDegraded=" + mSystemKeyDegraded
                + " " + availability.toLogString());

        mUpdatingUi = true;
        mSwitch.setChecked(requestedOn);
        int checkedId = View.NO_ID;
        int modeNameRes = R.string.mode_custom_internal;
        if (profile == DolbyState.PROFILE_DYNAMIC) {
            checkedId = R.id.radio_dynamic;
            modeNameRes = R.string.mode_dynamic;
        } else if (profile == DolbyState.PROFILE_MOVIE) {
            checkedId = R.id.radio_movie;
            modeNameRes = R.string.mode_movie;
        } else if (profile == DolbyState.PROFILE_MUSIC) {
            checkedId = R.id.radio_music;
            modeNameRes = R.string.mode_music;
        }
        mRadioMode.check(checkedId);

        mTextRequested.setText(getString(
                R.string.requested_state_title) + ": " + getString(
                R.string.requested_state_format,
                getString(requestedOn ? R.string.state_on : R.string.state_off),
                getString(modeNameRes)));

        // Row 2: service state (installed + process probe).
        // Row 3: registration state (queryEffects only, creates nothing).
        // Actual enabled state cannot be confirmed without creating an
        // AudioEffect ourselves, so it is always shown as unknown.
        String status = getString(R.string.service_status_title) + "\n"
                + getString(availability.packagePresent
                        ? R.string.service_package_present
                        : R.string.service_package_missing)
                + "\n"
                + getString(processTextRes(availability.processState))
                + "\n"
                + getString(registrationTextRes(availability.registrationState))
                + "\n"
                + getString(R.string.service_enabled_unknown);
        mTextServiceStatus.setText(status);

        boolean controlsEnabled = availability.isUsable();
        mSwitch.setEnabled(controlsEnabled);
        mRadioDynamic.setEnabled(controlsEnabled);
        mRadioMovie.setEnabled(controlsEnabled);
        mRadioMusic.setEnabled(controlsEnabled);
        float alpha = controlsEnabled ? 1.0f : 0.38f;
        mSwitch.setAlpha(alpha);
        mRadioMode.setAlpha(alpha);
        int noteRes;
        if (mSystemKeyDegraded) {
            noteRes = R.string.note_system_key_degraded;
        } else if (controlsEnabled) {
            noteRes = R.string.note_indirect;
        } else {
            noteRes = R.string.service_unavailable_summary;
        }
        mTextNote.setText(getString(noteRes));
        mUpdatingUi = false;
    }

    private int processTextRes(DolbyState.ProcessState processState) {
        switch (processState) {
            case ALIVE:
                return R.string.service_process_alive;
            case NOT_RUNNING:
                return R.string.service_process_not_running;
            default:
                return R.string.service_process_unknown;
        }
    }

    private int registrationTextRes(DolbyState.RegistrationState registrationState) {
        switch (registrationState) {
            case REGISTERED:
                return R.string.service_effect_registered;
            case NOT_REGISTERED:
                return R.string.service_effect_not_registered;
            default:
                return R.string.service_effect_unknown;
        }
    }
}
