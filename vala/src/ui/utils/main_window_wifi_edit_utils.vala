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
using Gtk;

namespace MainWindowWifiEditUtils {
    public string get_selected_ipv4_method (HyprNetworkManager.UI.Widgets.TrackedDropDown dropdown) {
        switch (dropdown.get_selected ()) {
        case Constants.IpMethodIndex.MANUAL:
            return "manual";
        case Constants.IpMethodIndex.DISABLED:
            return "disabled";
        case Constants.IpMethodIndex.AUTO:
        default:
            return "auto";
        }
    }

    public string get_selected_ipv6_method (HyprNetworkManager.UI.Widgets.TrackedDropDown dropdown) {
        switch (dropdown.get_selected ()) {
        case Constants.IpMethodIndex.MANUAL:
            return "manual";
        case Constants.IpMethodIndex.DISABLED:
            return "disabled";
        case Constants.IpMethodIndex.IGNORE:
            return "ignore";
        case Constants.IpMethodIndex.AUTO:
        default:
            return "auto";
        }
    }

}
