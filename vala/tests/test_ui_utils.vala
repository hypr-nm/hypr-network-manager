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

private static void test_ipv4_validation () {
    string err;

    // Valid manual IPv4 with trimmed DNS CSV
    var valid = MainWindowIpValidation.validate (
        MainWindowIpValidation.Family.IPV4,
        "manual",
        "192.168.1.50",
        "24",
        "192.168.1.1",
        false,
        " 1.1.1.1 , , 8.8.8.8 ",
        out err
    );
    assert (valid != null);
    assert (err == "");
    assert (valid.prefix == 24);
    assert (!valid.gateway_auto);
    assert (!valid.dns_auto);
    assert (valid.dns_servers.length == 2);
    assert (valid.dns_servers[0] == "1.1.1.1");
    assert (valid.dns_servers[1] == "8.8.8.8");

    // Prefix bounds
    assert (MainWindowIpValidation.validate (
        MainWindowIpValidation.Family.IPV4, "auto", "", "33", "", true, "", out err
    ) == null);
    assert (err != "");
    assert (MainWindowIpValidation.validate (
        MainWindowIpValidation.Family.IPV4, "auto", "", "-1", "", true, "", out err
    ) == null);
    assert (MainWindowIpValidation.validate (
        MainWindowIpValidation.Family.IPV4, "auto", "", "abc", "", true, "", out err
    ) == null);

    // Manual IPv4 required fields
    assert (MainWindowIpValidation.validate (
        MainWindowIpValidation.Family.IPV4, "manual", "", "24", "192.168.1.1", true, "", out err
    ) == null);
    assert (MainWindowIpValidation.validate (
        MainWindowIpValidation.Family.IPV4, "manual", "192.168.1.50", "0", "192.168.1.1", true, "", out err
    ) == null);
    assert (MainWindowIpValidation.validate (
        MainWindowIpValidation.Family.IPV4, "manual", "192.168.1.50", "24", "", true, "", out err
    ) == null);

    // Manual DNS requires at least one entry
    assert (MainWindowIpValidation.validate (
        MainWindowIpValidation.Family.IPV4, "auto", "", "", "", false, " , , ", out err
    ) == null);

    // Disabled IPv4 forces dns_auto = true even if caller passed false with empty DNS
    var disabled = MainWindowIpValidation.validate (
        MainWindowIpValidation.Family.IPV4, "disabled", "", "", "", false, "", out err
    );
    assert (disabled != null);
    assert (disabled.dns_auto);
    assert (disabled.gateway_auto);
}

private static void test_ipv6_validation () {
    string err;

    var valid = MainWindowIpValidation.validate (
        MainWindowIpValidation.Family.IPV6,
        "manual",
        "2001:db8::10",
        "64",
        "2001:db8::1",
        false,
        "2606:4700:4700::1111",
        out err
    );
    assert (valid != null);
    assert (valid.prefix == 64);
    assert (!valid.dns_auto);
    assert (valid.dns_servers.length == 1);

    // Prefix max 128
    assert (MainWindowIpValidation.validate (
        MainWindowIpValidation.Family.IPV6, "auto", "", "128", "", true, "", out err
    ) != null);
    assert (MainWindowIpValidation.validate (
        MainWindowIpValidation.Family.IPV6, "auto", "", "129", "", true, "", out err
    ) == null);

    // Disabled and ignore force dns_auto = true
    var ignored = MainWindowIpValidation.validate (
        MainWindowIpValidation.Family.IPV6, "ignore", "", "", "", false, "", out err
    );
    assert (ignored != null);
    assert (ignored.dns_auto);
}

private static void test_wifi_qr_builder () {
    assert (
        WifiQrBuilder.build ("MyWifi", "secret123", true, false)
        == "WIFI:T:WPA;S:MyWifi;P:secret123;H:false;;"
    );
    assert (
        WifiQrBuilder.build ("Cafe", "", false, true)
        == "WIFI:T:nopass;S:Cafe;P:;H:true;;"
    );
    assert (
        WifiQrBuilder.build ("A\\B;C,D:E", "p\\;,:w", true, false)
        == "WIFI:T:WPA;S:A\\\\B\\;C\\,D\\:E;P:p\\\\\\;\\,\\:w;H:false;;"
    );
    assert (WifiQrBuilder.starting_placeholder () == "HOTSPOT:STARTING");
}

private static void test_vpn_update_request_validation () {
    string? err = null;

    var wg = new WireGuardVpnUpdateRequest ();
    assert (!wg.validate (out err));
    assert (err != null);

    wg.interface_name = "wg0";
    var bad_peer = new WireGuardPeerModel ();
    bad_peer.public_key = "key";
    bad_peer.endpoint_host = "";
    wg.peers = { bad_peer };
    assert (!wg.validate (out err));

    bad_peer.endpoint_host = "vpn.example.com";
    wg.peers = { bad_peer };
    assert (wg.validate (out err));
    assert (err == null);

    var ovpn = new OpenVpnUpdateRequest ();
    assert (!ovpn.validate (out err));
    ovpn.ovpn_remote = "vpn.example.com";
    assert (ovpn.validate (out err));

    var generic = new GenericVpnUpdateRequest ("");
    assert (generic.vpn_type == "vpn");
    assert (generic.validate (out err));

    // Method normalization rules
    var ip = new NetworkIpUpdateRequest ();
    ip.ipv4_method = "IGNORE";
    ip.ipv6_method = "IGNORE";
    assert (ip.get_ipv4_section ().normalized_method () == "auto");
    assert (ip.get_ipv6_section ().normalized_method () == "ignore");
}

public static int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/ui-utils/ipv4-validation", test_ipv4_validation);
    Test.add_func ("/ui-utils/ipv6-validation", test_ipv6_validation);
    Test.add_func ("/ui-utils/wifi-qr-builder", test_wifi_qr_builder);
    Test.add_func ("/ui-utils/vpn-update-request-validation", test_vpn_update_request_validation);
    return Test.run ();
}
