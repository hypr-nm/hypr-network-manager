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

#include "../src/backend/helper/hypr_hotspot_helper_core.h"

#include <assert.h>
#include <fcntl.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#define ARRAY_ARGC(a) ((int) (sizeof (a) / sizeof ((a)[0]) - 1))

static void create_private_file (const char *path, const char *contents) {
    int fd = open (path, O_WRONLY | O_CREAT | O_TRUNC, 0600);
    assert (fd >= 0);
    assert (fchmod (fd, 0600) == 0);
    if (contents != NULL && *contents != '\0') {
        size_t len = strlen (contents);
        assert (write (fd, contents, len) == (ssize_t) len);
    }
    close (fd);
}

static bool argv_contains (char *const argv[], size_t argc, const char *needle) {
    for (size_t i = 0; i < argc; i++) {
        if (strcmp (argv[i], needle) == 0) {
            return true;
        }
    }
    return false;
}

static void test_validators (void) {
    assert (hypr_hotspot_validate_iface ("wlan0"));
    assert (hypr_hotspot_validate_iface ("wlo1"));
    assert (hypr_hotspot_validate_iface ("enp0s3.100"));
    assert (hypr_hotspot_validate_iface ("br-lan_0"));
    assert (!hypr_hotspot_validate_iface (""));
    assert (!hypr_hotspot_validate_iface ("."));
    assert (!hypr_hotspot_validate_iface (".."));
    assert (!hypr_hotspot_validate_iface ("a..b"));
    assert (!hypr_hotspot_validate_iface ("-wlan0"));
    assert (!hypr_hotspot_validate_iface (".wlan0"));
    assert (!hypr_hotspot_validate_iface ("wlan0/evil"));
    assert (!hypr_hotspot_validate_iface ("wlan0\nevil"));
    assert (!hypr_hotspot_validate_iface ("0123456789abcdef"));

    assert (hypr_hotspot_validate_gateway ("192.168.12.1"));
    assert (hypr_hotspot_validate_gateway ("10.42.0.1"));
    assert (hypr_hotspot_validate_gateway ("172.16.0.1"));
    assert (hypr_hotspot_validate_gateway ("172.31.255.254"));
    assert (!hypr_hotspot_validate_gateway ("8.8.8.8"));
    assert (!hypr_hotspot_validate_gateway ("172.15.0.1"));
    assert (!hypr_hotspot_validate_gateway ("172.32.0.1"));
    assert (!hypr_hotspot_validate_gateway ("192.168.12.0"));
    assert (!hypr_hotspot_validate_gateway ("192.168.12.255"));
    assert (!hypr_hotspot_validate_gateway ("192.168.12.1\ndhcp-script=/tmp/x"));

    int ch = 0;
    assert (hypr_hotspot_validate_channel ("2.4", "11", &ch) && ch == 11);
    assert (hypr_hotspot_validate_channel ("5", "36", &ch) && ch == 36);
    assert (!hypr_hotspot_validate_channel ("2.4", "36", &ch));
    assert (!hypr_hotspot_validate_channel ("5", "11", &ch));
    assert (!hypr_hotspot_validate_channel ("6", "36", &ch));
    assert (!hypr_hotspot_validate_channel ("2.4", "0", &ch));
    assert (!hypr_hotspot_validate_channel ("5", "197", &ch));

    assert (hypr_hotspot_validate_ssid ("My AP"));
    assert (!hypr_hotspot_validate_ssid (""));
    assert (!hypr_hotspot_validate_ssid ("123456789012345678901234567890123"));

    pid_t pid = 0;
    assert (hypr_hotspot_validate_pid_string ("12345", &pid) && pid == 12345);
    assert (!hypr_hotspot_validate_pid_string ("0", &pid));
    assert (!hypr_hotspot_validate_pid_string ("1", &pid));
    assert (!hypr_hotspot_validate_pid_string ("-5", &pid));
    assert (!hypr_hotspot_validate_pid_string ("0123", &pid));
    assert (!hypr_hotspot_validate_pid_string ("123a", &pid));

    bool is_raw_psk = false;
    assert (hypr_hotspot_validate_passphrase ("correcthorse", 12, true, &is_raw_psk) && !is_raw_psk);
    assert (!hypr_hotspot_validate_passphrase ("short", 5, true, &is_raw_psk));
    assert (!hypr_hotspot_validate_passphrase ("line1\nline2", 11, true, &is_raw_psk));

    const char *hex64 = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";
    assert (hypr_hotspot_validate_passphrase (hex64, 64, true, &is_raw_psk) && is_raw_psk);
    assert (!hypr_hotspot_validate_passphrase (hex64, 64, false, &is_raw_psk));
}

static void test_plan_start_and_security_rejections (void) {
    char tmp_root[] = "/tmp/hypr-hotspot-helper-test-XXXXXX";
    assert (mkdtemp (tmp_root) != NULL);

    char runtime_base[256];
    char runtime_dir[512];
    char staging_dir[256];
    char proc_root[256];
    char proc_good_dir[512];
    char proc_bad_dir[512];
    char pidfile[1024];
    char logfile[1024];
    char ready_file[1024];
    char pass_file[1024];
    char outside_file[512];
    char symlink_file[1024];

    snprintf (runtime_base, sizeof (runtime_base), "%s/run", tmp_root);
    snprintf (runtime_dir, sizeof (runtime_dir), "%s/run/hypr-network-manager", tmp_root);
    snprintf (staging_dir, sizeof (staging_dir), "%s/staging", tmp_root);
    snprintf (proc_root, sizeof (proc_root), "%s/proc", tmp_root);
    snprintf (proc_good_dir, sizeof (proc_good_dir), "%s/proc/4242", tmp_root);
    snprintf (proc_bad_dir, sizeof (proc_bad_dir), "%s/proc/9999", tmp_root);

    assert (mkdir (runtime_base, 0700) == 0);
    assert (mkdir (runtime_dir, 0700) == 0);
    assert (mkdir (proc_root, 0700) == 0);
    assert (mkdir (proc_good_dir, 0700) == 0);
    assert (mkdir (proc_bad_dir, 0700) == 0);

    snprintf (pidfile, sizeof (pidfile), "%s/create-ap-wlo1.pid", runtime_dir);
    snprintf (logfile, sizeof (logfile), "%s/create-ap-wlo1.log", runtime_dir);
    snprintf (ready_file, sizeof (ready_file), "%s/create-ap-wlo1.ready", runtime_dir);
    snprintf (pass_file, sizeof (pass_file), "%s/create-ap-wlo1.passphrase", runtime_dir);
    snprintf (outside_file, sizeof (outside_file), "%s/create-ap-wlo1.pid", tmp_root);
    snprintf (symlink_file, sizeof (symlink_file), "%s/create-ap-wlo2.pid", runtime_dir);

    HyprHotspotHelperEnv env = {
        .caller_uid = geteuid (),
        .runtime_base = runtime_base,
        .state_home_dir = NULL,
        .proc_root = proc_root,
        .staging_dir = staging_dir,
        .create_ap_path = "/usr/libexec/hypr-network-manager/hypr-create-ap",
    };

    create_private_file (pidfile, "stale");
    create_private_file (logfile, "stale");
    create_private_file (ready_file, "stale");
    create_private_file (pass_file, "correct-passphrase");
    create_private_file (outside_file, "target");

    /* 1. Happy path: WPA3 start stages passphrase, unlinks user file, opens verified FDs */
    char *valid_argv[] = {
        "hypr-hotspot-helper", "start",
        "--pidfile", pidfile,
        "--logfile", logfile,
        "--ready-file", ready_file,
        "--gateway", "192.168.14.1",
        "--passphrase-file", pass_file,
        "--security", "wpa3",
        "--band", "5",
        "--hidden",
        "--channel", "36",
        "--ap-iface", "wlo1",
        "--uplink-iface", "enp0s3.100",
        "--ssid", "Test AP",
        NULL
    };
    HyprHotspotExecPlan plan;
    char errbuf[256];
    int rc = hypr_hotspot_helper_plan_exec (
        ARRAY_ARGC (valid_argv), valid_argv, &env, &plan, errbuf, sizeof (errbuf));
    if (rc != 0) {
        fprintf (stderr, "valid_argv failed (rc=%d): %s\n", rc, errbuf);
    }
    assert (rc == 0);
    assert (plan.pid_fd >= 0);
    assert (plan.log_fd >= 0);
    assert (plan.ready_fd >= 0);
    assert (plan.staged_passphrase_path != NULL);
    assert (strncmp (plan.staged_passphrase_path, staging_dir, strlen (staging_dir)) == 0);
    assert (access (pass_file, F_OK) != 0); /* original user passphrase file removed */
    assert (argv_contains (plan.argv, plan.argc, "--daemon"));
    assert (argv_contains (plan.argv, plan.argc, "--pidfile-fd"));
    assert (argv_contains (plan.argv, plan.argc, "--logfile-fd"));
    assert (argv_contains (plan.argv, plan.argc, "--ready-fd"));
    assert (argv_contains (plan.argv, plan.argc, "-w"));
    assert (argv_contains (plan.argv, plan.argc, "3"));
    assert (argv_contains (plan.argv, plan.argc, "--hidden"));
    assert (strcmp (plan.argv[plan.argc - 4], "--") == 0);
    assert (strcmp (plan.argv[plan.argc - 3], "wlo1") == 0);
    assert (strcmp (plan.argv[plan.argc - 2], "enp0s3.100") == 0);
    assert (strcmp (plan.argv[plan.argc - 1], "Test AP") == 0);
    assert (!argv_contains (plan.argv, plan.argc, "correct-passphrase"));
    hypr_hotspot_exec_plan_clear (&plan, true);

    /* 2. Reject unknown/dangerous create_ap flags like --dns-logfile or --mkconfig */
    char *bad_flag_argv[] = {
        "hypr-hotspot-helper", "start",
        "--dns-logfile", "/dev/null\ndhcp-script=/tmp/pwn.sh",
        NULL
    };
    assert (hypr_hotspot_helper_plan_exec (
        ARRAY_ARGC (bad_flag_argv), bad_flag_argv, &env, &plan, errbuf, sizeof (errbuf)) == 2);

    /* 3. Reject file outside runtime directory */
    char *outside_argv[] = {
        "hypr-hotspot-helper", "start",
        "--pidfile", outside_file,
        "--logfile", logfile,
        "--ready-file", ready_file,
        "--gateway", "192.168.14.1",
        "--security", "none",
        "--band", "2.4",
        "--channel", "6",
        "--ap-iface", "wlo1",
        "--uplink-iface", "none",
        "--ssid", "Open AP",
        NULL
    };
    assert (hypr_hotspot_helper_plan_exec (
        ARRAY_ARGC (outside_argv), outside_argv, &env, &plan, errbuf, sizeof (errbuf)) == 1);
    assert (strstr (errbuf, "outside") != NULL);

    /* 4. Reject symlink inside allowed runtime directory (O_NOFOLLOW) */
    assert (symlink (outside_file, symlink_file) == 0);
    char *symlink_argv[] = {
        "hypr-hotspot-helper", "start",
        "--pidfile", symlink_file,
        "--logfile", logfile,
        "--ready-file", ready_file,
        "--gateway", "192.168.14.1",
        "--security", "none",
        "--band", "2.4",
        "--channel", "6",
        "--ap-iface", "wlo2",
        "--uplink-iface", "none",
        "--ssid", "Open AP",
        NULL
    };
    assert (hypr_hotspot_helper_plan_exec (
        ARRAY_ARGC (symlink_argv), symlink_argv, &env, &plan, errbuf, sizeof (errbuf)) == 1);
    assert (strstr (errbuf, "symlink") != NULL);

    /* 5. Reject passphrase containing newline injection */
    create_private_file (pass_file, "goodpass\nwpa=0");
    char *inject_pass_argv[] = {
        "hypr-hotspot-helper", "start",
        "--pidfile", pidfile,
        "--logfile", logfile,
        "--ready-file", ready_file,
        "--gateway", "192.168.14.1",
        "--passphrase-file", pass_file,
        "--security", "wpa2",
        "--band", "2.4",
        "--channel", "6",
        "--ap-iface", "wlo1",
        "--uplink-iface", "none",
        "--ssid", "Inject AP",
        NULL
    };
    assert (hypr_hotspot_helper_plan_exec (
        ARRAY_ARGC (inject_pass_argv), inject_pass_argv, &env, &plan, errbuf, sizeof (errbuf)) == 1);
    assert (strstr (errbuf, "Passphrase") != NULL);

    /* 6. Reject world-readable/writable runtime file */
    assert (chmod (pidfile, 0644) == 0);
    char *perm_argv[] = {
        "hypr-hotspot-helper", "start",
        "--pidfile", pidfile,
        "--logfile", logfile,
        "--ready-file", ready_file,
        "--gateway", "192.168.14.1",
        "--security", "none",
        "--band", "2.4",
        "--channel", "6",
        "--ap-iface", "wlo1",
        "--uplink-iface", "none",
        "--ssid", "Open AP",
        NULL
    };
    assert (hypr_hotspot_helper_plan_exec (
        ARRAY_ARGC (perm_argv), perm_argv, &env, &plan, errbuf, sizeof (errbuf)) == 1);
    assert (strstr (errbuf, "mode") != NULL);
    assert (chmod (pidfile, 0600) == 0);

    /* 7. stop --pid verifies /proc/<pid>/cmdline belongs to hypr-create-ap */
    char good_cmdline_path[1024];
    char bad_cmdline_path[1024];
    snprintf (good_cmdline_path, sizeof (good_cmdline_path), "%s/cmdline", proc_good_dir);
    snprintf (bad_cmdline_path, sizeof (bad_cmdline_path), "%s/cmdline", proc_bad_dir);

    int gfd = open (good_cmdline_path, O_WRONLY | O_CREAT | O_TRUNC, 0600);
    assert (gfd >= 0);
    const char good_cmd[] = "/usr/bin/bash\0/usr/libexec/hypr-network-manager/hypr-create-ap\0--daemon\0";
    assert (write (gfd, good_cmd, sizeof (good_cmd) - 1) == (ssize_t) (sizeof (good_cmd) - 1));
    close (gfd);

    int bfd = open (bad_cmdline_path, O_WRONLY | O_CREAT | O_TRUNC, 0600);
    assert (bfd >= 0);
    const char bad_cmd[] = "/usr/sbin/sshd\0-D\0";
    assert (write (bfd, bad_cmd, sizeof (bad_cmd) - 1) == (ssize_t) (sizeof (bad_cmd) - 1));
    close (bfd);

    char *good_stop_argv[] = { "hypr-hotspot-helper", "stop", "--pid", "4242", NULL };
    assert (hypr_hotspot_helper_plan_exec (
        ARRAY_ARGC (good_stop_argv), good_stop_argv, &env, &plan, errbuf, sizeof (errbuf)) == 0);
    assert (plan.argc == 3);
    assert (strcmp (plan.argv[1], "--stop") == 0);
    assert (strcmp (plan.argv[2], "4242") == 0);
    hypr_hotspot_exec_plan_clear (&plan, true);

    char *bad_stop_argv[] = { "hypr-hotspot-helper", "stop", "--pid", "9999", NULL };
    assert (hypr_hotspot_helper_plan_exec (
        ARRAY_ARGC (bad_stop_argv), bad_stop_argv, &env, &plan, errbuf, sizeof (errbuf)) == 1);
    assert (strstr (errbuf, "hypr-create-ap") != NULL);

    /* Cleanup temp directory */
    unlink (good_cmdline_path);
    unlink (bad_cmdline_path);
    rmdir (proc_good_dir);
    rmdir (proc_bad_dir);
    rmdir (proc_root);
    unlink (symlink_file);
    unlink (pidfile);
    unlink (logfile);
    unlink (ready_file);
    unlink (pass_file);
    unlink (outside_file);
    rmdir (runtime_dir);
    rmdir (runtime_base);
    rmdir (staging_dir);
    rmdir (tmp_root);
}

int main (void) {
    test_validators ();
    test_plan_start_and_security_rejections ();
    return 0;
}
