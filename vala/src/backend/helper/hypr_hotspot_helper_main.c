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

#define _GNU_SOURCE

#include "hypr_hotspot_helper_core.h"

#include <errno.h>
#include <limits.h>
#include <pwd.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#ifndef HYPR_CREATE_AP_PATH
#error "HYPR_CREATE_AP_PATH must be defined at build time"
#endif

#define HYPR_HELPER_BASE_PATH "/usr/sbin:/usr/bin:/sbin:/bin:/run/wrappers/bin:/run/current-system/sw/bin"
#ifdef HYPR_HELPER_EXTRA_PATH
#define HYPR_HELPER_PATH_ENV "PATH=" HYPR_HELPER_BASE_PATH ":" HYPR_HELPER_EXTRA_PATH
#else
#define HYPR_HELPER_PATH_ENV "PATH=" HYPR_HELPER_BASE_PATH
#endif

static bool parse_caller_uid (uid_t *uid_out, char *errbuf, size_t errbuf_len) {
    const char *pkexec_uid = getenv ("PKEXEC_UID");
    if (pkexec_uid != NULL && *pkexec_uid != '\0') {
        for (const char *p = pkexec_uid; *p != '\0'; p++) {
            if (*p < '0' || *p > '9') {
                snprintf (errbuf, errbuf_len, "Invalid PKEXEC_UID");
                return false;
            }
        }
        errno = 0;
        char *end = NULL;
        unsigned long long val = strtoull (pkexec_uid, &end, 10);
        if (errno != 0 || end == NULL || *end != '\0' || val > UINT_MAX) {
            snprintf (errbuf, errbuf_len, "Invalid PKEXEC_UID range");
            return false;
        }
        *uid_out = (uid_t) val;
        return true;
    }

    *uid_out = getuid ();
    return true;
}

int main (int argc, char *argv[]) {
    char errbuf[256] = {0};
    uid_t caller_uid = 0;

    if (!parse_caller_uid (&caller_uid, errbuf, sizeof (errbuf))) {
        fprintf (stderr, "hypr-hotspot-helper: %s\n", errbuf);
        return 1;
    }

    char runtime_base[64];
    snprintf (runtime_base, sizeof (runtime_base), "/run/user/%lu", (unsigned long) caller_uid);

    const char *state_home_dir = NULL;
    struct passwd *pw = getpwuid (caller_uid);
    if (pw != NULL && pw->pw_dir != NULL && pw->pw_dir[0] == '/') {
        state_home_dir = pw->pw_dir;
    }

    HyprHotspotHelperEnv env = {
        .caller_uid = caller_uid,
        .runtime_base = runtime_base,
        .state_home_dir = state_home_dir,
        .proc_root = "/proc",
        .staging_dir = "/run/hypr-create-ap",
        .create_ap_path = HYPR_CREATE_AP_PATH,
    };

    HyprHotspotExecPlan plan;
    int rc = hypr_hotspot_helper_plan_exec (argc, argv, &env, &plan, errbuf, sizeof (errbuf));
    if (rc != 0) {
        fprintf (stderr, "hypr-hotspot-helper: %s\n", errbuf);
        return rc;
    }

    char *clean_env[] = {
        HYPR_HELPER_PATH_ENV,
        "LC_ALL=C",
        NULL,
    };

    execve (env.create_ap_path, plan.argv, clean_env);
    fprintf (stderr, "hypr-hotspot-helper: execve(%s) failed: %s\n", env.create_ap_path, strerror (errno));
    hypr_hotspot_exec_plan_clear (&plan, true);
    return 127;
}
