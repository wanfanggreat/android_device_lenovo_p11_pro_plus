// Copyright (C) 2026 The LineageOS Project
//
// SPDX-License-Identifier: Apache-2.0

package org.lineageos.dolbysettings;

import android.database.ContentObserver;
import android.graphics.drawable.Icon;
import android.os.Handler;
import android.os.Looper;
import android.provider.Settings;
import android.service.quicksettings.Tile;
import android.service.quicksettings.TileService;
import android.util.Log;

/**
 * Quick Settings tile for Dolby Atmos.
 *
 * <p>Click toggles the stock {@code dlb_dap_state} key (same write path as
 * the settings page; daxService applies it). Long-press is handled by
 * SystemUI: CustomTile.getLongClickIntent() resolves the
 * {@code QS_TILE_PREFERENCES} activity in this package, which is
 * DolbySettingsActivity. Note on A17 TileService API (checked in-tree,
 * frameworks/base TileService.java): the Intent overload of
 * startActivityAndCollapse() is deprecated and throws
 * UnsupportedOperationException on UPSIDE_DOWN_CAKE+; the PendingIntent
 * overload is the replacement if a manual launch is ever needed. This
 * tile needs no manual launch because the long-press mechanism above
 * resolves the activity itself.
 *
 * <p>State shown is always the requested state (key value), with an
 * indirect availability probe for the STATE_UNAVAILABLE case; it never
 * claims that audio is actually being processed.
 */
public class DolbyTileService extends TileService {
    private final ContentObserver mSettingsObserver =
            new ContentObserver(new Handler(Looper.getMainLooper())) {
                @Override
                public void onChange(boolean selfChange, android.net.Uri uri) {
                    super.onChange(selfChange, uri);
                    Log.i(DolbyState.TAG, "tile: settings key changed uri=" + uri);
                    updateTileFromKeys();
                }
            };

    @Override
    public void onStartListening() {
        super.onStartListening();
        getContentResolver().registerContentObserver(
                Settings.Global.getUriFor(DolbyState.KEY_STATE), false,
                mSettingsObserver);
        getContentResolver().registerContentObserver(
                Settings.Global.getUriFor(DolbyState.KEY_PROFILE), false,
                mSettingsObserver);
        updateTileFromKeys();
    }

    @Override
    public void onStopListening() {
        getContentResolver().unregisterContentObserver(mSettingsObserver);
        super.onStopListening();
    }

    @Override
    public void onClick() {
        super.onClick();
        boolean packagePresent = DolbyState.isDaxServicePackagePresent(this);
        Log.i(DolbyState.TAG, "tile click; daxPackagePresent=" + packagePresent);
        if (!packagePresent) {
            updateTileFromKeys();
            return;
        }
        DolbyState.setRequestedOn(this, !DolbyState.isRequestedOn(this));
        updateTileFromKeys();
    }

    private void updateTileFromKeys() {
        Tile tile = getQsTile();
        if (tile == null) {
            return;
        }
        tile.setIcon(Icon.createWithResource(this, R.drawable.ic_dolby_tile));
        tile.setLabel(getString(R.string.tile_label));

        boolean packagePresent = DolbyState.isDaxServicePackagePresent(this);
        if (!packagePresent) {
            tile.setState(Tile.STATE_UNAVAILABLE);
            tile.setSubtitle(getString(R.string.tile_state_unavailable));
            tile.setStateDescription(getString(R.string.service_unavailable));
            Log.i(DolbyState.TAG, "tile state=UNAVAILABLE (daxService package missing)");
            tile.updateTile();
            return;
        }

        boolean requestedOn = DolbyState.isRequestedOn(this);
        int profile = DolbyState.getProfile(this);
        tile.setState(requestedOn ? Tile.STATE_ACTIVE : Tile.STATE_INACTIVE);
        tile.setSubtitle(getString(requestedOn
                ? R.string.tile_subtitle_on : R.string.tile_subtitle_off));
        tile.setStateDescription(getString(
                R.string.requested_state_format,
                getString(requestedOn ? R.string.state_on : R.string.state_off),
                getString(modeNameForProfile(profile))));
        Log.i(DolbyState.TAG, "tile state=" + (requestedOn ? "ACTIVE" : "INACTIVE")
                + " profile=" + profile);
        tile.updateTile();
    }

    private int modeNameForProfile(int profile) {
        if (profile == DolbyState.PROFILE_DYNAMIC) {
            return R.string.mode_dynamic;
        } else if (profile == DolbyState.PROFILE_MOVIE) {
            return R.string.mode_movie;
        } else if (profile == DolbyState.PROFILE_MUSIC) {
            return R.string.mode_music;
        }
        return R.string.mode_custom_internal;
    }
}
