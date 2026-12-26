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

public delegate void Nl80211WorkFunc ();

private class Nl80211WorkItem {
    public Nl80211WorkFunc work;
    public SourceFunc resume;
    public MainContext caller_context;

    public Nl80211WorkItem (
        owned Nl80211WorkFunc work,
        owned SourceFunc resume,
        MainContext caller_context
    ) {
        this.work = (owned) work;
        this.resume = (owned) resume;
        this.caller_context = caller_context;
    }
}

public class Nl80211ApMonitor : GLib.Object {
    private enum Query {
        ACTIVE,
        STATION_COUNT
    }

    private const int WORKER_POOL_MAX_THREADS = 2;
    private static ThreadPool<Nl80211WorkItem>? work_pool = null;
    private static Mutex work_pool_mutex = Mutex ();

    private static unowned ThreadPool<Nl80211WorkItem> get_work_pool () throws ThreadError {
        work_pool_mutex.lock ();
        try {
            if (work_pool == null) {
                work_pool = new ThreadPool<Nl80211WorkItem>.with_owned_data ((item) => {
                    try {
                        item.work ();
                    } finally {
                        item.caller_context.invoke ((owned) item.resume);
                    }
                }, WORKER_POOL_MAX_THREADS, false);
            }
            return work_pool;
        } finally {
            work_pool_mutex.unlock ();
        }
    }

    public static async void run_in_worker (
        owned Nl80211WorkFunc work,
        Cancellable? cancellable = null
    ) throws Error {
        if (cancellable != null && cancellable.is_cancelled ()) {
            throw new IOError.CANCELLED ("nl80211 query was cancelled");
        }

        MainContext caller_context = MainContext.ref_thread_default ();
        var item = new Nl80211WorkItem ((owned) work, run_in_worker.callback, caller_context);
        get_work_pool ().add ((owned) item);
        yield;

        if (cancellable != null && cancellable.is_cancelled ()) {
            throw new IOError.CANCELLED ("nl80211 query was cancelled");
        }
    }

    public static async void async_sleep (
        uint ms,
        Cancellable? cancellable = null
    ) throws IOError {
        if (cancellable != null && cancellable.is_cancelled ()) {
            throw new IOError.CANCELLED ("Sleep was cancelled");
        }

        bool finished = false;
        uint timeout_id = 0;
        ulong cancel_id = 0;
        MainContext caller_context = MainContext.ref_thread_default ();
        SourceFunc resume = async_sleep.callback;

        timeout_id = Timeout.add (ms, () => {
            timeout_id = 0;
            if (finished) {
                return false;
            }
            finished = true;
            if (cancellable != null && cancel_id != 0) {
                cancellable.disconnect (cancel_id);
                cancel_id = 0;
            }
            resume ();
            return false;
        });

        if (cancellable != null) {
            cancel_id = cancellable.connect (() => {
                if (finished) {
                    return;
                }
                finished = true;
                if (timeout_id != 0) {
                    Source.remove (timeout_id);
                    timeout_id = 0;
                }
                caller_context.invoke (() => {
                    resume ();
                    return false;
                });
            });
        }

        yield;

        if (cancellable != null && cancel_id != 0) {
            cancellable.disconnect (cancel_id);
            cancel_id = 0;
        }
        if (timeout_id != 0) {
            Source.remove (timeout_id);
            timeout_id = 0;
        }
        if (cancellable != null && cancellable.is_cancelled ()) {
            throw new IOError.CANCELLED ("Sleep was cancelled");
        }
    }

    public async int query_active (string iface, Cancellable? cancellable = null) throws Error {
        return yield run_query (iface, Query.ACTIVE, cancellable);
    }

    public async int query_station_count (string iface, Cancellable? cancellable = null) throws Error {
        return yield run_query (iface, Query.STATION_COUNT, cancellable);
    }

    private async int run_query (
        string iface,
        Query query,
        Cancellable? cancellable
    ) throws Error {
        if (iface == "") {
            throw new IOError.INVALID_ARGUMENT ("Wi-Fi interface is empty");
        }

        int result = -1;
        int value = 0;
        yield run_in_worker (() => {
            if (query == Query.ACTIVE) {
                result = Nl80211.ap_active_by_iface (iface, out value);
            } else {
                result = Nl80211.ap_station_count_by_iface (iface, out value);
            }
        }, cancellable);

        if (result != 0) {
            throw new IOError.FAILED (
                "nl80211 AP query failed for interface '%s'".printf (iface));
        }
        return value;
    }

    public async bool wait_until_ap_active (
        string iface,
        uint timeout_ms = Timeouts.AP_ACTIVATION_TIMEOUT_MS,
        Cancellable? cancellable = null
    ) throws Error {
        if (iface == "") {
            return false;
        }

        uint elapsed = 0;
        const uint STEP = Timeouts.AP_MONITOR_POLL_INTERVAL_MS;
        while (elapsed < timeout_ms) {
            try {
                if ((yield query_active (iface, cancellable)) != 0) {
                    return true;
                }
            } catch (IOError.CANCELLED e) {
                throw e;
            } catch (Error e) {
                log_debug ("nl80211-ap-monitor", "AP-state query failed: " + e.message);
            }

            yield async_sleep (STEP, cancellable);
            elapsed += STEP;
        }
        return false;
    }
}
