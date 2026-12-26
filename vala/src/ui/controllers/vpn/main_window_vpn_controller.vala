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

public class MainWindowVpnController : Object {
    private HyprNetworkManager.Backend.IVpnClient nm;
    private unowned HyprNetworkManager.UI.Interfaces.IWindowHost host;
    private HyprNetworkManager.Models.NetworkStateContext state_context;
    private bool is_disposed = false;
    private uint ui_epoch = 1;
    private uint page_epoch = 1;
    private Cancellable? refresh_cancellable = null;
    private Cancellable? details_cancellable = null;
    private Cancellable? edit_cancellable = null;
    private HashTable<string, Cancellable> active_actions;
    private bool refresh_shows_progress = false;

    public signal void refresh_started ();
    public signal void refresh_finished ();
    public signal void connections_loaded (VpnConnection[] connections);
    public signal void details_loaded (
        VpnConnection connection,
        VpnProfileDetails details
    );
    public signal void edit_details_loaded (
        VpnConnection connection,
        VpnProfileDetails details
    );
    public signal void update_succeeded (
        VpnConnection connection,
        bool close_after_apply
    );
    public signal void setup_succeeded ();
    public signal void toggle_succeeded (VpnConnection connection);
    public signal void delete_succeeded (VpnConnection connection);
    public signal void edit_failed (string message);
    public signal void setup_failed (string message);

    public MainWindowVpnController (
        HyprNetworkManager.Backend.IVpnClient nm,
        HyprNetworkManager.UI.Interfaces.IWindowHost host,
        HyprNetworkManager.Models.NetworkStateContext state_context
    ) {
        this.host = host;
        this.nm = nm;
        this.state_context = state_context;
        this.active_actions = new HashTable<string, Cancellable> (str_hash, str_equal);
    }

    private void cancel_request (ref Cancellable? request) {
        if (request != null) {
            request.cancel ();
            request = null;
        }
    }

    private void cancel_all_actions () {
        var iter = HashTableIter<string, Cancellable> (active_actions);
        unowned string key;
        unowned Cancellable cancellable;
        while (iter.next (out key, out cancellable)) {
            cancellable.cancel ();
        }
        active_actions.remove_all ();
    }

    private Cancellable begin_connection_action (string id) {
        var existing = active_actions.lookup (id);
        if (existing != null) {
            existing.cancel ();
        }
        var cancellable = new Cancellable ();
        active_actions.insert (id, cancellable);
        return cancellable;
    }

    private bool is_connection_action_current (
        uint epoch,
        string id,
        Cancellable cancellable
    ) {
        return !is_disposed
            && epoch == ui_epoch
            && active_actions.lookup (id) == cancellable
            && !cancellable.is_cancelled ();
    }

    private void finish_connection_action (string id, Cancellable cancellable) {
        if (active_actions.lookup (id) == cancellable) {
            active_actions.remove (id);
        }
    }

    private void advance_page_epoch () {
        page_epoch++;
        if (page_epoch == 0) {
            page_epoch = 1;
        }
    }

    private void advance_ui_epoch () {
        ui_epoch++;
        if (ui_epoch == 0) {
            ui_epoch = 1;
        }
    }

    private void finish_refresh_progress () {
        if (!refresh_shows_progress) {
            return;
        }
        refresh_shows_progress = false;
        refresh_finished ();
    }

    private string connection_id (VpnConnection connection) {
        return connection.uuid != "" ? connection.uuid : connection.name;
    }

    public void load_details (VpnConnection connection) {
        if (is_disposed) {
            return;
        }
        cancel_request (ref details_cancellable);
        details_cancellable = new Cancellable ();
        var cancellable = details_cancellable;
        uint epoch = page_epoch;

        nm.get_vpn_details.begin (connection_id (connection), cancellable, (obj, res) => {
            try {
                var details = nm.get_vpn_details.end (res);
                if (is_disposed || epoch != page_epoch || details_cancellable != cancellable) {
                    return;
                }
                details_cancellable = null;
                details_loaded (connection, details);
            } catch (Error e) {
                if (details_cancellable == cancellable) {
                    details_cancellable = null;
                }
                if (is_disposed || epoch != page_epoch || e is IOError.CANCELLED) {
                    return;
                }
                log_error ("vpn-controller", "Failed to fetch VPN details: " + e.message);
            }
        });
    }

    public void load_edit_details (VpnConnection connection) {
        if (is_disposed) {
            return;
        }
        cancel_request (ref details_cancellable);
        details_cancellable = new Cancellable ();
        var cancellable = details_cancellable;
        uint epoch = page_epoch;

        nm.get_vpn_details.begin (connection_id (connection), cancellable, (obj, res) => {
            try {
                var details = nm.get_vpn_details.end (res);
                if (is_disposed || epoch != page_epoch || details_cancellable != cancellable) {
                    return;
                }
                details_cancellable = null;
                edit_details_loaded (connection, details);
            } catch (Error e) {
                if (details_cancellable == cancellable) {
                    details_cancellable = null;
                }
                if (is_disposed || epoch != page_epoch || e is IOError.CANCELLED) {
                    return;
                }
                log_error ("vpn-controller", "Failed to fetch VPN details for edit: " + e.message);
            }
        });
    }

    public void apply_edit (
        VpnConnection connection,
        VpnUpdateRequest request,
        bool close_after_apply
    ) {
        if (is_disposed) {
            return;
        }
        request.name = connection.name;

        cancel_request (ref edit_cancellable);
        edit_cancellable = new Cancellable ();
        var cancellable = edit_cancellable;
        uint epoch = page_epoch;

        nm.update_vpn_settings.begin (connection_id (connection), request, cancellable, (obj, res) => {
            try {
                nm.update_vpn_settings.end (res);
                if (is_disposed || epoch != page_epoch || edit_cancellable != cancellable) {
                    return;
                }
                edit_cancellable = null;
                update_succeeded (connection, close_after_apply);
            } catch (Error e) {
                if (edit_cancellable == cancellable) {
                    edit_cancellable = null;
                }
                if (is_disposed || epoch != page_epoch || e is IOError.CANCELLED) {
                    return;
                }
                edit_failed (_("Apply failed: %s").printf (e.message));
            }
        });
    }

    public void apply_setup (VpnUpdateRequest request) {
        if (is_disposed) {
            return;
        }
        cancel_request (ref edit_cancellable);
        edit_cancellable = new Cancellable ();
        var cancellable = edit_cancellable;
        uint epoch = page_epoch;

        nm.create_vpn.begin (request, cancellable, (obj, res) => {
            try {
                nm.create_vpn.end (res);
                if (is_disposed || epoch != page_epoch || edit_cancellable != cancellable) {
                    return;
                }
                edit_cancellable = null;
                setup_succeeded ();
            } catch (Error e) {
                if (edit_cancellable == cancellable) {
                    edit_cancellable = null;
                }
                if (is_disposed || epoch != page_epoch || e is IOError.CANCELLED) {
                    return;
                }
                setup_failed (_("Setup failed: %s").printf (e.message));
            }
        });
    }

    public void toggle_vpn_connection (VpnConnection connection) {
        if (is_disposed) {
            return;
        }
        string id = connection_id (connection);
        uint epoch = ui_epoch;
        var cancellable = begin_connection_action (id);

        if (connection.is_connected) {
            nm.disconnect_vpn.begin (id, cancellable, (obj, res) => {
                try {
                    nm.disconnect_vpn.end (res);
                    if (!is_connection_action_current (epoch, id, cancellable)) {
                        return;
                    }
                    finish_connection_action (id, cancellable);
                    toggle_succeeded (connection);
                } catch (Error e) {
                    bool current = is_connection_action_current (epoch, id, cancellable);
                    finish_connection_action (id, cancellable);
                    if (!current || e is IOError.CANCELLED) {
                        return;
                    }
                    host.show_vpn_error (
                        connection.name,
                        _("VPN disconnect failed: %s").printf (e.message)
                    );
                }
            });
            return;
        }

        nm.connect_vpn.begin (id, cancellable, (obj, res) => {
            try {
                nm.connect_vpn.end (res);
                if (!is_connection_action_current (epoch, id, cancellable)) {
                    return;
                }
                finish_connection_action (id, cancellable);
                toggle_succeeded (connection);
            } catch (Error e) {
                bool current = is_connection_action_current (epoch, id, cancellable);
                finish_connection_action (id, cancellable);
                if (!current || e is IOError.CANCELLED) {
                    return;
                }
                host.show_vpn_error (
                    connection.name,
                    _("VPN connect failed: %s").printf (e.message)
                );
            }
        });
    }

    public void toggle_list_connection (VpnConnection connection) {
        if (is_disposed) {
            return;
        }
        state_context.clear_vpn_error (connection.name);
        string id = connection_id (connection);
        uint epoch = ui_epoch;
        var cancellable = begin_connection_action (id);

        if (connection.is_connected) {
            nm.disconnect_vpn.begin (id, cancellable, (obj, res) => {
                try {
                    nm.disconnect_vpn.end (res);
                    if (!is_connection_action_current (epoch, id, cancellable)) {
                        return;
                    }
                    finish_connection_action (id, cancellable);
                    host.refresh_after_action (false);
                } catch (Error e) {
                    bool current = is_connection_action_current (epoch, id, cancellable);
                    finish_connection_action (id, cancellable);
                    if (!current || e is IOError.CANCELLED) {
                        return;
                    }
                    host.show_vpn_error (
                        connection.name,
                        _("VPN disconnect failed: %s").printf (e.message)
                    );
                }
            });
            return;
        }

        nm.connect_vpn.begin (id, cancellable, (obj, res) => {
            try {
                nm.connect_vpn.end (res);
                if (!is_connection_action_current (epoch, id, cancellable)) {
                    return;
                }
                finish_connection_action (id, cancellable);
                host.refresh_after_action (false);
            } catch (Error e) {
                bool current = is_connection_action_current (epoch, id, cancellable);
                finish_connection_action (id, cancellable);
                if (!current || e is IOError.CANCELLED) {
                    return;
                }
                host.show_vpn_error (
                    connection.name,
                    _("VPN connect failed: %s").printf (e.message)
                );
            }
        });
    }

    public void delete_vpn (VpnConnection connection) {
        if (is_disposed) {
            return;
        }
        string id = connection_id (connection);
        uint epoch = ui_epoch;
        var cancellable = begin_connection_action (id);

        nm.delete_vpn.begin (id, cancellable, (obj, res) => {
            try {
                nm.delete_vpn.end (res);
                if (!is_connection_action_current (epoch, id, cancellable)) {
                    return;
                }
                finish_connection_action (id, cancellable);
                delete_succeeded (connection);
            } catch (Error e) {
                bool current = is_connection_action_current (epoch, id, cancellable);
                finish_connection_action (id, cancellable);
                if (!current || e is IOError.CANCELLED) {
                    return;
                }
                host.show_vpn_error (
                    connection.name,
                    _("VPN delete failed: %s").printf (e.message)
                );
            }
        });
    }

    public void on_page_leave () {
        advance_page_epoch ();
        cancel_request (ref details_cancellable);
        cancel_request (ref edit_cancellable);
    }

    public void dispose_controller () {
        if (is_disposed) {
            return;
        }
        is_disposed = true;
        advance_ui_epoch ();
        advance_page_epoch ();
        finish_refresh_progress ();
        cancel_request (ref refresh_cancellable);
        cancel_request (ref details_cancellable);
        cancel_request (ref edit_cancellable);
        cancel_all_actions ();
    }

    public void refresh (bool show_progress = true) {
        if (is_disposed) {
            return;
        }
        if (!show_progress && refresh_cancellable != null) {
            return;
        }
        finish_refresh_progress ();
        cancel_request (ref refresh_cancellable);
        refresh_cancellable = new Cancellable ();
        var cancellable = refresh_cancellable;
        uint epoch = ui_epoch;

        refresh_shows_progress = show_progress;
        if (show_progress) {
            refresh_started ();
        }

        nm.get_vpn_connections.begin (cancellable, (obj, res) => {
            try {
                var connections = nm.get_vpn_connections.end (res);
                if (is_disposed || epoch != ui_epoch || refresh_cancellable != cancellable) {
                    return;
                }
                refresh_cancellable = null;

                var result = new VpnConnection[connections.length ()];
                int index = 0;
                foreach (var connection in connections) {
                    result[index++] = connection;
                }
                connections_loaded (result);
                finish_refresh_progress ();
            } catch (Error e) {
                if (refresh_cancellable == cancellable) {
                    refresh_cancellable = null;
                }
                if (is_disposed || epoch != ui_epoch || e is IOError.CANCELLED) {
                    return;
                }
                finish_refresh_progress ();
                host.show_vpn_error ("all", _("VPN refresh failed: %s").printf (e.message));
            }
        });
    }
}
