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
using HyprNetworkManager.Models;

public class HotspotRequest : Object {
    public string ssid;
    public string password;
    public string security;
    public string band;
    public bool is_hidden;
    public int timeout_minutes;
    public string ap_interface;
    public string uplink_interface;
}

public class MainWindowHotspotController : Object {
    private HyprNetworkManager.Backend.IHotspotClient nm;
    private bool is_disposed = false;
    private uint ui_epoch = 1;
    private uint poll_source_id = 0;
    private bool status_in_flight = false;
    private bool status_queued = false;
    private bool polling_active = false;
    private Cancellable? status_cancellable = null;
    private Cancellable? band_cancellable = null;
    private Cancellable? action_cancellable = null;
    private uint band_query_generation = 0;

    public signal void status_loaded (HotspotConfig config);
    public signal void status_load_failed (string message);
    public signal void band_support_loaded (string ap_iface, WifiBandSupport support);
    public signal void band_support_failed (string ap_iface, string message);
    public signal void save_succeeded ();
    public signal void save_failed (string message);
    public signal void enable_succeeded ();
    public signal void enable_failed (string message);
    public signal void disable_succeeded ();
    public signal void disable_failed (string message);

    public MainWindowHotspotController (HyprNetworkManager.Backend.IHotspotClient nm) {
        this.nm = nm;
    }

    private void cancel_request (ref Cancellable? request) {
        if (request != null) {
            request.cancel ();
            request = null;
        }
    }

    private void advance_epoch () {
        ui_epoch++;
        if (ui_epoch == 0) {
            ui_epoch = 1;
        }
    }

    public void start_polling () {
        if (is_disposed) {
            return;
        }
        polling_active = true;
        refresh_status ();
        if (poll_source_id == 0) {
            poll_source_id = GLib.Timeout.add_seconds (
                Timeouts.HOTSPOT_STATUS_POLL_SECONDS,
                () => {
                    if (is_disposed || !polling_active) {
                        poll_source_id = 0;
                        return GLib.Source.REMOVE;
                    }
                    refresh_status ();
                    return GLib.Source.CONTINUE;
                }
            );
        }
    }

    public void stop_polling () {
        polling_active = false;
        advance_epoch ();
        cancel_request (ref status_cancellable);
        cancel_request (ref band_cancellable);
        status_in_flight = false;
        status_queued = false;

        if (poll_source_id != 0) {
            GLib.Source.remove (poll_source_id);
            poll_source_id = 0;
        }
    }

    public void dispose_controller () {
        if (is_disposed) {
            return;
        }
        is_disposed = true;
        stop_polling ();
        cancel_request (ref action_cancellable);
    }

    public void refresh_status () {
        if (is_disposed) {
            return;
        }
        if (status_in_flight) {
            status_queued = true;
            return;
        }

        status_in_flight = true;
        status_queued = false;
        uint epoch = ui_epoch;
        var request = new Cancellable ();
        status_cancellable = request;

        nm.get_hotspot_status.begin (request, (obj, res) => {
            try {
                var config = nm.get_hotspot_status.end (res);
                if (!is_disposed
                    && epoch == ui_epoch
                    && status_cancellable == request
                    && !request.is_cancelled ()) {
                    status_loaded (config);
                }
            } catch (Error e) {
                if (!(e is IOError.CANCELLED)
                    && !is_disposed
                    && epoch == ui_epoch
                    && status_cancellable == request
                    && !request.is_cancelled ()) {
                    status_load_failed (e.message);
                }
            } finally {
                if (status_cancellable == request) {
                    status_cancellable = null;
                    status_in_flight = false;

                    bool rerun = status_queued
                        && !is_disposed
                        && epoch == ui_epoch
                        && !request.is_cancelled ()
                        && polling_active;
                    status_queued = false;
                    if (rerun) {
                        refresh_status ();
                    }
                }
            }
        });
    }

    public void request_band_support (string ap_iface) {
        if (is_disposed) {
            return;
        }
        uint generation = ++band_query_generation;
        uint epoch = ui_epoch;
        cancel_request (ref band_cancellable);
        band_cancellable = new Cancellable ();
        var request = band_cancellable;

        nm.get_wifi_band_support_async.begin (ap_iface, request, (obj, res) => {
            try {
                var support = nm.get_wifi_band_support_async.end (res);
                if (is_disposed
                    || epoch != ui_epoch
                    || generation != band_query_generation
                    || band_cancellable != request) {
                    return;
                }
                band_cancellable = null;
                band_support_loaded (ap_iface, support);
            } catch (Error e) {
                if (band_cancellable == request) {
                    band_cancellable = null;
                }
                if (is_disposed
                    || epoch != ui_epoch
                    || generation != band_query_generation
                    || e is IOError.CANCELLED) {
                    return;
                }
                band_support_failed (ap_iface, e.message);
            }
        });
    }

    public void request_save (HotspotRequest req) {
        if (is_disposed) {
            return;
        }
        string? err = validation_message (req);
        if (err != null) {
            save_failed (err);
            return;
        }

        uint epoch = ui_epoch;
        cancel_request (ref action_cancellable);
        action_cancellable = new Cancellable ();
        var request = action_cancellable;

        nm.create_or_update_hotspot.begin (
            req.ssid,
            req.password,
            req.security,
            req.band,
            req.is_hidden,
            req.timeout_minutes,
            req.ap_interface,
            req.uplink_interface,
            request,
            (obj, res) => {
                try {
                    nm.create_or_update_hotspot.end (res);
                    if (is_disposed || epoch != ui_epoch || action_cancellable != request) {
                        return;
                    }
                    action_cancellable = null;
                    save_succeeded ();
                    refresh_status ();
                } catch (Error e) {
                    if (action_cancellable == request) {
                        action_cancellable = null;
                    }
                    if (is_disposed || epoch != ui_epoch || e is IOError.CANCELLED) {
                        return;
                    }
                    save_failed (_("Failed to save hotspot configuration: %s").printf (e.message));
                    refresh_status ();
                }
            }
        );
    }

    public void request_enable (HotspotRequest req) {
        if (is_disposed) {
            return;
        }
        string? err = validation_message (req);
        if (err != null) {
            enable_failed (err);
            return;
        }

        uint epoch = ui_epoch;
        cancel_request (ref action_cancellable);
        action_cancellable = new Cancellable ();
        var request = action_cancellable;

        nm.enable_hotspot_async.begin (
            req.ssid,
            req.password,
            req.security,
            req.band,
            req.is_hidden,
            req.timeout_minutes,
            req.ap_interface,
            req.uplink_interface,
            request,
            (obj, res) => {
                try {
                    nm.enable_hotspot_async.end (res);
                    if (is_disposed || epoch != ui_epoch || action_cancellable != request) {
                        return;
                    }
                    action_cancellable = null;
                    enable_succeeded ();
                    refresh_status ();
                } catch (Error e) {
                    if (action_cancellable == request) {
                        action_cancellable = null;
                    }
                    if (is_disposed || epoch != ui_epoch || e is IOError.CANCELLED) {
                        return;
                    }
                    enable_failed (_("Failed to enable hotspot: %s").printf (e.message));
                    refresh_status ();
                }
            }
        );
    }

    public void request_disable () {
        if (is_disposed) {
            return;
        }
        uint epoch = ui_epoch;
        cancel_request (ref action_cancellable);
        action_cancellable = new Cancellable ();
        var request = action_cancellable;

        nm.disable_hotspot_async.begin (request, (obj, res) => {
            try {
                nm.disable_hotspot_async.end (res);
                if (is_disposed || epoch != ui_epoch || action_cancellable != request) {
                    return;
                }
                action_cancellable = null;
                disable_succeeded ();
                refresh_status ();
            } catch (Error e) {
                if (action_cancellable == request) {
                    action_cancellable = null;
                }
                if (is_disposed || epoch != ui_epoch || e is IOError.CANCELLED) {
                    return;
                }
                disable_failed (_("Failed to disable hotspot: %s").printf (e.message));
                refresh_status ();
            }
        });
    }

    public string[] get_wifi_interfaces () {
        return nm.get_wifi_interfaces ();
    }

    public string[] get_all_interfaces () {
        return nm.get_all_interfaces ();
    }

    public bool has_create_ap () {
        return nm.has_create_ap ();
    }

    public HotspotRequest build_request (
        string ssid,
        string password,
        uint security_index,
        string band_token,
        bool is_hidden,
        uint timeout_index,
        string ap_token,
        string uplink_token
    ) {
        return new HotspotRequest () {
            ssid = ssid,
            password = password,
            security = security_for_index (security_index),
            band = band_token,
            is_hidden = is_hidden,
            timeout_minutes = timeout_for_index (timeout_index),
            ap_interface = ap_token,
            uplink_interface = uplink_token
        };
    }

    public static string security_for_index (uint index) {
        if (index == HotspotSecurityIndex.SAE) return WifiKeyMgmt.SAE;
        if (index == HotspotSecurityIndex.NONE) return WifiKeyMgmt.NONE;
        return WifiKeyMgmt.WPA_PSK;
    }

    public static int timeout_for_index (uint index) {
        if (index == HotspotTimeoutIndex.FIVE_MINUTES) {
            return HotspotTimeout.FIVE_MINUTES;
        }
        if (index == HotspotTimeoutIndex.TEN_MINUTES) {
            return HotspotTimeout.TEN_MINUTES;
        }
        if (index == HotspotTimeoutIndex.THIRTY_MINUTES) {
            return HotspotTimeout.THIRTY_MINUTES;
        }
        if (index == HotspotTimeoutIndex.SIXTY_MINUTES) {
            return HotspotTimeout.SIXTY_MINUTES;
        }
        return HotspotTimeout.DISABLED;
    }

    public bool is_valid (HotspotRequest req) {
        return validation_message (req) == null;
    }

    public string? validation_message (HotspotRequest req) {
        if (req.ssid == "") {
            return _("SSID cannot be empty");
        }
        if (req.ssid.length > HotspotCredential.SSID_MAX_BYTES) {
            return _("SSID cannot exceed %d bytes").printf (
                HotspotCredential.SSID_MAX_BYTES
            );
        }
        if (req.security != WifiKeyMgmt.NONE) {
            bool is_raw_wpa_psk = req.security == WifiKeyMgmt.WPA_PSK
                && req.password.length == HotspotCredential.WPA_PSK_HEX_BYTES;
            if (is_raw_wpa_psk && !is_hex_string (req.password)) {
                return _("A 64-character WPA-PSK must contain only hexadecimal digits");
            }
            if (!is_raw_wpa_psk
                && req.password.length < HotspotCredential.PASSPHRASE_MIN_BYTES) {
                return _("Password must be at least %d characters").printf (
                    HotspotCredential.PASSPHRASE_MIN_BYTES
                );
            }
            if (!is_raw_wpa_psk
                && req.password.length > HotspotCredential.PASSPHRASE_MAX_BYTES) {
                return _("Password cannot exceed %d characters").printf (
                    HotspotCredential.PASSPHRASE_MAX_BYTES
                );
            }
            for (int i = 0; i < req.password.length; i++) {
                char c = req.password[i];
                if (c < HotspotCredential.PRINTABLE_ASCII_MIN
                    || c > HotspotCredential.PRINTABLE_ASCII_MAX) {
                    return _("Password contains invalid characters");
                }
            }
        }
        if (!nm.has_create_ap ()
            && req.ap_interface != NetworkInterface.AUTO
            && req.ap_interface != ""
            && req.uplink_interface != NetworkInterface.AUTO
            && req.uplink_interface != NetworkInterface.NONE
            && req.uplink_interface != ""
            && req.ap_interface == req.uplink_interface) {
            return _("AP and uplink interfaces cannot be the same");
        }
        return null;
    }

    private static bool is_hex_string (string value) {
        for (int i = 0; i < value.length; i++) {
            char c = value[i];
            if (!((c >= '0' && c <= '9')
                || (c >= 'a' && c <= 'f')
                || (c >= 'A' && c <= 'F'))) {
                return false;
            }
        }
        return true;
    }

    public async HotspotConfig get_status (Cancellable? cancellable = null) throws Error {
        return yield nm.get_hotspot_status (cancellable);
    }

    public async WifiBandSupport get_band_support (string ap_iface) throws Error {
        return yield nm.get_wifi_band_support_async (ap_iface);
    }

    public async void save_configuration (HotspotRequest req) throws Error {
        yield nm.create_or_update_hotspot (
            req.ssid,
            req.password,
            req.security,
            req.band,
            req.is_hidden,
            req.timeout_minutes,
            req.ap_interface,
            req.uplink_interface);
    }

    public async bool enable_hotspot (HotspotRequest req) throws Error {
        if (!is_valid (req)) {
            throw new IOError.INVALID_ARGUMENT (validation_message (req));
        }
        yield nm.enable_hotspot_async (
            req.ssid,
            req.password,
            req.security,
            req.band,
            req.is_hidden,
            req.timeout_minutes,
            req.ap_interface,
            req.uplink_interface);
        return true;
    }

    public async bool disable_hotspot () throws Error {
        return yield nm.disable_hotspot_async ();
    }
}
