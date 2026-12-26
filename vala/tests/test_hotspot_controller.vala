/* SPDX-License-Identifier: GPL-3.0-or-later */

using GLib;
using Constants;
using HyprNetworkManager.Backend;
using HyprNetworkManager.Models;

private class FakeHotspotClient : Object, IHotspotClient {
    public bool create_ap_available = false;
    public string[] all_interfaces = { "wlan0", "eth0" };
    public string[] wifi_interfaces = { "wlan0" };
    public int status_calls = 0;
    public int cancelled_status_calls = 0;
    public bool delay_status = false;
    public string next_ssid = "HotspotAP";
    public int band_calls = 0;
    public bool delay_band = false;
    public int save_calls = 0;
    public int enable_calls = 0;
    public int disable_calls = 0;
    public bool fail_save = false;
    public bool fail_enable = false;
    public bool fail_disable = false;

    public async HotspotConfig get_hotspot_status (
        Cancellable? cancellable = null
    ) throws Error {
        status_calls++;
        if (delay_status) {
            Idle.add (() => {
                get_hotspot_status.callback ();
                return Source.REMOVE;
            });
            yield;
        }
        if (cancellable != null && cancellable.is_cancelled ()) {
            cancelled_status_calls++;
            throw new IOError.CANCELLED ("cancelled");
        }
        var cfg = new HotspotConfig ();
        cfg.ssid = next_ssid;
        return cfg;
    }

    public async void create_or_update_hotspot (
        string ssid,
        string password,
        string security,
        string band,
        bool is_hidden,
        int timeout,
        string ap_interface,
        string uplink_interface,
        Cancellable? cancellable = null
    ) throws Error {
        save_calls++;
        if (fail_save) {
            throw new IOError.FAILED ("save failed");
        }
    }

    public async bool enable_hotspot_async (
        string ssid,
        string password,
        string security,
        string band,
        bool is_hidden,
        int timeout,
        string ap_interface,
        string uplink_interface,
        Cancellable? cancellable = null
    ) throws Error {
        enable_calls++;
        if (fail_enable) {
            throw new IOError.FAILED ("enable failed");
        }
        return true;
    }

    public string[] get_all_interfaces () {
        return all_interfaces;
    }

    public string[] get_wifi_interfaces () {
        return wifi_interfaces;
    }

    public async WifiBandSupport get_wifi_band_support_async (
        string iface,
        Cancellable? cancellable = null
    ) throws Error {
        band_calls++;
        if (delay_band) {
            Idle.add (() => {
                get_wifi_band_support_async.callback ();
                return Source.REMOVE;
            });
            yield;
        }
        if (cancellable != null && cancellable.is_cancelled ()) {
            throw new IOError.CANCELLED ("cancelled");
        }
        return new WifiBandSupport (true, iface == "wlan1");
    }

    public bool has_create_ap () {
        return create_ap_available;
    }

    public async bool disable_hotspot_async (
        Cancellable? cancellable = null
    ) throws Error {
        disable_calls++;
        if (fail_disable) {
            throw new IOError.FAILED ("disable failed");
        }
        return true;
    }
}

private static void test_request_mapping () {
    var controller = new MainWindowHotspotController (new FakeHotspotClient ());
    var request = controller.build_request (
        "Test AP",
        "password",
        HotspotSecurityIndex.SAE,
        WifiBand.BAND_5GHZ,
        true,
        HotspotTimeoutIndex.THIRTY_MINUTES,
        "wlan0",
        "eth0"
    );

    assert (request.security == WifiKeyMgmt.SAE);
    assert (request.timeout_minutes == HotspotTimeout.THIRTY_MINUTES);
    assert (request.band == WifiBand.BAND_5GHZ);
    assert (request.is_hidden);
}

private static void test_validation_uses_backend_capability () {
    var fake = new FakeHotspotClient ();
    var controller = new MainWindowHotspotController (fake);
    var request = controller.build_request (
        "Test AP",
        "password",
        HotspotSecurityIndex.WPA_PSK,
        WifiBand.BAND_2GHZ,
        false,
        HotspotTimeoutIndex.DISABLED,
        "wlan0",
        "wlan0"
    );

    assert (controller.validation_message (request) != null);
    fake.create_ap_available = true;
    assert (controller.validation_message (request) == null);
}

private static void test_timeout_shutdown_retry_policy () {
    assert (!HotspotTimeoutPolicy.threshold_reached (4, 5));
    assert (HotspotTimeoutPolicy.threshold_reached (5, 5));
    assert (HotspotTimeoutPolicy.threshold_reached (6, 5));
    assert (!HotspotTimeoutPolicy.threshold_reached (1, 0));

    assert (HotspotTimeoutPolicy.idle_minutes_after_shutdown (true, 5) == 0);
    assert (HotspotTimeoutPolicy.idle_minutes_after_shutdown (false, 5) == 5);
}

private static void test_interface_discovery_is_live () {
    var fake = new FakeHotspotClient ();
    var controller = new MainWindowHotspotController (fake);

    assert (controller.get_wifi_interfaces ().length == 1);
    assert (controller.get_all_interfaces ().length == 2);

    fake.wifi_interfaces = { "wlan0", "wlan1" };
    fake.all_interfaces = { "wlan0", "wlan1", "eth0", "usb0" };

    string[] wifi = controller.get_wifi_interfaces ();
    string[] all = controller.get_all_interfaces ();
    assert (wifi.length == 2);
    assert (wifi[1] == "wlan1");
    assert (all.length == 4);
    assert (all[3] == "usb0");
}

private static void test_status_refresh_and_dispose_cancels_inflight () {
    var fake = new FakeHotspotClient ();
    fake.delay_status = true;
    var controller = new MainWindowHotspotController (fake);
    var loop = new MainLoop ();
    int loaded_count = 0;

    controller.status_loaded.connect ((cfg) => {
        loaded_count++;
    });

    controller.start_polling ();
    controller.dispose_controller ();

    Idle.add (() => {
        loop.quit ();
        return Source.REMOVE;
    });
    loop.run ();

    assert (fake.status_calls == 1);
    assert (fake.cancelled_status_calls == 1);
    assert (loaded_count == 0);
}

private static void test_band_support_supersedes_stale_query () {
    var fake = new FakeHotspotClient ();
    fake.delay_band = true;
    var controller = new MainWindowHotspotController (fake);
    var loop = new MainLoop ();
    string loaded_iface = "";
    bool loaded_5ghz = false;
    int loaded_count = 0;

    controller.band_support_loaded.connect ((iface, support) => {
        loaded_count++;
        loaded_iface = iface;
        loaded_5ghz = support.supports_5ghz;
        loop.quit ();
    });

    controller.request_band_support ("wlan0");
    controller.request_band_support ("wlan1");

    uint timeout_id = Timeout.add (1000, () => {
        loop.quit ();
        return Source.REMOVE;
    });
    loop.run ();
    Source.remove (timeout_id);

    assert (loaded_count == 1);
    assert (loaded_iface == "wlan1");
    assert (loaded_5ghz);
    controller.dispose_controller ();
}

private static void test_status_refresh_coalesces_queued_calls () {
    var fake = new FakeHotspotClient ();
    fake.delay_status = true;
    var controller = new MainWindowHotspotController (fake);
    var loop = new MainLoop ();
    int loaded = 0;

    controller.status_loaded.connect ((cfg) => {
        loaded++;
        if (loaded == 2) {
            loop.quit ();
        }
    });

    // Three calls while in flight coalesce into at most 2 total backend fetches.
    controller.refresh_status ();
    controller.refresh_status ();
    controller.refresh_status ();

    bool timed_out = false;
    uint timeout_id = 0;
    timeout_id = Timeout.add (1000, () => {
        timeout_id = 0;
        timed_out = true;
        loop.quit ();
        return Source.REMOVE;
    });
    loop.run ();
    if (timeout_id != 0) {
        Source.remove (timeout_id);
    }

    assert (!timed_out);
    assert (fake.status_calls == 2);
    assert (loaded == 2);
    controller.dispose_controller ();
}

private static void run_bounded_loop (MainLoop loop) {
    bool timed_out = false;
    uint tid = 0;
    tid = Timeout.add (1000, () => {
        tid = 0;
        timed_out = true;
        loop.quit ();
        return Source.REMOVE;
    });
    loop.run ();
    if (tid != 0) {
        Source.remove (tid);
    }
    assert (!timed_out);
}

private static void test_save_enable_disable_success_and_failure () {
    var fake = new FakeHotspotClient ();
    var controller = new MainWindowHotspotController (fake);
    var loop = new MainLoop ();
    int save_ok = 0;
    int save_err = 0;
    int enable_ok = 0;
    int enable_err = 0;
    int disable_ok = 0;
    int disable_err = 0;

    controller.save_succeeded.connect (() => { save_ok++; loop.quit (); });
    controller.save_failed.connect ((m) => { save_err++; loop.quit (); });
    controller.enable_succeeded.connect (() => { enable_ok++; loop.quit (); });
    controller.enable_failed.connect ((m) => { enable_err++; loop.quit (); });
    controller.disable_succeeded.connect (() => { disable_ok++; loop.quit (); });
    controller.disable_failed.connect ((m) => { disable_err++; loop.quit (); });

    var req = controller.build_request (
        "DeskAP",
        "password123",
        HotspotSecurityIndex.WPA_PSK,
        WifiBand.BAND_2GHZ,
        false,
        HotspotTimeoutIndex.DISABLED,
        "wlan0",
        "eth0"
    );

    controller.request_save (req);
    run_bounded_loop (loop);
    assert (save_ok == 1);

    fake.fail_save = true;
    controller.request_save (req);
    run_bounded_loop (loop);
    assert (save_err == 1);

    controller.request_enable (req);
    run_bounded_loop (loop);
    assert (enable_ok == 1);

    fake.fail_enable = true;
    controller.request_enable (req);
    run_bounded_loop (loop);
    assert (enable_err == 1);

    controller.request_disable ();
    run_bounded_loop (loop);
    assert (disable_ok == 1);

    fake.fail_disable = true;
    controller.request_disable ();
    run_bounded_loop (loop);
    assert (disable_err == 1);

    controller.dispose_controller ();
}

public static int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/hotspot-controller/request-mapping", test_request_mapping);
    Test.add_func (
        "/hotspot-controller/backend-capability-validation",
        test_validation_uses_backend_capability
    );
    Test.add_func (
        "/hotspot-controller/timeout-shutdown-retry-policy",
        test_timeout_shutdown_retry_policy
    );
    Test.add_func (
        "/hotspot-controller/interface-discovery-is-live",
        test_interface_discovery_is_live
    );
    Test.add_func (
        "/hotspot-controller/status-refresh-dispose-cancels",
        test_status_refresh_and_dispose_cancels_inflight
    );
    Test.add_func (
        "/hotspot-controller/band-support-supersedes-stale",
        test_band_support_supersedes_stale_query
    );
    Test.add_func (
        "/hotspot-controller/status-refresh-coalesces-queued",
        test_status_refresh_coalesces_queued_calls
    );
    Test.add_func (
        "/hotspot-controller/save-enable-disable-paths",
        test_save_enable_disable_success_and_failure
    );
    return Test.run ();
}
