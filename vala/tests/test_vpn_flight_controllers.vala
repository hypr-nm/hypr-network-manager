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
using HyprNetworkManager.Backend;
using HyprNetworkManager.Models;
using HyprNetworkManager.UI.Interfaces;

private class ControllerTestHost : Object, IWindowHost {
    public string last_error = "";
    public string last_vpn_error_name = "";
    public string last_vpn_error_msg = "";
    public int refresh_after_action_calls = 0;

    public void show_error (string message) {
        last_error = message;
    }

    public void show_wifi_error (string net_key, string message) {}
    public void show_ethernet_error (string iface_name, string message) {}

    public void show_vpn_error (string vpn_name, string message) {
        last_vpn_error_name = vpn_name;
        last_vpn_error_msg = message;
    }

    public void show_edit_page_error (string message) {}
    public void show_add_page_error (string message) {}
    public void refresh_all () {}

    public void refresh_after_action (bool request_wifi_scan) {
        refresh_after_action_calls++;
    }

    public void refresh_switch_states () {}
    public void hide_active_wifi_password_prompt () {}
    public void debug_log (string message) {}
    public void close_window () {}
}

private class FakeVpnClient : Object, IVpnClient {
    public int list_calls = 0;
    public int list_cancelled = 0;
    public int toggle_calls = 0;
    public int toggle_cancelled = 0;
    public int toggle_succeeded = 0;
    public int details_cancelled = 0;
    public int update_calls = 0;
    public bool last_preserve_existing_secrets = false;
    public bool delay_ops = true;

    private async void yield_twice () {
        Idle.add (() => {
            Idle.add (() => {
                yield_twice.callback ();
                return Source.REMOVE;
            });
            return Source.REMOVE;
        });
        yield;
    }

    public async List<VpnConnection> get_vpn_connections (
        Cancellable? cancellable = null
    ) throws Error {
        list_calls++;
        if (delay_ops) {
            yield yield_twice ();
        }
        if (cancellable != null && cancellable.is_cancelled ()) {
            list_cancelled++;
            throw new IOError.CANCELLED ("cancelled");
        }
        return new List<VpnConnection> ();
    }

    public async VpnProfileDetails get_vpn_details (
        string id,
        Cancellable? cancellable = null
    ) throws Error {
        if (delay_ops) {
            yield yield_twice ();
        }
        if (cancellable != null && cancellable.is_cancelled ()) {
            details_cancelled++;
            throw new IOError.CANCELLED ("cancelled");
        }
        return new VpnProfileDetails ();
    }

    public async bool connect_vpn (
        string name,
        Cancellable? cancellable = null
    ) throws Error {
        toggle_calls++;
        if (delay_ops) {
            yield yield_twice ();
        }
        if (cancellable != null && cancellable.is_cancelled ()) {
            toggle_cancelled++;
            throw new IOError.CANCELLED ("cancelled");
        }
        toggle_succeeded++;
        return true;
    }

    public async bool disconnect_vpn (
        string name,
        Cancellable? cancellable = null
    ) throws Error {
        toggle_calls++;
        if (delay_ops) {
            yield yield_twice ();
        }
        if (cancellable != null && cancellable.is_cancelled ()) {
            toggle_cancelled++;
            throw new IOError.CANCELLED ("cancelled");
        }
        toggle_succeeded++;
        return true;
    }

    public async bool update_vpn_settings (
        string id,
        VpnUpdateRequest request,
        Cancellable? cancellable = null
    ) throws Error {
        update_calls++;
        last_preserve_existing_secrets = request.preserve_existing_secrets;
        if (delay_ops) {
            yield yield_twice ();
        }
        if (cancellable != null && cancellable.is_cancelled ()) {
            throw new IOError.CANCELLED ("cancelled");
        }
        return true;
    }

    public async bool delete_vpn (
        string id,
        Cancellable? cancellable = null
    ) throws Error {
        return true;
    }

    public async bool create_vpn (
        VpnUpdateRequest request,
        Cancellable? cancellable = null
    ) throws Error {
        return true;
    }
}

private class FakeFlightModeClient : Object, IRadioStateClient {
    public int get_calls = 0;
    public int get_cancelled = 0;
    public int set_calls = 0;
    public int set_cancelled = 0;
    public bool networking_enabled = true;
    public bool last_set_networking_enabled = true;
    public bool delay_get = false;
    public bool delay_set = false;
    public bool fail_set = false;

    public async bool get_networking_enabled_dbus (
        Cancellable? cancellable = null
    ) throws Error {
        get_calls++;
        if (delay_get) {
            Idle.add (() => {
                get_networking_enabled_dbus.callback ();
                return Source.REMOVE;
            });
            yield;
        }
        if (cancellable != null && cancellable.is_cancelled ()) {
            get_cancelled++;
            throw new IOError.CANCELLED ("cancelled");
        }
        return networking_enabled;
    }

    public async bool set_networking_enabled (
        bool enabled,
        Cancellable? cancellable = null
    ) throws Error {
        set_calls++;
        last_set_networking_enabled = enabled;
        if (delay_set) {
            Idle.add (() => {
                set_networking_enabled.callback ();
                return Source.REMOVE;
            });
            yield;
        }
        if (cancellable != null && cancellable.is_cancelled ()) {
            set_cancelled++;
            throw new IOError.CANCELLED ("cancelled");
        }
        if (fail_set) {
            throw new IOError.FAILED ("simulated flight mode error");
        }
        networking_enabled = enabled;
        return true;
    }
}

private static void drain_loop (uint ms = 50) {
    var loop = new MainLoop ();
    Timeout.add (ms, () => {
        loop.quit ();
        return Source.REMOVE;
    });
    loop.run ();
}

private static VpnConnection make_vpn (string id, bool connected = false) {
    return new VpnConnection () {
        name = id,
        uuid = id,
        vpn_type = "wireguard",
        state = connected ? "activated" : "disconnected"
    };
}

private static void test_vpn_lanes_do_not_cancel_each_other () {
    var client = new FakeVpnClient ();
    var host = new ControllerTestHost ();
    var state = new NetworkStateContext ();
    var ctrl = new MainWindowVpnController (client, host, state);

    int loaded_count = 0;
    ctrl.connections_loaded.connect ((conns) => { loaded_count++; });

    // Launch two different VPN toggles plus a forced refresh concurrently.
    ctrl.toggle_list_connection (make_vpn ("vpn-a", false));
    ctrl.toggle_list_connection (make_vpn ("vpn-b", false));
    ctrl.refresh (true);

    drain_loop ();

    assert (client.toggle_calls == 2);
    assert (client.toggle_cancelled == 0);
    assert (client.toggle_succeeded == 2);
    assert (host.refresh_after_action_calls == 2);
    assert (loaded_count == 1);
    ctrl.dispose_controller ();
}

private static void test_vpn_same_connection_toggle_supersedes_only_itself () {
    var client = new FakeVpnClient ();
    var host = new ControllerTestHost ();
    var state = new NetworkStateContext ();
    var ctrl = new MainWindowVpnController (client, host, state);

    ctrl.toggle_list_connection (make_vpn ("vpn-a", false));
    ctrl.toggle_list_connection (make_vpn ("vpn-b", false));
    // Second toggle on vpn-a should cancel only vpn-a's earlier toggle, not vpn-b.
    ctrl.toggle_list_connection (make_vpn ("vpn-a", true));

    drain_loop ();

    assert (client.toggle_calls == 3);
    assert (client.toggle_cancelled == 1);
    assert (client.toggle_succeeded == 2);
    ctrl.dispose_controller ();
}

private static void test_vpn_apply_edit_preserves_secrets_flag_and_dispose_cancels () {
    var client = new FakeVpnClient ();
    client.delay_ops = false;
    var host = new ControllerTestHost ();
    var state = new NetworkStateContext ();
    var ctrl = new MainWindowVpnController (client, host, state);
    var vpn_a = make_vpn ("vpn-a");

    int edit_ok = 0;
    ctrl.update_succeeded.connect ((conn, close_after) => { edit_ok++; });

    var req = new WireGuardVpnUpdateRequest ();
    req.interface_name = "wg0";
    req.preserve_existing_secrets = true;
    ctrl.apply_edit (vpn_a, req, false);
    drain_loop ();

    assert (client.update_calls == 1);
    assert (client.last_preserve_existing_secrets);
    assert (edit_ok == 1);

    // Verify dispose_controller cancels all in-flight lanes cleanly.
    client.delay_ops = true;
    ctrl.refresh (true);
    ctrl.load_details (vpn_a);
    ctrl.toggle_list_connection (make_vpn ("vpn-b"));
    ctrl.dispose_controller ();
    drain_loop ();

    assert (client.list_cancelled == 1);
    assert (client.details_cancelled == 1);
    assert (client.toggle_cancelled == 1);
}

private static void test_flight_mode_toggle_during_refresh_is_not_dropped () {
    var client = new FakeFlightModeClient ();
    client.delay_get = true;
    client.networking_enabled = true;
    var host = new ControllerTestHost ();
    var ctrl = new MainWindowFlightModeController (client, host);

    bool last_state = false;
    int state_changes = 0;
    ctrl.flight_mode_state_changed.connect ((enabled) => {
        last_state = enabled;
        state_changes++;
    });

    // Start async refresh (would return flight_mode=false), then click toggle ON.
    ctrl.refresh_flight_mode_state ();
    ctrl.request_flight_mode_toggle (false);

    drain_loop ();

    assert (client.get_cancelled == 1);
    assert (client.set_calls == 1);
    assert (!client.last_set_networking_enabled);
    assert (state_changes == 1);
    assert (last_state == true);
    ctrl.dispose_controller ();
}

private static void test_flight_mode_duplicate_toggle_and_failure_recovery () {
    var client = new FakeFlightModeClient ();
    client.delay_set = true;
    var host = new ControllerTestHost ();
    var ctrl = new MainWindowFlightModeController (client, host);

    // Second toggle while first is in flight is ignored.
    ctrl.request_flight_mode_toggle (false);
    ctrl.request_flight_mode_toggle (false);
    drain_loop ();
    assert (client.set_calls == 1);

    // Failure shows toast and leaves controller unlocked for subsequent toggles.
    client.delay_set = false;
    client.fail_set = true;
    ctrl.request_flight_mode_toggle (true);
    drain_loop ();
    assert (host.last_error != "");

    client.fail_set = false;
    ctrl.request_flight_mode_toggle (true);
    drain_loop ();
    assert (client.set_calls == 3);

    // Dispose during the toggle's initial read cancels before set_networking_enabled runs.
    int sets_before = client.set_calls;
    client.delay_get = true;
    client.delay_set = true;
    ctrl.request_flight_mode_toggle (false);
    ctrl.dispose_controller ();
    drain_loop ();
    assert (client.get_cancelled == 1);
    assert (client.set_calls == sets_before);

    // Dispose once set_networking_enabled is in flight cancels the set call itself.
    var ctrl2 = new MainWindowFlightModeController (client, host);
    client.delay_get = false;
    client.delay_set = true;
    ctrl2.request_flight_mode_toggle (false);
    Idle.add (() => {
        ctrl2.dispose_controller ();
        return Source.REMOVE;
    });
    drain_loop ();
    assert (client.set_cancelled == 1);
}

public static int main (string[] args) {
    Test.init (ref args);
    Test.add_func (
        "/vpn-controller/independent-lanes-do-not-cancel",
        test_vpn_lanes_do_not_cancel_each_other
    );
    Test.add_func (
        "/vpn-controller/same-connection-supersedes-only-itself",
        test_vpn_same_connection_toggle_supersedes_only_itself
    );
    Test.add_func (
        "/vpn-controller/edit-preserve-secrets-and-dispose",
        test_vpn_apply_edit_preserves_secrets_flag_and_dispose_cancels
    );
    Test.add_func (
        "/flight-mode-controller/toggle-during-refresh-not-dropped",
        test_flight_mode_toggle_during_refresh_is_not_dropped
    );
    Test.add_func (
        "/flight-mode-controller/duplicate-toggle-and-failure-recovery",
        test_flight_mode_duplicate_toggle_and_failure_recovery
    );
    return Test.run ();
}
