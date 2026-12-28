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

using Constants;
using GLib;

private static string? config_fixture_path;

private static void test_load_default_config () {
    AppConfig config = AppConfig.load (config_fixture_path);

    assert (config.window_width == 480);
    assert (config.window_height == 680);
    assert (config.layer_shell_layer == LayerShellLayer.OVERLAY);
    assert (config.log_level == AppLogLevel.INFO);
    assert (config.anchor_top);
    assert (config.anchor_right);
    assert (!config.anchor_bottom);
    assert (!config.anchor_left);
    assert (config.margin_top == 8);
    assert (config.margin_right == 8);
    assert (config.margin_bottom == 8);
    assert (config.margin_left == 8);
    assert (config.scan_interval == 20);
    assert (config.pending_wifi_connect_timeout_ms == 15000);
    assert (!config.close_on_connect);
    assert (!config.show_bssid);
    assert (!config.show_frequency);
    assert (config.show_band);
}

private static string write_temp_config (string content) {
    try {
        string dir = DirUtils.make_tmp ("hynm-config-test.XXXXXX");
        string path = Path.build_filename (dir, "config.json");
        FileUtils.set_contents (path, content);
        return path;
    } catch (FileError e) {
        error ("Unable to create temp config file: %s", e.message);
    }
}

private static void cleanup_temp_config (string path) {
    FileUtils.remove (path);
    DirUtils.remove (Path.get_dirname (path));
}

private static void test_missing_file_uses_defaults () {
    AppConfig config = AppConfig.load ("/nonexistent/hypr-nm-config-does-not-exist.json");
    assert (config.window_width == MainWindowUiMetrics.DEFAULT_WINDOW_WIDTH);
    assert (config.window_height == MainWindowUiMetrics.DEFAULT_WINDOW_HEIGHT);
    assert (config.layer_shell_layer == LayerShellLayer.OVERLAY);
    assert (config.log_level == AppLogLevel.INFO);
    assert (config.anchor_top);
    assert (config.anchor_right);
}

private static void test_malformed_and_non_object_json_fallback () {
    string malformed = write_temp_config ("{ not valid json");
    AppConfig c1 = AppConfig.load (malformed);
    assert (c1.window_width == MainWindowUiMetrics.DEFAULT_WINDOW_WIDTH);
    cleanup_temp_config (malformed);

    string array_root = write_temp_config ("[1, 2, 3]");
    AppConfig c2 = AppConfig.load (array_root);
    assert (c2.window_width == MainWindowUiMetrics.DEFAULT_WINDOW_WIDTH);
    cleanup_temp_config (array_root);
}

private static void test_oversize_config_rejected () {
    // MAX_CONFIG_FILE_BYTES is 1 MiB; build a 1 MiB + 64 byte payload.
    var sb = new StringBuilder.sized (1024 * 1024 + 128);
    sb.append ("{\"window_width\": 999, \"_comment\": \"");
    for (int i = 0; i < 1024 * 1024 + 64; i++) {
        sb.append_c ('a');
    }
    sb.append ("\"}");
    string path = write_temp_config (sb.str);

    Test.expect_message ("hypr-nm.config", LogLevelFlags.LEVEL_WARNING, "*rejected oversize file*");
    AppConfig cfg = AppConfig.load (path);
    Test.assert_expected_messages ();
    assert (cfg.window_width == MainWindowUiMetrics.DEFAULT_WINDOW_WIDTH);
    cleanup_temp_config (path);
}

private static void test_invalid_values_and_types_preserve_defaults () {
    string path = write_temp_config ("""{
        "window_width": -100,
        "window_height": "tall",
        "scan_interval": 0,
        "pending_wifi_connect_timeout_ms": 12.5,
        "close_on_connect": "yes",
        "layer_shell_layer": "invalid-layer",
        "log_level": "verbose",
        "position": "bottom-left",
        "unknown_setting": 123
    }""");

    Test.expect_message ("hypr-nm.config", LogLevelFlags.LEVEL_WARNING, "*Unknown configuration key 'unknown_setting'*");
    Test.expect_message ("hypr-nm.config", LogLevelFlags.LEVEL_WARNING, "*'log_level'*");
    Test.expect_message ("hypr-nm.config", LogLevelFlags.LEVEL_WARNING, "*'layer_shell_layer'*");

    AppConfig cfg = AppConfig.load (path);
    Test.assert_expected_messages ();

    assert (cfg.window_width == MainWindowUiMetrics.DEFAULT_WINDOW_WIDTH);
    assert (cfg.window_height == MainWindowUiMetrics.DEFAULT_WINDOW_HEIGHT);
    assert (cfg.scan_interval == (int) Timeouts.DEFAULT_SCAN_INTERVAL_SECONDS);
    assert (cfg.pending_wifi_connect_timeout_ms == (int) Timeouts.PENDING_WIFI_CONNECT_TIMEOUT_MS);
    assert (cfg.close_on_connect);
    assert (cfg.layer_shell_layer == LayerShellLayer.OVERLAY);
    assert (cfg.log_level == AppLogLevel.INFO);
    assert (cfg.anchor_bottom && cfg.anchor_left && !cfg.anchor_top && !cfg.anchor_right);

    cleanup_temp_config (path);
}

private static void test_deprecated_layer_key_still_applies () {
    string path = write_temp_config ("{\"layer\": \"top\", \"log_level\": \"debug\"}");
    Test.expect_message ("hypr-nm.config", LogLevelFlags.LEVEL_WARNING, "*'layer' is deprecated*");
    AppConfig cfg = AppConfig.load (path);
    Test.assert_expected_messages ();

    assert (cfg.layer_shell_layer == LayerShellLayer.TOP);
    assert (cfg.log_level == AppLogLevel.DEBUG);
    cleanup_temp_config (path);
}

private static int main (string[] args) {
    if (args.length != 2) {
        error ("Expected the configuration fixture path as the only argument");
    }
    config_fixture_path = args[1];

    Test.init (ref args);
    Test.add_func ("/config/load-default", test_load_default_config);
    Test.add_func ("/config/missing-file-defaults", test_missing_file_uses_defaults);
    Test.add_func ("/config/malformed-json-fallback", test_malformed_and_non_object_json_fallback);
    Test.add_func ("/config/oversize-rejected", test_oversize_config_rejected);
    Test.add_func ("/config/invalid-values-preserve-defaults", test_invalid_values_and_types_preserve_defaults);
    Test.add_func ("/config/deprecated-layer-alias", test_deprecated_layer_key_still_applies);
    Test.add_func ("/config/xdg-config-dirs-fallback", test_xdg_config_dirs_fallback);
    return Test.run ();
}

private static void test_xdg_config_dirs_fallback () {
    string? prev_home = Environment.get_variable ("XDG_CONFIG_HOME");
    string? prev_dirs = Environment.get_variable ("XDG_CONFIG_DIRS");

    string empty_home = "";
    string sys_root = "";
    string app_dir = "";
    string cfg_path = "";

    try {
        empty_home = DirUtils.make_tmp ("hynm-xdg-home.XXXXXX");
        sys_root = DirUtils.make_tmp ("hynm-xdg-sys.XXXXXX");
        app_dir = Path.build_filename (sys_root, "hypr-network-manager");
        assert (DirUtils.create_with_parents (app_dir, 0700) == 0);
        cfg_path = Path.build_filename (app_dir, "config.json");
        FileUtils.set_contents (cfg_path, "{\"window_width\": 612, \"scan_interval\": 33}");

        Environment.set_variable ("XDG_CONFIG_HOME", empty_home, true);
        Environment.set_variable ("XDG_CONFIG_DIRS", sys_root, true);

        AppConfig cfg = AppConfig.load (null);
        assert (cfg.window_width == 612);
        assert (cfg.scan_interval == 33);
    } catch (FileError e) {
        error ("Unable to create XDG config test dirs: %s", e.message);
    } finally {
        if (prev_home != null) {
            Environment.set_variable ("XDG_CONFIG_HOME", prev_home, true);
        } else {
            Environment.unset_variable ("XDG_CONFIG_HOME");
        }
        if (prev_dirs != null) {
            Environment.set_variable ("XDG_CONFIG_DIRS", prev_dirs, true);
        } else {
            Environment.unset_variable ("XDG_CONFIG_DIRS");
        }
        if (cfg_path != "") {
            FileUtils.remove (cfg_path);
        }
        if (app_dir != "") {
            DirUtils.remove (app_dir);
        }
        if (sys_root != "") {
            DirUtils.remove (sys_root);
        }
        if (empty_home != "") {
            DirUtils.remove (empty_home);
        }
    }
}
