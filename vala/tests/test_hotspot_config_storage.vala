/*
 * Copyright (C) 2026 hypr-network-manager Developers
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program.  If not, see <http://www.gnu.org/licenses/>.
 */

using GLib;
using HyprNetworkManager.Models;

private class FakeHotspotSecretBackend : GLib.Object, HotspotSecretBackend {
    public string? stored_password = null;
    public bool fail_store = false;
    public bool fail_clear = false;
    public int lookup_calls = 0;

    public async string? lookup (Cancellable? cancellable) throws GLib.Error {
        lookup_calls++;
        return stored_password;
    }

    public async void store (string password, Cancellable? cancellable) throws GLib.Error {
        if (fail_store) {
            throw new IOError.FAILED ("simulated Secret Service store failure");
        }
        stored_password = password;
    }

    public async void clear (Cancellable? cancellable) throws GLib.Error {
        if (fail_clear) {
            throw new IOError.FAILED ("simulated Secret Service clear failure");
        }
        stored_password = null;
    }
}

private static string create_temp_config_path () {
    try {
        string state_home = DirUtils.make_tmp ("hynm-hotspot-storage.XXXXXX");
        return Path.build_filename (state_home, "hotspot.json");
    } catch (FileError e) {
        error ("Unable to create temporary state directory: %s", e.message);
    }
}

private static void remove_temp_config_path (string path) {
    FileUtils.remove (path);
    DirUtils.remove (Path.get_dirname (path));
}

private static GLib.Error? save_sync (HotspotConfig config) {
    GLib.Error? failure = null;
    bool timed_out = false;
    var loop = new MainLoop ();
    uint timeout_id = Timeout.add (2000, () => {
        timed_out = true;
        loop.quit ();
        return Source.REMOVE;
    });
    HotspotConfigStorage.save.begin (config, null, (obj, res) => {
        try {
            HotspotConfigStorage.save.end (res);
        } catch (GLib.Error e) {
            failure = e;
        }
        if (timeout_id != 0) {
            Source.remove (timeout_id);
            timeout_id = 0;
        }
        loop.quit ();
    });
    loop.run ();
    assert (!timed_out);
    return failure;
}

private static GLib.Error? load_sync (HotspotConfig config) {
    GLib.Error? failure = null;
    bool timed_out = false;
    var loop = new MainLoop ();
    uint timeout_id = Timeout.add (2000, () => {
        timed_out = true;
        loop.quit ();
        return Source.REMOVE;
    });
    HotspotConfigStorage.load.begin (config, null, (obj, res) => {
        try {
            HotspotConfigStorage.load.end (res);
        } catch (GLib.Error e) {
            failure = e;
        }
        if (timeout_id != 0) {
            Source.remove (timeout_id);
            timeout_id = 0;
        }
        loop.quit ();
    });
    loop.run ();
    assert (!timed_out);
    return failure;
}

private static void assert_success (GLib.Error? failure) {
    if (failure != null) {
        error ("Unexpected hotspot storage failure: %s", failure.message);
    }
}

private static void test_private_storage_mode () {
    string path = create_temp_config_path ();
    var secrets = new FakeHotspotSecretBackend ();
    HotspotConfigStorage.set_test_dependencies (path, secrets);

    var config = new HotspotConfig ();
    config.ssid = "Private AP";
    config.password = "private passphrase";
    assert_success (save_sync (config));

    FileInfo info;
    try {
        info = File.new_for_path (path).query_info (
            "unix::mode",
            FileQueryInfoFlags.NONE
        );
    } catch (GLib.Error e) {
        error ("Unable to inspect saved hotspot configuration: %s", e.message);
    }
    uint32 mode = info.get_attribute_uint32 ("unix::mode") & 0777;
    assert (mode == 0600);

    string raw_config;
    try {
        FileUtils.get_contents (path, out raw_config);
    } catch (GLib.Error e) {
        error ("Unable to read saved hotspot configuration: %s", e.message);
    }
    assert (!raw_config.contains (config.password));
    assert (raw_config.contains ("secret-service"));

    var loaded = new HotspotConfig ();
    assert_success (load_sync (loaded));
    assert (loaded.ssid == config.ssid);
    assert (loaded.password == config.password);

    remove_temp_config_path (path);
}

private static void test_local_fallback_overrides_stale_secret () {
    string path = create_temp_config_path ();
    var secrets = new FakeHotspotSecretBackend ();
    secrets.stored_password = "stale password";
    secrets.fail_store = true;
    HotspotConfigStorage.set_test_dependencies (path, secrets);

    var config = new HotspotConfig ();
    config.password = "current password";
    Test.expect_message (
        "hypr-nm.hotspot-storage",
        LogLevelFlags.LEVEL_WARNING,
        "*using the private local fallback*"
    );
    assert_success (save_sync (config));
    Test.assert_expected_messages ();

    var loaded = new HotspotConfig ();
    assert_success (load_sync (loaded));
    assert (loaded.password == config.password);
    assert (secrets.lookup_calls == 0);

    remove_temp_config_path (path);
}

private static void test_clear_failure_ignores_stale_secret () {
    string path = create_temp_config_path ();
    var secrets = new FakeHotspotSecretBackend ();
    secrets.stored_password = "stale password";
    secrets.fail_clear = true;
    HotspotConfigStorage.set_test_dependencies (path, secrets);

    var config = new HotspotConfig ();
    config.password = "";
    Test.expect_message (
        "hypr-nm.hotspot-storage",
        LogLevelFlags.LEVEL_WARNING,
        "*the local configuration will ignore it*"
    );
    assert_success (save_sync (config));
    Test.assert_expected_messages ();

    var loaded = new HotspotConfig ();
    assert_success (load_sync (loaded));
    assert (loaded.password == "");
    assert (secrets.lookup_calls == 0);

    remove_temp_config_path (path);
}

private static void test_permissions_failure () {
    string path = create_temp_config_path ();
    var secrets = new FakeHotspotSecretBackend ();
    HotspotConfigStorage.set_test_dependencies (path, secrets);

    DirUtils.create_with_parents (path, 0700);

    var config = new HotspotConfig ();
    config.ssid = "Test";
    assert (save_sync (config) != null);

    DirUtils.remove (path);
    DirUtils.remove (Path.get_dirname (path));
}

private static void test_malformed_json () {
    string path = create_temp_config_path ();
    var secrets = new FakeHotspotSecretBackend ();
    HotspotConfigStorage.set_test_dependencies (path, secrets);

    try {
        FileUtils.set_contents_full (
            path,
            "{ malformed json",
            -1,
            FileSetContentsFlags.CONSISTENT,
            0600
        );
    } catch (GLib.Error e) {
        error ("Failed to write malformed JSON: %s", e.message);
    }

    var loaded = new HotspotConfig ();
    loaded.ssid = "Fallback";
    assert (load_sync (loaded) != null);
    assert (loaded.ssid == "Fallback");

    remove_temp_config_path (path);
}

private static void test_wrong_json_types_do_not_crash () {
    string path = create_temp_config_path ();
    var secrets = new FakeHotspotSecretBackend ();
    HotspotConfigStorage.set_test_dependencies (path, secrets);

    string payload = """{
        "ssid": null,
        "security": 123,
        "band": ["5"],
        "is_hidden": "true",
        "timeout": "10",
        "ap_interface": {},
        "uplink_interface": false,
        "password_storage": null,
        "password": 42
    }""";
    try {
        FileUtils.set_contents_full (
            path,
            payload,
            -1,
            FileSetContentsFlags.CONSISTENT,
            0600
        );
    } catch (GLib.Error e) {
        error ("Failed to write typed-mismatch JSON: %s", e.message);
    }

    var loaded = new HotspotConfig ();
    loaded.ssid = "DefaultAP";
    loaded.timeout = 10;
    Test.expect_message ("hypr-nm.hotspot-storage", LogLevelFlags.LEVEL_WARNING, "*'ssid'*");
    Test.expect_message ("hypr-nm.hotspot-storage", LogLevelFlags.LEVEL_WARNING, "*'security'*");
    Test.expect_message ("hypr-nm.hotspot-storage", LogLevelFlags.LEVEL_WARNING, "*'band'*");
    Test.expect_message ("hypr-nm.hotspot-storage", LogLevelFlags.LEVEL_WARNING, "*'is_hidden'*");
    Test.expect_message ("hypr-nm.hotspot-storage", LogLevelFlags.LEVEL_WARNING, "*'timeout'*");
    Test.expect_message ("hypr-nm.hotspot-storage", LogLevelFlags.LEVEL_WARNING, "*'ap_interface'*");
    Test.expect_message ("hypr-nm.hotspot-storage", LogLevelFlags.LEVEL_WARNING, "*'uplink_interface'*");
    Test.expect_message ("hypr-nm.hotspot-storage", LogLevelFlags.LEVEL_WARNING, "*'password_storage'*");
    Test.expect_message ("hypr-nm.hotspot-storage", LogLevelFlags.LEVEL_WARNING, "*'password'*");
    assert_success (load_sync (loaded));
    Test.assert_expected_messages ();
    assert (loaded.ssid == "DefaultAP");
    assert (loaded.timeout == 10);
    assert (loaded.password == "");

    remove_temp_config_path (path);
}

private static void test_corrupted_local_password_rejected () {
    string path = create_temp_config_path ();
    var secrets = new FakeHotspotSecretBackend ();
    HotspotConfigStorage.set_test_dependencies (path, secrets);

    string key = "hypr-nm-fallback-id-12345";
    try {
        string content;
        FileUtils.get_contents ("/etc/machine-id", out content);
        if (content.strip () != "") {
            key = content.strip ();
        }
    } catch (GLib.Error e) {
        // Use fallback key
    }

    // XORing key[0] with itself produces a NUL byte after deobfuscation.
    uint8[] corrupt = { (uint8) key[0], (uint8) 'x' };
    string encoded = GLib.Base64.encode (corrupt);
    string payload = "{\"password_storage\":\"local\",\"password\":\"%s\"}".printf (encoded);

    try {
        FileUtils.set_contents_full (
            path,
            payload,
            -1,
            FileSetContentsFlags.CONSISTENT,
            0600
        );
    } catch (GLib.Error e) {
        error ("Failed to write corrupted local password JSON: %s", e.message);
    }

    var loaded = new HotspotConfig ();
    Test.expect_message (
        "hypr-nm.hotspot-storage",
        LogLevelFlags.LEVEL_WARNING,
        "*corrupted obfuscated hotspot password*"
    );
    assert_success (load_sync (loaded));
    Test.assert_expected_messages ();
    assert (loaded.password == "");

    remove_temp_config_path (path);
}

private static int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/hotspot-config-storage/private-mode", test_private_storage_mode);
    Test.add_func (
        "/hotspot-config-storage/local-fallback-overrides-stale-secret",
        test_local_fallback_overrides_stale_secret
    );
    Test.add_func (
        "/hotspot-config-storage/clear-failure-ignores-stale-secret",
        test_clear_failure_ignores_stale_secret
    );
    Test.add_func ("/hotspot-config-storage/permissions-failure", test_permissions_failure);
    Test.add_func ("/hotspot-config-storage/malformed-json", test_malformed_json);
    Test.add_func ("/hotspot-config-storage/wrong-json-types", test_wrong_json_types_do_not_crash);
    Test.add_func (
        "/hotspot-config-storage/corrupted-local-password",
        test_corrupted_local_password_rejected
    );
    return Test.run ();
}
