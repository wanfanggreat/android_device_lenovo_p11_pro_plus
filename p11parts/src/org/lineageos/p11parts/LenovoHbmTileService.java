// Copyright (C) 2027 The LineageOS Project
//
// SPDX-License-Identifier: Apache-2.0

package org.lineageos.p11parts;

import android.database.ContentObserver;
import android.graphics.drawable.Icon;
import android.os.Handler;
import android.os.Looper;
import android.provider.Settings;
import android.service.quicksettings.Tile;
import android.service.quicksettings.TileService;
import android.util.Log;

/**
 * Quick Settings tile for sunlight boost. Click toggles the same
 * {@code zui_screen_enhance_enabled} key the Settings switch and the
 * service evaluate (see {@link HbmState} for the Global/System mirroring).
 * State is read from that key on start listening and on every change.
 */
public class LenovoHbmTileService extends TileService {
    private final ContentObserver mSettingsObserver =
            new ContentObserver(new Handler(Looper.getMainLooper())) {
                @Override
                public void onChange(boolean selfChange, android.net.Uri uri) {
                    super.onChange(selfChange, uri);
                    updateTile();
                }
            };

    @Override
    public void onStartListening() {
        super.onStartListening();
        getContentResolver().registerContentObserver(
                Settings.Global.getUriFor(HbmState.KEY_SETTING), false,
                mSettingsObserver);
        getContentResolver().registerContentObserver(
                Settings.System.getUriFor(HbmState.KEY_SETTING), false,
                mSettingsObserver);
        updateTile();
    }

    @Override
    public void onStopListening() {
        getContentResolver().unregisterContentObserver(mSettingsObserver);
        super.onStopListening();
    }

    @Override
    public void onClick() {
        super.onClick();
        if (!HbmState.isSupported()) {
            Log.i(HbmState.TAG, "tile click ignored, "
                    + HbmState.PROPERTY_SUPPORTED + " is off");
            updateTile();
            return;
        }
        boolean enabled = HbmState.isEnabled(this);
        Log.i(HbmState.TAG, "tile click, currently enabled=" + enabled);
        HbmState.setEnabled(this, !enabled);
        updateTile();
    }

    private void updateTile() {
        Tile tile = getQsTile();
        if (tile == null) {
            return;
        }
        tile.setIcon(Icon.createWithResource(this, R.drawable.ic_sunlight_tile));
        tile.setLabel(getString(R.string.tile_label));
        if (!HbmState.isSupported()) {
            tile.setState(Tile.STATE_UNAVAILABLE);
            tile.setSubtitle(getString(R.string.tile_state_unavailable));
            tile.setStateDescription(getString(R.string.tile_state_unavailable));
            tile.updateTile();
            return;
        }
        boolean enabled = HbmState.isEnabled(this);
        tile.setState(enabled ? Tile.STATE_ACTIVE : Tile.STATE_INACTIVE);
        tile.setSubtitle(getString(enabled
                ? R.string.tile_subtitle_on : R.string.tile_subtitle_off));
        tile.setStateDescription(getString(enabled
                ? R.string.tile_subtitle_on : R.string.tile_subtitle_off));
        tile.updateTile();
    }
}
