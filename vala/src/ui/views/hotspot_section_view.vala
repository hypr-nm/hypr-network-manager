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

// SPDX-License-Identifier: GPL-3.0-or-later
using Constants;
using GLib;
using Gtk;
using HyprNetworkManager.Models;
using HyprNetworkManager.UI.Interfaces;
using HyprNetworkManager.UI.Widgets;

namespace HyprNetworkManager.UI.Views {
    public class HotspotSectionView : Object {
        public signal void back ();

        public Gtk.Widget widget { get; private set; }

        private MainWindowHotspotController controller;
        private unowned IUiHost window_host;

        private Gtk.Switch toggle_switch;
        private Gtk.Entry ssid_entry;
        private Gtk.Entry password_entry;
        private HyprNetworkManager.UI.Widgets.TrackedDropDown security_dropdown;
        private HyprNetworkManager.UI.Widgets.TrackedDropDown band_dropdown;
        private HyprNetworkManager.UI.Widgets.TrackedDropDown timeout_dropdown;
        private HyprNetworkManager.UI.Widgets.TrackedDropDown ap_interface_dropdown;
        private HyprNetworkManager.UI.Widgets.TrackedDropDown uplink_interface_dropdown;
        private Gtk.StringList ap_model;
        private Gtk.StringList uplink_model;
        private Gtk.StringList band_model;
        private Gtk.CheckButton hidden_check;
        private Gtk.Button save_button;
        private Gtk.Box qr_container;
        private Gtk.Revealer qr_revealer;
        private Gtk.ScrolledWindow scroll;

        private bool is_updating = false;
        private bool is_dirty = false;
        private uint scroll_tick_id = 0;
        private bool updating_interface_models = false;

        public HotspotSectionView (MainWindowHotspotController controller, IUiHost host) {
            this.controller = controller;
            this.window_host = host;

            var box = new Gtk.Box (Gtk.Orientation.VERTICAL, MainWindowUiMetrics.SPACING_ROW);
            box.add_css_class (MainWindowCssClasses.PAGE);
            box.add_css_class (MainWindowCssClasses.PAGE_SHELL_INSET);
            box.add_css_class (MainWindowCssClasses.PAGE_NETWORK_DETAILS);

            // Header
            var header_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, MainWindowUiMetrics.SPACING_HEADER);
            header_box.add_css_class (MainWindowCssClasses.DETAILS_NAV_ROW);

            var back_btn = MainWindowHelpers.build_back_button ();
            back_btn.clicked.connect (() => {
                this.back ();
            });
            header_box.append (back_btn);

            var title_label = new Gtk.Label (_("Wi-Fi Hotspot"));
            title_label.halign = Gtk.Align.START;
            title_label.add_css_class (MainWindowCssClasses.SECTION_TITLE);

            toggle_switch = new Gtk.Switch ();
            toggle_switch.valign = Gtk.Align.CENTER;
            toggle_switch.add_css_class (MainWindowCssClasses.SWITCH);

            header_box.append (title_label);
            title_label.hexpand = true;
            header_box.append (toggle_switch);
            box.append (header_box);

            // Content Form
            var form_box = new Gtk.Box (Gtk.Orientation.VERTICAL, MainWindowUiMetrics.SPACING_HEADER);
            form_box.add_css_class (MainWindowCssClasses.EDIT_NETWORK_FORM);
            form_box.add_css_class (MainWindowCssClasses.EDIT_FORM);
            form_box.add_css_class (MainWindowCssClasses.DETAILS_SCROLL_BODY_INSET);

            // --- ROW 0 (Interfaces) ---
            var row0_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, MainWindowUiMetrics.SPACING_SECTION);
            row0_box.homogeneous = true;
            row0_box.hexpand = true;

            // AP Interface col
            var ap_col = new Gtk.Box (Gtk.Orientation.VERTICAL, MainWindowUiMetrics.SPACING_COMPACT);
            var ap_label = new Gtk.Label (_("Wi-Fi Interface"));
            ap_label.add_css_class (MainWindowCssClasses.EDIT_FIELD_LABEL);
            ap_label.add_css_class (MainWindowCssClasses.FORM_LABEL);
            ap_label.xalign = 0;

            this.ap_model = new Gtk.StringList (new string[] { _("Auto") });
            foreach (var iface in controller.get_wifi_interfaces ()) {
                this.ap_model.append (iface);
            }
            ap_interface_dropdown = window_host.create_tracked_dropdown (this.ap_model);
            ap_interface_dropdown.hexpand = true;
            ap_interface_dropdown.add_css_class (MainWindowCssClasses.EDIT_DROPDOWN);
            ap_interface_dropdown.add_css_class (MainWindowCssClasses.EDIT_FIELD_CONTROL);
            ap_col.append (ap_label);
            ap_col.append (ap_interface_dropdown);

            row0_box.append (ap_col);

            // Timeout col
            var timeout_col = new Gtk.Box (Gtk.Orientation.VERTICAL, MainWindowUiMetrics.SPACING_COMPACT);
            var timeout_label = new Gtk.Label (_("Turn off if inactive for"));
            timeout_label.add_css_class (MainWindowCssClasses.EDIT_FIELD_LABEL);
            timeout_label.add_css_class (MainWindowCssClasses.FORM_LABEL);
            timeout_label.xalign = 0;

            var timeout_model = new Gtk.StringList (new string[] {
                _("Never"),
                _("%d minutes").printf (HotspotTimeout.FIVE_MINUTES),
                _("%d minutes").printf (HotspotTimeout.TEN_MINUTES),
                _("%d minutes").printf (HotspotTimeout.THIRTY_MINUTES),
                _("%d hour").printf (HotspotTimeout.SIXTY_MINUTES / 60)
            });
            timeout_dropdown = window_host.create_tracked_dropdown (timeout_model);
            timeout_dropdown.hexpand = true;
            timeout_dropdown.add_css_class (MainWindowCssClasses.EDIT_DROPDOWN);
            timeout_dropdown.add_css_class (MainWindowCssClasses.EDIT_FIELD_CONTROL);
            timeout_col.append (timeout_label);
            timeout_col.append (timeout_dropdown);

            if (controller.has_create_ap ()) {
                // Uplink Interface col
                var uplink_col = new Gtk.Box (Gtk.Orientation.VERTICAL, MainWindowUiMetrics.SPACING_COMPACT);
                var uplink_label = new Gtk.Label (_("Share Internet From"));
                uplink_label.add_css_class (MainWindowCssClasses.EDIT_FIELD_LABEL);
                uplink_label.add_css_class (MainWindowCssClasses.FORM_LABEL);
                uplink_label.xalign = 0;

                this.uplink_model = new Gtk.StringList (new string[] { _("Auto"), _("None") });
                foreach (var iface in controller.get_all_interfaces ()) {
                    this.uplink_model.append (iface);
                }
                uplink_interface_dropdown = window_host.create_tracked_dropdown (this.uplink_model);
                uplink_interface_dropdown.hexpand = true;
                uplink_interface_dropdown.add_css_class (MainWindowCssClasses.EDIT_DROPDOWN);
                uplink_interface_dropdown.add_css_class (MainWindowCssClasses.EDIT_FIELD_CONTROL);
                uplink_col.append (uplink_label);
                uplink_col.append (uplink_interface_dropdown);
                row0_box.append (uplink_col);
            } else {
                row0_box.append (timeout_col);
            }

            form_box.append (row0_box);

            // --- ROW 1 ---
            var row1_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, MainWindowUiMetrics.SPACING_SECTION);
            row1_box.homogeneous = true;
            row1_box.hexpand = true;

            // SSID col
            var ssid_col = new Gtk.Box (Gtk.Orientation.VERTICAL, MainWindowUiMetrics.SPACING_COMPACT);
            var ssid_label = new Gtk.Label (_("Network Name (SSID)"));
            ssid_label.add_css_class (MainWindowCssClasses.EDIT_FIELD_LABEL);
            ssid_label.add_css_class (MainWindowCssClasses.FORM_LABEL);
            ssid_label.xalign = 0;
            ssid_entry = new Gtk.Entry ();
            ssid_entry.hexpand = true;
            ssid_entry.add_css_class (MainWindowCssClasses.EDIT_FIELD_ENTRY);
            ssid_entry.add_css_class (MainWindowCssClasses.INPUT);
            ssid_entry.add_css_class (MainWindowCssClasses.EDIT_FIELD_CONTROL);
            ssid_col.append (ssid_label);
            ssid_col.append (ssid_entry);

            // Hidden col
            var hidden_col = new Gtk.Box (Gtk.Orientation.VERTICAL, MainWindowUiMetrics.SPACING_COMPACT);

            hidden_check = new Gtk.CheckButton.with_label (_("Hidden Network"));
            hidden_check.add_css_class (MainWindowCssClasses.CHECKBOX);
            hidden_check.add_css_class (MainWindowCssClasses.FORM_LABEL);
            hidden_check.valign = Gtk.Align.CENTER;
            hidden_check.vexpand = false;

            hidden_col.append (hidden_check);
            ssid_col.append (hidden_col);

            row1_box.append (ssid_col);

            // Password col
            var password_col = new Gtk.Box (Gtk.Orientation.VERTICAL, MainWindowUiMetrics.SPACING_COMPACT);
            password_col.valign = Gtk.Align.START;
            var password_label = new Gtk.Label (_("Password"));
            password_label.add_css_class (MainWindowCssClasses.EDIT_FIELD_LABEL);
            password_label.add_css_class (MainWindowCssClasses.FORM_LABEL);
            password_label.xalign = 0;
            password_entry = new Gtk.Entry ();
            password_entry.hexpand = true;
            password_entry.add_css_class (MainWindowCssClasses.EDIT_PASSWORD_ENTRY);
            password_entry.add_css_class (MainWindowCssClasses.INPUT);
            password_entry.add_css_class (MainWindowCssClasses.EDIT_FIELD_ENTRY);
            password_entry.add_css_class (MainWindowCssClasses.EDIT_FIELD_CONTROL);
            password_entry.add_css_class (MainWindowCssClasses.PASSWORD_ENTRY);
            password_entry.visibility = false;
            password_entry.set_input_purpose (Gtk.InputPurpose.PASSWORD);
            password_entry.set_placeholder_text (
                _("Min %d chars").printf (HotspotCredential.PASSPHRASE_MIN_BYTES)
            );
            password_entry.set_icon_activatable (Gtk.EntryIconPosition.SECONDARY, true);
            password_entry.set_icon_sensitive (Gtk.EntryIconPosition.SECONDARY, true);
            MainWindowHelpers.sync_password_visibility_icon (password_entry);

            password_entry.icon_press.connect ((pos) => {
                if (pos == Gtk.EntryIconPosition.SECONDARY) {
                    password_entry.visibility = !password_entry.visibility;
                    MainWindowHelpers.sync_password_visibility_icon (password_entry);
                }
            });

            password_col.append (password_label);
            password_col.append (password_entry);

            row1_box.append (password_col);
            form_box.append (row1_box);

            // --- ROW 2 ---
            var row2_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, MainWindowUiMetrics.SPACING_SECTION);
            row2_box.homogeneous = true;
            row2_box.hexpand = true;

            // Security Mode col
            var security_col = new Gtk.Box (Gtk.Orientation.VERTICAL, MainWindowUiMetrics.SPACING_COMPACT);
            var security_label = new Gtk.Label (_("Security"));
            security_label.add_css_class (MainWindowCssClasses.EDIT_FIELD_LABEL);
            security_label.add_css_class (MainWindowCssClasses.FORM_LABEL);
            security_label.xalign = 0;

            var sec_model = new Gtk.StringList (new string[] {
                _("WPA3 Personal"),
                _("WPA2/WPA3 Personal"),
                _("Open")
            });
            security_dropdown = window_host.create_tracked_dropdown (sec_model);
            security_dropdown.hexpand = true;
            security_dropdown.add_css_class (MainWindowCssClasses.EDIT_DROPDOWN);
            security_dropdown.add_css_class (MainWindowCssClasses.EDIT_FIELD_CONTROL);
            security_col.append (security_label);
            security_col.append (security_dropdown);

            row2_box.append (security_col);

            // Band col
            var band_col = new Gtk.Box (Gtk.Orientation.VERTICAL, MainWindowUiMetrics.SPACING_COMPACT);
            var band_label = new Gtk.Label (_("Band"));
            band_label.add_css_class (MainWindowCssClasses.EDIT_FIELD_LABEL);
            band_label.add_css_class (MainWindowCssClasses.FORM_LABEL);
            band_label.xalign = 0;

            this.band_model = new Gtk.StringList (new string[] { _("Auto") });
            band_dropdown = window_host.create_tracked_dropdown (this.band_model);
            rebuild_band_options (get_ap_interface_token ());
            band_dropdown.hexpand = true;
            band_dropdown.add_css_class (MainWindowCssClasses.EDIT_DROPDOWN);
            band_dropdown.add_css_class (MainWindowCssClasses.EDIT_FIELD_CONTROL);
            band_col.append (band_label);
            band_col.append (band_dropdown);

            row2_box.append (band_col);
            form_box.append (row2_box);

            if (controller.has_create_ap ()) {
                // --- ROW 3 ---
                var row3_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, MainWindowUiMetrics.SPACING_SECTION);
                row3_box.homogeneous = true;
                row3_box.hexpand = true;

                row3_box.append (timeout_col);

                var placeholder = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
                row3_box.append (placeholder);

                form_box.append (row3_box);
            }

            // Save Button
            var action_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, MainWindowUiMetrics.SPACING_HEADER);
            action_box.add_css_class (MainWindowCssClasses.EDIT_WIFI_ACTIONS);
            action_box.add_css_class (MainWindowCssClasses.EDIT_ACTIONS);

            save_button = new Gtk.Button.with_label (_("Save Configuration"));
            save_button.add_css_class (MainWindowCssClasses.BUTTON);
            save_button.add_css_class (MainWindowCssClasses.EDIT_APPLY_BUTTON);
            save_button.add_css_class (MainWindowCssClasses.SUGGESTED_ACTION);
            save_button.halign = Gtk.Align.END;
            action_box.append (save_button);
            form_box.append (action_box);

            this.scroll = new Gtk.ScrolledWindow ();
            this.scroll.set_policy (Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC);
            this.scroll.add_css_class (MainWindowCssClasses.SCROLL);
            this.scroll.set_vexpand (true);

            var scroll_content = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            scroll_content.append (form_box);

            // QR Code section
            qr_revealer = new Gtk.Revealer ();
            qr_revealer.set_transition_type (Gtk.RevealerTransitionType.SLIDE_DOWN);
            qr_revealer.set_transition_duration (MainWindowUiMetrics.TRANSITION_REVEALER_MS);

            qr_container = new Gtk.Box (Gtk.Orientation.VERTICAL, MainWindowUiMetrics.SPACING_COMPACT);
            qr_container.halign = Gtk.Align.CENTER;
            qr_container.margin_top = MainWindowUiMetrics.SPACING_LARGE;
            qr_revealer.set_child (qr_container);

            scroll_content.append (qr_revealer);
            this.scroll.set_child (scroll_content);

            box.append (this.scroll);

            this.widget = box;

            setup_signals ();
            perform_refresh ();
        }

        private void update_qr_code (HotspotConfig config) {
            // Clear existing
            var child = qr_container.get_first_child ();
            while (child != null) {
                var next = child.get_next_sibling ();
                qr_container.remove (child);
                child = next;
            }

            if ((!config.is_active && !config.is_starting)
                || config.ssid == "") {
                qr_revealer.set_reveal_child (false);
                return;
            }

            string qr_text;
            if (config.is_starting) {
                // Placeholder grid so the animation can render before the
                // hotspot is verified, without exposing real credentials.
                qr_text = WifiQrBuilder.starting_placeholder ();
            } else {
                bool is_open = config.security == WifiKeyMgmt.NONE;
                qr_text = WifiQrBuilder.build (config.ssid, config.password, !is_open, config.is_hidden);
            }

            var qr_widget = new HyprNetworkManager.UI.Widgets.QrCodeWidget (qr_text);
            qr_widget.set_size_request (MainWindowUiMetrics.QR_CODE_SIZE, MainWindowUiMetrics.QR_CODE_SIZE);
            qr_widget.halign = Gtk.Align.CENTER;
            qr_widget.valign = Gtk.Align.CENTER;
            qr_widget.is_loading = config.is_starting;

            var qr_code_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            qr_code_box.halign = Gtk.Align.CENTER;
            qr_code_box.valign = Gtk.Align.CENTER;
            qr_code_box.add_css_class (MainWindowCssClasses.QR_SHARE_CODE_BOX);
            qr_code_box.margin_bottom = MainWindowUiMetrics.SPACING_COMPACT;
            qr_code_box.append (qr_widget);

            qr_container.append (qr_code_box);

            if (!config.is_starting) {
                var pass_text = config.password != "" ? config.password : _("None");

                var info_label = new Gtk.Label ("");
                info_label.set_markup (
                    "<b>" + GLib.Markup.escape_text (config.ssid) + "</b> • "
                    + _("Password") + ": " + GLib.Markup.escape_text (pass_text)
                );
                info_label.selectable = true;
                info_label.wrap = true;
                info_label.wrap_mode = Pango.WrapMode.CHAR;
                info_label.max_width_chars = 35;
                info_label.justify = Gtk.Justification.CENTER;
                info_label.add_css_class (MainWindowCssClasses.FORM_LABEL);

                qr_container.append (info_label);

                string connected_text = _("Connected Users: %d").printf (config.connected_clients);
                var connected_label = new Gtk.Label (connected_text);
                connected_label.add_css_class (MainWindowCssClasses.SUB_LABEL);
                qr_container.append (connected_label);
            }

            bool was_revealed = qr_revealer.get_reveal_child ();
            qr_revealer.set_reveal_child (true);

            if (!was_revealed) {
                smooth_scroll_to_bottom ();
            }
        }

        private void smooth_scroll_to_bottom () {
            if (scroll_tick_id != 0) {
                this.scroll.remove_tick_callback (scroll_tick_id);
                scroll_tick_id = 0;
            }

            var adj = this.scroll.get_vadjustment ();

            scroll_tick_id = this.scroll.add_tick_callback ((w, clock) => {
                double target = adj.upper - adj.page_size;
                if (target < 0) target = 0;

                double current = adj.value;

                bool is_revealing = qr_revealer.child_revealed != qr_revealer.reveal_child;

                if (!is_revealing && GLib.Math.fabs (target - current) < 1.0) {
                    adj.set_value (target);
                    scroll_tick_id = 0;
                    return false;
                }

                double new_val = current + (target - current) * 0.15;
                if (!is_revealing && GLib.Math.fabs (target - new_val) < 0.5) {
                    new_val = target;
                }

                adj.set_value (new_val);
                return true;
            });
        }

        private void setup_signals () {
            this.widget.map.connect (() => {
                refresh_interface_models ();
                controller.start_polling ();
            });

            this.widget.unmap.connect (() => {
                controller.stop_polling ();
                if (scroll_tick_id != 0) {
                    this.scroll.remove_tick_callback (scroll_tick_id);
                    scroll_tick_id = 0;
                }
            });

            controller.status_loaded.connect (apply_hotspot_status);
            controller.status_load_failed.connect ((message) => {
                log_warn ("hotspot-ui", "Failed to fetch hotspot status: " + message);
                is_updating = false;
                // A toggle transition locks the switch until this refresh.
                // If status lookup fails after the transition succeeded,
                // restore controls from the last known switch state rather
                // than leaving the switch permanently insensitive.
                update_sensitivity (toggle_switch.active);
            });
            controller.band_support_loaded.connect ((ap_iface, support) => {
                if (ap_iface != get_ap_interface_token ()) {
                    log_debug (
                        "hotspot-ui",
                        "band_support_loaded: ignoring stale result for '%s'".printf (ap_iface)
                    );
                    return;
                }
                apply_band_options (support.supports_2ghz, support.supports_5ghz);
            });
            controller.band_support_failed.connect ((ap_iface, message) => {
                log_warn ("hotspot-ui", "rebuild_band_options: band query failed: " + message);
            });
            controller.save_succeeded.connect (() => {
                is_dirty = false;
            });
            controller.save_failed.connect ((message) => {
                window_host.show_error (message);
                validate_inputs ();
            });
            controller.enable_succeeded.connect (() => {
                is_dirty = false;
            });
            controller.enable_failed.connect ((message) => {
                window_host.show_error (message);
                is_updating = true;
                toggle_switch.active = false;
                is_updating = false;
                update_sensitivity (false);
            });
            controller.disable_failed.connect ((message) => {
                window_host.show_error (message);
                is_updating = true;
                toggle_switch.active = true;
                is_updating = false;
                update_sensitivity (true);
            });

            save_button.clicked.connect (() => {
                save_button.sensitive = false;
                controller.request_save (build_current_request ());
            });

            toggle_switch.notify["active"].connect (on_toggle_switch_changed);

            ssid_entry.changed.connect (validate_inputs);
            password_entry.changed.connect (validate_inputs);
            security_dropdown.notify_selected.connect (() => {
                bool is_open = security_dropdown.get_selected ()
                    == HotspotSecurityIndex.NONE;
                password_entry.set_sensitive (!is_open && !toggle_switch.active);
                validate_inputs ();
            });
            band_dropdown.notify_selected.connect (validate_inputs);
            hidden_check.toggled.connect (validate_inputs);
            timeout_dropdown.notify_selected.connect (validate_inputs);
            if (ap_interface_dropdown != null) {
                ap_interface_dropdown.notify_selected.connect (validate_inputs);
                ap_interface_dropdown.notify_selected.connect (() => {
                    if (updating_interface_models) {
                        return;
                    }
                    string tok = get_ap_interface_token ();
                    log_debug ("hotspot-ui",
                        "ap_interface notify_selected: token='%s' -> rebuilding band".printf (tok));
                    rebuild_band_options (tok);
                });
            }
            if (uplink_interface_dropdown != null) uplink_interface_dropdown.notify_selected.connect (validate_inputs);
        }

        // Map the selected AP-interface dropdown row to a locale-independent
        // token ("Auto" for the synthetic first row, otherwise the raw kernel
        // interface name) so the backend never has to match translated labels.
        private string get_ap_interface_token () {
            if (ap_interface_dropdown == null || this.ap_model == null) {
                return "";
            }
            uint idx = ap_interface_dropdown.get_selected ();
            if (idx >= this.ap_model.get_n_items ()) {
                return NetworkInterface.AUTO;
            }
            if (idx == Constants.DropdownIndex.AUTO) {
                return NetworkInterface.AUTO;
            }
            return this.ap_model.get_string (idx);
        }

        private uint ap_interface_index_for_token (string token) {
            if (token == "" || token == NetworkInterface.AUTO) {
                return Constants.DropdownIndex.AUTO;
            }
            for (uint i = DropdownIndex.FIRST_AP_INTERFACE;
                 i < this.ap_model.get_n_items ();
                 i++) {
                if (this.ap_model.get_string (i) == token) {
                    return i;
                }
            }
            return Constants.DropdownIndex.AUTO;
        }

        private void rebuild_band_options (string ap_iface) {
            if (this.band_model == null || band_dropdown == null) {
                return;
            }
            controller.request_band_support (ap_iface);
        }

        private void apply_band_options (bool supports_2ghz, bool supports_5ghz) {
            string previous_token = band_value_token ();
            bool was_updating = is_updating;
            is_updating = true;

            while (this.band_model.get_n_items () > 0) {
                this.band_model.remove (0);
            }
            this.band_model.append (_("Auto"));
            if (supports_2ghz) {
                this.band_model.append ("2.4 GHz");
            }
            if (supports_5ghz) {
                this.band_model.append ("5 GHz");
            }

            band_dropdown.set_selected (band_index_for_value (previous_token));
            is_updating = was_updating;
        }

        private string band_value_token () {
            if (band_dropdown == null || this.band_model == null) {
                return "";
            }
            uint idx = band_dropdown.get_selected ();
            if (idx >= this.band_model.get_n_items ()) {
                return "";
            }
            return token_to_band_value (this.band_model.get_string (idx));
        }

        private static string token_to_band_value (string label) {
            if (label == "2.4 GHz") {
                return WifiBand.BAND_2GHZ;
            }
            if (label == "5 GHz") {
                return WifiBand.BAND_5GHZ;
            }
            return "";
        }

        private uint band_index_for_value (string band_value) {
            if (this.band_model == null) {
                return 0;
            }
            for (uint i = 0; i < this.band_model.get_n_items (); i++) {
                if (token_to_band_value (this.band_model.get_string (i)) == band_value) {
                    return i;
                }
            }
            return 0;
        }

        // Map the selected uplink dropdown row to a locale-independent token
        // ("Auto" / "None" for the synthetic rows, otherwise the raw interface
        // name). Indices are fixed: 0 = Auto, 1 = None, 2+ = interfaces.
        private string get_uplink_token () {
            if (uplink_interface_dropdown == null || this.uplink_model == null) {
                return "";
            }
            uint idx = uplink_interface_dropdown.get_selected ();
            if (idx >= this.uplink_model.get_n_items ()) {
                return NetworkInterface.AUTO;
            }
            if (idx == Constants.DropdownIndex.AUTO) {
                return NetworkInterface.AUTO;
            }
            if (idx == Constants.DropdownIndex.NONE) {
                return NetworkInterface.NONE;
            }
            return this.uplink_model.get_string (idx);
        }

        private uint uplink_index_for_token (string token) {
            if (token == "" || token == NetworkInterface.AUTO) {
                return Constants.DropdownIndex.AUTO;
            }
            if (token == NetworkInterface.NONE) {
                return Constants.DropdownIndex.NONE;
            }
            for (uint i = DropdownIndex.FIRST_UPLINK_INTERFACE;
                 i < this.uplink_model.get_n_items ();
                 i++) {
                if (this.uplink_model.get_string (i) == token) {
                    return i;
                }
            }
            return Constants.DropdownIndex.AUTO;
        }

        private bool string_model_matches (Gtk.StringList model, string[] expected) {
            if (model.get_n_items () != expected.length) {
                return false;
            }
            for (uint i = 0; i < expected.length; i++) {
                if (model.get_string (i) != expected[i]) {
                    return false;
                }
            }
            return true;
        }

        private void refresh_interface_models () {
            string previous_ap_token = get_ap_interface_token ();
            string previous_uplink_token = get_uplink_token ();

            string[] ap_items = { _("Auto") };
            foreach (string iface in controller.get_wifi_interfaces ()) {
                ap_items += iface;
            }

            string[] uplink_items = { _("Auto"), _("None") };
            if (this.uplink_model != null) {
                foreach (string iface in controller.get_all_interfaces ()) {
                    uplink_items += iface;
                }
            }

            bool ap_changed = !string_model_matches (this.ap_model, ap_items);
            bool uplink_changed = this.uplink_model != null
                && !string_model_matches (this.uplink_model, uplink_items);
            if (!ap_changed && !uplink_changed) {
                return;
            }

            bool was_updating = is_updating;
            bool was_dirty = is_dirty;
            is_updating = true;
            updating_interface_models = true;

            if (ap_changed) {
                this.ap_model.splice (0, this.ap_model.get_n_items (), ap_items);
                ap_interface_dropdown.set_selected (
                    ap_interface_index_for_token (previous_ap_token)
                );
            }
            if (uplink_changed) {
                this.uplink_model.splice (0, this.uplink_model.get_n_items (), uplink_items);
                uplink_interface_dropdown.set_selected (
                    uplink_index_for_token (previous_uplink_token)
                );
            }

            updating_interface_models = false;
            is_updating = was_updating;
            is_dirty = was_dirty;

            if (ap_changed) {
                rebuild_band_options (get_ap_interface_token ());
            }
            if (!was_updating) {
                validate_inputs ();
                is_dirty = was_dirty;
            }
        }

        private HotspotRequest build_current_request () {
            return controller.build_request (
                ssid_entry.get_text ().strip (),
                password_entry.get_text (),
                security_dropdown.get_selected (),
                band_value_token (),
                hidden_check.active,
                timeout_dropdown.get_selected (),
                get_ap_interface_token (),
                get_uplink_token ());
        }

        private void validate_inputs () {
            if (is_updating) {
                return;
            }

            if (toggle_switch.active) {
                return;
            }

            is_dirty = true;

            bool valid = controller.is_valid (build_current_request ());
            save_button.sensitive = valid;
            toggle_switch.sensitive = valid;
        }

        private void on_toggle_switch_changed () {
            if (is_updating) return;

            // Lock all inputs while the state is transitioning
            update_sensitivity (true);
            toggle_switch.sensitive = false;

            if (toggle_switch.active) {
                controller.request_enable (build_current_request ());
            } else {
                controller.request_disable ();
            }
        }

        private void update_sensitivity (bool is_active) {
            ssid_entry.sensitive = !is_active;

            bool is_open = security_dropdown.get_selected ()
                == HotspotSecurityIndex.NONE;
            password_entry.sensitive = !is_active && !is_open;

            security_dropdown.sensitive = !is_active;
            band_dropdown.sensitive = !is_active;
            hidden_check.sensitive = !is_active;
            timeout_dropdown.sensitive = !is_active;
            if (ap_interface_dropdown != null) ap_interface_dropdown.sensitive = !is_active;
            if (uplink_interface_dropdown != null) uplink_interface_dropdown.sensitive = !is_active;

            if (is_active) {
                save_button.sensitive = false;
                toggle_switch.sensitive = true;
            } else {
                validate_inputs ();
            }
        }

        public void perform_refresh () {
            // NM.Client's device collection is live. Synchronize these models on
            // every visible-page/status refresh so hot-plugged interfaces appear
            // without restarting, while avoiding model churn when unchanged.
            refresh_interface_models ();
            controller.refresh_status ();
        }

        private void apply_hotspot_status (HotspotConfig config) {
            refresh_interface_models ();
            is_updating = true;

            if (!is_dirty) {
                if (config.ssid != "") {
                    ssid_entry.set_text (config.ssid);
                }
                if (config.password != "") {
                    password_entry.set_text (config.password);
                }

                if (config.security == WifiKeyMgmt.SAE) {
                    security_dropdown.set_selected (HotspotSecurityIndex.SAE);
                } else if (config.security == WifiKeyMgmt.NONE) {
                    security_dropdown.set_selected (HotspotSecurityIndex.NONE);
                } else {
                    security_dropdown.set_selected (HotspotSecurityIndex.WPA_PSK);
                }

                if (config.band == WifiBand.BAND_2GHZ || config.band == WifiBand.BAND_5GHZ) {
                    band_dropdown.set_selected (band_index_for_value (config.band));
                } else {
                    band_dropdown.set_selected (0);
                }

                hidden_check.active = config.is_hidden;

                if (config.timeout == HotspotTimeout.FIVE_MINUTES) {
                    timeout_dropdown.set_selected (HotspotTimeoutIndex.FIVE_MINUTES);
                } else if (config.timeout == HotspotTimeout.TEN_MINUTES) {
                    timeout_dropdown.set_selected (HotspotTimeoutIndex.TEN_MINUTES);
                } else if (config.timeout == HotspotTimeout.THIRTY_MINUTES) {
                    timeout_dropdown.set_selected (HotspotTimeoutIndex.THIRTY_MINUTES);
                } else if (config.timeout == HotspotTimeout.SIXTY_MINUTES) {
                    timeout_dropdown.set_selected (HotspotTimeoutIndex.SIXTY_MINUTES);
                } else {
                    timeout_dropdown.set_selected (HotspotTimeoutIndex.DISABLED);
                }

                if (ap_interface_dropdown != null && this.ap_model != null) {
                    // "Auto" / "" maps to the synthetic first row; any other
                    // stored value is a raw interface name matched from 1+.
                    ap_interface_dropdown.set_selected (
                        ap_interface_index_for_token (config.ap_interface)
                    );
                }

                if (uplink_interface_dropdown != null && this.uplink_model != null) {
                    // Fixed semantics: 0 = Auto, 1 = None, 2+ = interfaces.
                    uplink_interface_dropdown.set_selected (
                        uplink_index_for_token (config.uplink_interface)
                    );
                }
            }

            bool active_or_starting = config.is_active || config.is_starting;
            toggle_switch.active = active_or_starting;
            is_updating = false;

            update_sensitivity (active_or_starting);
            if (config.is_starting) {
                toggle_switch.sensitive = false;
            }

            update_qr_code (config);
        }
    }
}
