/* SPDX-License-Identifier: GPL-3.0-or-later */

using GLib;
using HyprNetworkManager.Backend;
using HyprNetworkManager.Models;
using HyprNetworkManager.UI.Interfaces;

private class FakeWifiClient : Object,
    IDeviceClient,
    IWifiScanClient,
    IForgetNetworkClient,
    IWifiClient {
    public uint hidden_connect_calls = 0;
    public uint scan_calls = 0;
    public uint refresh_data_calls = 0;
    public string hidden_connect_ssid = "";
    public string hidden_connect_password = "";
    public string hidden_connect_device_path = "";
    public bool delay_connect_wifi = false;
    public bool delay_wifi_enabled_read = false;
    public bool wifi_enabled_read_result = true;
    public int wifi_enabled_read_cancelled = 0;
    public int set_wifi_enabled_calls = 0;
    public bool last_set_wifi_enabled = true;

    public async List<NetworkDevice> get_devices (
        Cancellable? cancellable = null
    ) throws Error {
        return new List<NetworkDevice> ();
    }

    public async bool scan_wifi (Cancellable? cancellable = null) throws Error {
        scan_calls++;
        return true;
    }

    public async bool forget_network (
        string profile_uuid,
        Cancellable? cancellable = null
    ) throws Error {
        return true;
    }

    public async WifiRefreshData get_wifi_refresh_data (
        Cancellable? cancellable = null
    ) throws Error {
        refresh_data_calls++;
        return new WifiRefreshData ({}, {});
    }

    public async NetworkIpSettings get_wifi_network_ip_settings (
        WifiNetwork network,
        Cancellable? cancellable = null
    ) {
        return new NetworkIpSettings ();
    }

    public async bool update_wifi_network_settings (
        WifiNetwork network,
        WifiNetworkUpdateRequest request,
        Cancellable? cancellable = null
    ) throws Error {
        return true;
    }

    public async string? get_wifi_password (
        string connection_uuid,
        Cancellable? cancellable = null,
        out string? read_failure
    ) {
        read_failure = null;
        return null;
    }

    public async bool get_wifi_enabled_dbus (
        Cancellable? cancellable = null
    ) throws Error {
        if (delay_wifi_enabled_read) {
            Idle.add (() => {
                get_wifi_enabled_dbus.callback ();
                return Source.REMOVE;
            });
            yield;
        }
        if (cancellable != null && cancellable.is_cancelled ()) {
            wifi_enabled_read_cancelled++;
            throw new IOError.CANCELLED ("cancelled");
        }
        return wifi_enabled_read_result;
    }

    public async bool set_wifi_enabled (
        bool enabled,
        Cancellable? cancellable = null
    ) throws Error {
        set_wifi_enabled_calls++;
        last_set_wifi_enabled = enabled;
        return true;
    }

    public async bool connect_wifi (
        WifiNetwork network,
        string? password,
        bool autoconnect = true,
        Cancellable? cancellable = null
    ) throws Error {
        if (delay_connect_wifi) {
            Idle.add (() => {
                connect_wifi.callback ();
                return Source.REMOVE;
            });
            yield;
        }
        return true;
    }

    public async bool connect_hidden_wifi (
        string ssid,
        HiddenWifiSecurityMode security_mode,
        string password,
        string device_path,
        Cancellable? cancellable = null
    ) throws Error {
        hidden_connect_calls++;
        hidden_connect_ssid = ssid;
        hidden_connect_password = password;
        hidden_connect_device_path = device_path;
        return true;
    }

    public async bool disconnect_wifi (
        WifiNetwork network,
        Cancellable? cancellable = null
    ) throws Error {
        return true;
    }

    public async bool set_wifi_network_autoconnect (
        WifiNetwork network,
        bool enabled,
        int32 priority = 10,
        Cancellable? cancellable = null
    ) throws Error {
        return true;
    }
}

private class WifiDetailsTestHost : Object, IWindowHost {
    public void show_error (string message) {}
    public void show_wifi_error (string net_key, string message) {}
    public void show_ethernet_error (string iface_name, string message) {}
    public void show_vpn_error (string vpn_name, string message) {}
    public void show_edit_page_error (string message) {}
    public void show_add_page_error (string message) {}
    public void refresh_after_action (bool request_wifi_scan) {}
    public void refresh_all () {}
    public void refresh_switch_states () {}
    public void hide_active_wifi_password_prompt () {}
    public void debug_log (string message) {}
    public void close_window () {}
}

private static WifiNetwork build_candidate (string device_path, bool connected) {
    return new WifiNetwork () {
        ssid = "Example",
        saved_connection_uuid = "00000000-0000-0000-0000-000000000001",
        connected = connected,
        saved = true,
        device_path = device_path,
        ap_path = "/aps/example",
        security = new WifiSecurityCapabilities ()
    };
}

private static void test_connection_state_is_candidate_specific () {
    var state = new NetworkStateContext ();
    var disconnected_candidate = build_candidate ("/devices/wlan1", false);
    var connected_candidate = build_candidate ("/devices/wlan0", true);

    // The logical network is active on wlan0, but wlan1 must still be reported
    // as disconnected when it is the candidate selected in the radio picker.
    state.active_wifi_connections.insert (disconnected_candidate.network_key, true);

    var host = new WifiDetailsTestHost ();
    var controller = new MainWindowWifiDetailsEditController (
        new FakeWifiClient (),
        host,
        state
    );

    assert (!controller.is_connected (disconnected_candidate));
    assert (controller.is_connected (connected_candidate));
    controller.dispose_controller ();
}

private static void test_hidden_connect_uses_selected_radio () {
    var client = new FakeWifiClient ();
    var host = new WifiDetailsTestHost ();
    var controller = new MainWindowWifiController (
        client,
        host,
        new NetworkStateContext ()
    );
    var loop = new MainLoop ();
    uint timeout_id = 0;
    bool timed_out = false;

    controller.hidden_network_connected.connect (() => {
        if (timeout_id != 0) {
            Source.remove (timeout_id);
            timeout_id = 0;
        }
        loop.quit ();
    });
    timeout_id = Timeout.add (1000, () => {
        timeout_id = 0;
        timed_out = true;
        loop.quit ();
        return Source.REMOVE;
    });

    controller.connect_hidden_network (
        " Hidden network ",
        HiddenWifiSecurityMode.WPA_PSK,
        "password",
        "/devices/wlan2"
    );
    loop.run ();

    assert (!timed_out);
    assert (client.hidden_connect_calls == 1);
    assert (client.hidden_connect_ssid == "Hidden network");
    assert (client.hidden_connect_password == "password");
    assert (client.hidden_connect_device_path == "/devices/wlan2");
    controller.dispose_controller ();
}

private static void test_hidden_connect_requires_selected_radio () {
    var client = new FakeWifiClient ();
    var host = new WifiDetailsTestHost ();
    var controller = new MainWindowWifiController (
        client,
        host,
        new NetworkStateContext ()
    );
    string failure = "";

    controller.add_network_failed.connect ((message) => {
        failure = message;
    });
    controller.connect_hidden_network (
        "Hidden network",
        HiddenWifiSecurityMode.WPA_PSK,
        "password",
        ""
    );

    assert (client.hidden_connect_calls == 0);
    assert (failure != "");
    controller.dispose_controller ();
}

private static void test_refresh_progress_is_explicit () {
    var client = new FakeWifiClient ();
    var host = new WifiDetailsTestHost ();
    var controller = new MainWindowWifiController (
        client,
        host,
        new NetworkStateContext ()
    );
    var loop = new MainLoop ();
    uint started = 0;
    uint finished = 0;
    bool wait_for_finished = false;
    bool completed = false;

    controller.refresh_started.connect (() => {
        started++;
    });
    controller.refresh_finished.connect (() => {
        finished++;
        if (wait_for_finished) {
            completed = true;
            loop.quit ();
        }
    });
    controller.networks_loaded.connect (() => {
        if (!wait_for_finished) {
            completed = true;
            loop.quit ();
        }
    });

    bool timed_out = false;
    uint timeout_id = Timeout.add (1000, () => {
        timed_out = true;
        loop.quit ();
        return Source.REMOVE;
    });
    controller.refresh (false, false);
    if (!completed) {
        loop.run ();
    }
    Source.remove (timeout_id);
    assert (!timed_out);
    assert (started == 0);
    assert (finished == 0);
    assert (client.scan_calls == 0);
    assert (client.refresh_data_calls == 1);

    wait_for_finished = true;
    completed = false;
    timeout_id = Timeout.add (1000, () => {
        timed_out = true;
        loop.quit ();
        return Source.REMOVE;
    });
    controller.refresh (true, true);
    if (!completed) {
        loop.run ();
    }
    Source.remove (timeout_id);
    assert (!timed_out);
    assert (started == 1);
    assert (finished == 1);
    assert (client.scan_calls == 1);
    assert (client.refresh_data_calls == 2);
    controller.dispose_controller ();
}

private static void test_stale_connect_epoch_does_not_clear_wifi_errors () {
    var client = new FakeWifiClient ();
    client.delay_connect_wifi = true;
    var host = new WifiDetailsTestHost ();
    var state = new NetworkStateContext ();
    var conn_ctrl = new MainWindowWifiConnectionController (
        host,
        state
    );
    var net = build_candidate ("/devices/wlan0", false);
    var loop = new MainLoop ();

    conn_ctrl.connect_wifi_with_optional_password (
        client,
        net,
        null,
        "secret",
        null,
        true,
        5000,
        false
    );
    // Advance epoch before the connect callback fires and record a new error.
    conn_ctrl.on_page_leave ();
    state.wifi_errors.insert (net.network_key, "Current epoch error");

    uint timeout_id = Timeout.add (500, () => {
        loop.quit ();
        return Source.REMOVE;
    });
    Idle.add (() => {
        Idle.add (() => {
            loop.quit ();
            return Source.REMOVE;
        });
        return Source.REMOVE;
    });
    loop.run ();
    Source.remove (timeout_id);

    assert (state.wifi_errors.lookup (net.network_key) == "Current epoch error");
    conn_ctrl.dispose_controller ();
}

private static void test_wifi_switch_toggle_cancels_inflight_refresh () {
    var client = new FakeWifiClient ();
    client.delay_wifi_enabled_read = true;
    client.wifi_enabled_read_result = true;
    var host = new WifiDetailsTestHost ();
    var controller = new MainWindowWifiController (
        client,
        host,
        new NetworkStateContext ()
    );
    var loop = new MainLoop ();
    int switch_loaded_count = 0;

    controller.wifi_switch_state_loaded.connect ((enabled) => {
        switch_loaded_count++;
    });

    controller.refresh_switch_state ();
    controller.set_wifi_enabled (false);

    uint timeout_id = Timeout.add (500, () => {
        loop.quit ();
        return Source.REMOVE;
    });
    Idle.add (() => {
        Idle.add (() => {
            loop.quit ();
            return Source.REMOVE;
        });
        return Source.REMOVE;
    });
    loop.run ();
    Source.remove (timeout_id);

    assert (client.wifi_enabled_read_cancelled == 1);
    assert (client.set_wifi_enabled_calls == 1);
    assert (!client.last_set_wifi_enabled);
    assert (switch_loaded_count == 0);
    controller.dispose_controller ();
}

public static int main (string[] args) {
    Test.init (ref args);
    Test.add_func (
        "/wifi-details/candidate-specific-connection-state",
        test_connection_state_is_candidate_specific
    );
    Test.add_func (
        "/wifi-hidden-connect/uses-selected-radio",
        test_hidden_connect_uses_selected_radio
    );
    Test.add_func (
        "/wifi-hidden-connect/requires-selected-radio",
        test_hidden_connect_requires_selected_radio
    );
    Test.add_func (
        "/wifi-refresh/progress-is-explicit",
        test_refresh_progress_is_explicit
    );
    Test.add_func (
        "/wifi-connection/stale-epoch-does-not-clear-errors",
        test_stale_connect_epoch_does_not_clear_wifi_errors
    );
    Test.add_func (
        "/wifi-switch/toggle-cancels-inflight-refresh",
        test_wifi_switch_toggle_cancels_inflight_refresh
    );
    return Test.run ();
}
