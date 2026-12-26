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

#ifndef HYPR_HOTSPOT_HELPER_CORE_H
#define HYPR_HOTSPOT_HELPER_CORE_H

#include <stdbool.h>
#include <stddef.h>
#include <sys/types.h>

typedef struct {
    uid_t caller_uid;
    const char *runtime_base;
    const char *state_home_dir;
    const char *proc_root;
    const char *staging_dir;
    const char *create_ap_path;
} HyprHotspotHelperEnv;

typedef struct {
    char **argv;
    size_t argc;
    int pid_fd;
    int log_fd;
    int ready_fd;
    char *staged_passphrase_path;
} HyprHotspotExecPlan;

bool hypr_hotspot_validate_iface (const char *name);
bool hypr_hotspot_validate_gateway (const char *gateway);
bool hypr_hotspot_validate_channel (const char *band, const char *channel_str, int *channel_out);
bool hypr_hotspot_validate_ssid (const char *ssid);
bool hypr_hotspot_validate_pid_string (const char *pid_str, pid_t *pid_out);
bool hypr_hotspot_validate_passphrase (
    const char *data,
    size_t len,
    bool allow_raw_psk,
    bool *is_raw_psk_out
);

bool hypr_hotspot_verify_create_ap_pid (
    const char *proc_root,
    const char *pid_str,
    const char *expected_script_path,
    char *errbuf,
    size_t errbuf_len
);

int hypr_hotspot_helper_plan_exec (
    int argc,
    char *const argv[],
    const HyprHotspotHelperEnv *env,
    HyprHotspotExecPlan *plan,
    char *errbuf,
    size_t errbuf_len
);

void hypr_hotspot_exec_plan_clear (HyprHotspotExecPlan *plan, bool unlink_staged_passphrase);

#endif
