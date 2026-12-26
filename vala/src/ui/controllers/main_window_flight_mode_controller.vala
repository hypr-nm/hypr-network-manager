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
using HyprNetworkManager.UI.Interfaces;

public class MainWindowFlightModeController : Object {
    private bool is_disposed = false;
    private uint ui_epoch = 1;
    private uint refresh_epoch = 1;
    private bool toggle_in_flight = false;
    private Cancellable? refresh_cancellable = null;
    private Cancellable? toggle_cancellable = null;
    private HyprNetworkManager.Backend.IRadioStateClient nm;
    private unowned IWindowHost host;

    public signal void flight_mode_state_changed (bool is_flight_mode);

    public MainWindowFlightModeController (
        HyprNetworkManager.Backend.IRadioStateClient nm,
        IWindowHost host
    ) {
        this.nm = nm;
        this.host = host;
    }

    public void on_page_leave () {
        invalidate_ui_state ();
    }

    public void dispose_controller () {
        if (is_disposed) {
            return;
        }
        is_disposed = true;
        invalidate_ui_state ();
    }

    private uint capture_ui_epoch () {
        return ui_epoch;
    }

    private bool is_ui_epoch_valid (uint epoch) {
        return !is_disposed && epoch == ui_epoch;
    }

    private void cancel_request (ref Cancellable? request) {
        if (request != null) {
            request.cancel ();
            request = null;
        }
    }

    private uint advance_refresh_epoch () {
        refresh_epoch++;
        if (refresh_epoch == 0) {
            refresh_epoch = 1;
        }
        return refresh_epoch;
    }

    private void invalidate_ui_state () {
        ui_epoch++;
        if (ui_epoch == 0) {
            ui_epoch = 1;
        }
        advance_refresh_epoch ();
        cancel_request (ref refresh_cancellable);
        cancel_request (ref toggle_cancellable);
        toggle_in_flight = false;
    }

    public void refresh_flight_mode_state () {
        if (is_disposed || toggle_in_flight) {
            return;
        }
        uint epoch = capture_ui_epoch ();
        uint cur_refresh_epoch = advance_refresh_epoch ();
        cancel_request (ref refresh_cancellable);
        refresh_cancellable = new Cancellable ();
        var request = refresh_cancellable;

        nm.get_networking_enabled_dbus.begin (request, (obj, res) => {
            try {
                bool net_enabled = nm.get_networking_enabled_dbus.end (res);
                if (is_ui_epoch_valid (epoch)
                    && refresh_epoch == cur_refresh_epoch
                    && refresh_cancellable == request) {
                    refresh_cancellable = null;
                    // Flight mode is active if networking is disabled
                    flight_mode_state_changed (!net_enabled);
                }
            } catch (Error e) {
                if (refresh_cancellable == request) {
                    refresh_cancellable = null;
                }
                if (is_ui_epoch_valid (epoch)
                    && refresh_epoch == cur_refresh_epoch
                    && !(e is IOError.CANCELLED)) {
                    host.debug_log ("Could not read NetworkingEnabled: " + e.message);
                }
            }
        });
    }

    public void request_flight_mode_toggle (bool current_flight_mode_active) {
        if (is_disposed || toggle_in_flight) {
            return;
        }

        uint epoch = capture_ui_epoch ();
        // Cancel any pending state refresh so user clicks are never dropped
        // and stale reads cannot overwrite the pending toggle.
        advance_refresh_epoch ();
        cancel_request (ref refresh_cancellable);
        cancel_request (ref toggle_cancellable);
        toggle_cancellable = new Cancellable ();
        var request = toggle_cancellable;
        toggle_in_flight = true;

        nm.get_networking_enabled_dbus.begin (request, (obj, res) => {
            bool current_net_enabled = !current_flight_mode_active;
            try {
                current_net_enabled = nm.get_networking_enabled_dbus.end (res);
            } catch (IOError.CANCELLED e) {
                if (toggle_cancellable == request) {
                    toggle_cancellable = null;
                    toggle_in_flight = false;
                }
                return;
            } catch (Error e) {
                host.debug_log ("Flight mode toggle: failed to fetch current state: " + e.message);
            }

            if (!is_ui_epoch_valid (epoch) || toggle_cancellable != request) {
                if (toggle_cancellable == request) {
                    toggle_cancellable = null;
                    toggle_in_flight = false;
                }
                return;
            }

            bool target_net_enabled = !current_net_enabled;

            nm.set_networking_enabled.begin (target_net_enabled, request, (obj2, res2) => {
                try {
                    nm.set_networking_enabled.end (res2);
                    if (!is_ui_epoch_valid (epoch) || toggle_cancellable != request) {
                        return;
                    }
                    toggle_cancellable = null;
                    toggle_in_flight = false;

                    flight_mode_state_changed (!target_net_enabled);
                    host.refresh_after_action (target_net_enabled);
                } catch (Error e) {
                    if (toggle_cancellable == request) {
                        toggle_cancellable = null;
                        toggle_in_flight = false;
                    }
                    if (is_ui_epoch_valid (epoch) && !(e is IOError.CANCELLED)) {
                        host.show_error (_("Could not toggle flight mode: %s").printf (e.message));
                        host.refresh_switch_states ();
                    }
                }
            });
        });
    }
}
