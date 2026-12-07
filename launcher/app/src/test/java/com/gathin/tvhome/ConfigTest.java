package com.gathin.tvhome;

import org.junit.Test;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

public class ConfigTest {
    @Test
    public void rejectsCtsDummyStubs() {
        assertFalse(Config.isSafeActivityInfo(true, null,
                "com.amazon.tv.settings.v2.compliance.CTSDummySettingsHandler"));
    }

    @Test
    public void rejectsUnexportedOrPermissionGatedActivities() {
        assertFalse(Config.isSafeActivityInfo(false, null,
                "com.amazon.tv.settings.v2.tv.SettingsActivity"));
        assertFalse(Config.isSafeActivityInfo(true, "com.amazon.tv.permission.LAUNCHER_SETTINGS",
                "com.amazon.tv.settings.v2.tv.SettingsActivity"));
        assertFalse(Config.isSafeActivityInfo(true, null, null));
    }

    @Test
    public void acceptsExportedUnprivilegedSettingsActivities() {
        assertTrue(Config.isSafeActivityInfo(true, null,
                "com.amazon.tv.settings.v2.tv.controllers_bluetooth_devices.ControllersAndBluetoothActivity"));
        assertTrue(Config.isSafeActivityInfo(true, null,
                "com.amazon.tv.settings.v2.tv.device.DeviceActivity"));
        assertTrue(Config.isSafeActivityInfo(true, null,
                "com.amazon.tv.devicecontrolsettings.screens.main_menu.OzOobeSettingsActivity"));
    }
}
