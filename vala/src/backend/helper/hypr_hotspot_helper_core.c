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

#include <arpa/inet.h>
#include <ctype.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#define HYPR_NM_SUBDIR "hypr-network-manager"
#define HYPR_IFACE_MAX_LEN 15
#define HYPR_SSID_MAX_LEN 32
#define HYPR_PASSPHRASE_MIN_LEN 8
#define HYPR_PASSPHRASE_MAX_LEN 63
#define HYPR_RAW_PSK_HEX_LEN 64

static void set_error (char *errbuf, size_t errbuf_len, const char *msg) {
    if (errbuf != NULL && errbuf_len > 0) {
        snprintf (errbuf, errbuf_len, "%s", msg != NULL ? msg : "unknown error");
    }
}

static bool has_control_chars (const char *s) {
    if (s == NULL) {
        return true;
    }
    for (const unsigned char *p = (const unsigned char *) s; *p != '\0'; p++) {
        if (*p < 0x20 || *p == 0x7f) {
            return true;
        }
    }
    return false;
}

bool hypr_hotspot_validate_iface (const char *name) {
    if (name == NULL) {
        return false;
    }
    size_t len = strlen (name);
    if (len == 0 || len > HYPR_IFACE_MAX_LEN) {
        return false;
    }
    if (name[0] == '-' || name[0] == '.') {
        return false;
    }
    for (size_t i = 0; i < len; i++) {
        unsigned char c = (unsigned char) name[i];
        bool ok = (c >= 'a' && c <= 'z')
            || (c >= 'A' && c <= 'Z')
            || (c >= '0' && c <= '9')
            || c == '_'
            || c == '-'
            || c == '.';
        if (!ok) {
            return false;
        }
        if (c == '.' && i + 1 < len && name[i + 1] == '.') {
            return false;
        }
    }
    return true;
}

bool hypr_hotspot_validate_gateway (const char *gateway) {
    if (gateway == NULL || *gateway == '\0') {
        return false;
    }
    struct in_addr addr;
    if (inet_pton (AF_INET, gateway, &addr) != 1) {
        return false;
    }

    char canonical[INET_ADDRSTRLEN];
    if (inet_ntop (AF_INET, &addr, canonical, sizeof (canonical)) == NULL) {
        return false;
    }
    if (strcmp (canonical, gateway) != 0) {
        return false;
    }

    uint32_t ip = ntohl (addr.s_addr);
    uint8_t a = (uint8_t) ((ip >> 24) & 0xffu);
    uint8_t b = (uint8_t) ((ip >> 16) & 0xffu);
    uint8_t d = (uint8_t) (ip & 0xffu);

    if (d == 0 || d == 255) {
        return false;
    }

    bool is_rfc1918 = (a == 10)
        || (a == 172 && b >= 16 && b <= 31)
        || (a == 192 && b == 168);
    return is_rfc1918;
}

bool hypr_hotspot_validate_channel (const char *band, const char *channel_str, int *channel_out) {
    if (band == NULL || channel_str == NULL || *channel_str == '\0') {
        return false;
    }
    for (const char *p = channel_str; *p != '\0'; p++) {
        if (*p < '0' || *p > '9') {
            return false;
        }
    }

    errno = 0;
    char *end = NULL;
    long val = strtol (channel_str, &end, 10);
    if (errno != 0 || end == NULL || *end != '\0' || val <= 0 || val > 255) {
        return false;
    }

    if (strcmp (band, "2.4") == 0) {
        if (val < 1 || val > 14) {
            return false;
        }
    } else if (strcmp (band, "5") == 0) {
        if (val < 32 || val > 196) {
            return false;
        }
    } else {
        return false;
    }

    if (channel_out != NULL) {
        *channel_out = (int) val;
    }
    return true;
}

bool hypr_hotspot_validate_ssid (const char *ssid) {
    if (ssid == NULL) {
        return false;
    }
    size_t len = strlen (ssid);
    return len >= 1 && len <= HYPR_SSID_MAX_LEN;
}

bool hypr_hotspot_validate_pid_string (const char *pid_str, pid_t *pid_out) {
    if (pid_str == NULL || *pid_str == '\0' || pid_str[0] == '0') {
        return false;
    }
    size_t len = strlen (pid_str);
    if (len > 10) {
        return false;
    }
    for (size_t i = 0; i < len; i++) {
        if (pid_str[i] < '0' || pid_str[i] > '9') {
            return false;
        }
    }

    errno = 0;
    char *end = NULL;
    long long val = strtoll (pid_str, &end, 10);
    if (errno != 0 || end == NULL || *end != '\0' || val <= 1 || val > INT32_MAX) {
        return false;
    }
    if (pid_out != NULL) {
        *pid_out = (pid_t) val;
    }
    return true;
}

bool hypr_hotspot_validate_passphrase (
    const char *data,
    size_t len,
    bool allow_raw_psk,
    bool *is_raw_psk_out
) {
    if (is_raw_psk_out != NULL) {
        *is_raw_psk_out = false;
    }
    if (data == NULL) {
        return false;
    }

    if (allow_raw_psk && len == HYPR_RAW_PSK_HEX_LEN) {
        for (size_t i = 0; i < len; i++) {
            unsigned char c = (unsigned char) data[i];
            if (!isxdigit (c)) {
                return false;
            }
        }
        if (is_raw_psk_out != NULL) {
            *is_raw_psk_out = true;
        }
        return true;
    }

    if (len < HYPR_PASSPHRASE_MIN_LEN || len > HYPR_PASSPHRASE_MAX_LEN) {
        return false;
    }
    for (size_t i = 0; i < len; i++) {
        unsigned char c = (unsigned char) data[i];
        if (c < 0x20 || c > 0x7e) {
            return false;
        }
    }
    return true;
}

static const char *path_basename_const (const char *path) {
    const char *slash = strrchr (path, '/');
    return slash != NULL ? slash + 1 : path;
}

bool hypr_hotspot_verify_create_ap_pid (
    const char *proc_root,
    const char *pid_str,
    const char *expected_script_path,
    char *errbuf,
    size_t errbuf_len
) {
    pid_t pid = 0;
    if (!hypr_hotspot_validate_pid_string (pid_str, &pid)) {
        set_error (errbuf, errbuf_len, "Invalid PID");
        return false;
    }
    if (proc_root == NULL || *proc_root == '\0') {
        set_error (errbuf, errbuf_len, "Missing proc root");
        return false;
    }

    char cmdline_path[PATH_MAX];
    int written = snprintf (cmdline_path, sizeof (cmdline_path), "%s/%s/cmdline", proc_root, pid_str);
    if (written <= 0 || (size_t) written >= sizeof (cmdline_path)) {
        set_error (errbuf, errbuf_len, "PID path too long");
        return false;
    }

    int fd = open (cmdline_path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0) {
        set_error (errbuf, errbuf_len, "Target PID does not exist or is unreadable");
        return false;
    }

    char buf[4096];
    ssize_t nread = read (fd, buf, sizeof (buf) - 1);
    close (fd);
    if (nread <= 0) {
        set_error (errbuf, errbuf_len, "Target PID has empty cmdline");
        return false;
    }
    buf[nread] = '\0';

    const char *expected_base = (expected_script_path != NULL && *expected_script_path != '\0')
        ? path_basename_const (expected_script_path)
        : "hypr-create-ap";

    size_t offset = 0;
    int token_index = 0;
    while (offset < (size_t) nread && token_index < 3) {
        const char *tok = buf + offset;
        size_t tok_len = strnlen (tok, (size_t) nread - offset);
        if (tok_len > 0) {
            if (expected_script_path != NULL && strcmp (tok, expected_script_path) == 0) {
                return true;
            }
            if (strcmp (path_basename_const (tok), expected_base) == 0) {
                return true;
            }
        }
        offset += tok_len + 1;
        token_index++;
    }

    set_error (errbuf, errbuf_len, "Target PID is not a hypr-create-ap process");
    return false;
}

static bool validate_runtime_basename (const char *basename, const char *expected_suffix) {
    static const char prefix[] = "create-ap-";
    size_t prefix_len = sizeof (prefix) - 1;
    size_t suffix_len = strlen (expected_suffix);
    size_t len = strlen (basename);

    if (len <= prefix_len + suffix_len) {
        return false;
    }
    if (strncmp (basename, prefix, prefix_len) != 0) {
        return false;
    }
    if (strcmp (basename + len - suffix_len, expected_suffix) != 0) {
        return false;
    }

    size_t iface_len = len - prefix_len - suffix_len;
    if (iface_len == 0 || iface_len > HYPR_IFACE_MAX_LEN) {
        return false;
    }
    char iface[HYPR_IFACE_MAX_LEN + 1];
    memcpy (iface, basename + prefix_len, iface_len);
    iface[iface_len] = '\0';
    return hypr_hotspot_validate_iface (iface);
}

static bool split_safe_abs_path (
    const char *path,
    char *parent_out,
    size_t parent_cap,
    char *base_out,
    size_t base_cap
) {
    if (path == NULL || path[0] != '/' || has_control_chars (path)) {
        return false;
    }
    if (strstr (path, "//") != NULL) {
        return false;
    }
    const char *slash = strrchr (path, '/');
    if (slash == NULL || slash == path || *(slash + 1) == '\0') {
        return false;
    }
    size_t parent_len = (size_t) (slash - path);
    size_t base_len = strlen (slash + 1);
    if (parent_len >= parent_cap || base_len >= base_cap) {
        return false;
    }
    memcpy (parent_out, path, parent_len);
    parent_out[parent_len] = '\0';
    memcpy (base_out, slash + 1, base_len + 1);

    /* Reject any ".." segment anywhere in path */
    const char *p = path;
    while (*p != '\0') {
        while (*p == '/') {
            p++;
        }
        const char *seg_end = strchr (p, '/');
        size_t seg_len = seg_end != NULL ? (size_t) (seg_end - p) : strlen (p);
        if ((seg_len == 2 && p[0] == '.' && p[1] == '.') || (seg_len == 1 && p[0] == '.')) {
            return false;
        }
        if (seg_end == NULL) {
            break;
        }
        p = seg_end;
    }
    return true;
}

static int open_private_subdir_nofollow (
    int base_fd,
    const char *name,
    uid_t expected_uid,
    mode_t forbidden_bits
) {
    int fd = openat (base_fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0) {
        return -1;
    }
    struct stat st;
    if (fstat (fd, &st) != 0 || !S_ISDIR (st.st_mode)
        || st.st_uid != expected_uid
        || (st.st_mode & forbidden_bits) != 0) {
        close (fd);
        errno = EPERM;
        return -1;
    }
    return fd;
}

static int open_validated_parent_dir (
    const char *parent_dir,
    const HyprHotspotHelperEnv *env,
    bool allow_state_dir,
    char *errbuf,
    size_t errbuf_len
) {
    if (env->runtime_base != NULL && *env->runtime_base != '\0') {
        char expected_runtime[PATH_MAX];
        int n = snprintf (
            expected_runtime,
            sizeof (expected_runtime),
            "%s/%s",
            env->runtime_base,
            HYPR_NM_SUBDIR
        );
        if (n > 0 && (size_t) n < sizeof (expected_runtime)
            && strcmp (parent_dir, expected_runtime) == 0) {
            int base_fd = open (env->runtime_base, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
            if (base_fd < 0) {
                set_error (errbuf, errbuf_len, "Runtime base directory unavailable");
                return -1;
            }
            struct stat st;
            if (fstat (base_fd, &st) != 0 || !S_ISDIR (st.st_mode)
                || st.st_uid != env->caller_uid
                || (st.st_mode & 0077) != 0) {
                close (base_fd);
                set_error (errbuf, errbuf_len, "Runtime base directory failed ownership/mode check");
                return -1;
            }
            int dir_fd = open_private_subdir_nofollow (base_fd, HYPR_NM_SUBDIR, env->caller_uid, 0077);
            close (base_fd);
            if (dir_fd < 0) {
                set_error (errbuf, errbuf_len, "Hotspot runtime directory failed ownership/mode/symlink check");
                return -1;
            }
            return dir_fd;
        }
    }

    if (allow_state_dir && env->state_home_dir != NULL && *env->state_home_dir != '\0') {
        char expected_state[PATH_MAX];
        int n = snprintf (
            expected_state,
            sizeof (expected_state),
            "%s/.local/state/%s",
            env->state_home_dir,
            HYPR_NM_SUBDIR
        );
        if (n > 0 && (size_t) n < sizeof (expected_state)
            && strcmp (parent_dir, expected_state) == 0) {
            int home_fd = open (env->state_home_dir, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
            if (home_fd < 0) {
                set_error (errbuf, errbuf_len, "User home directory unavailable");
                return -1;
            }
            struct stat st;
            if (fstat (home_fd, &st) != 0 || !S_ISDIR (st.st_mode) || st.st_uid != env->caller_uid) {
                close (home_fd);
                set_error (errbuf, errbuf_len, "User home directory failed ownership check");
                return -1;
            }
            int local_fd = open_private_subdir_nofollow (home_fd, ".local", env->caller_uid, 0022);
            close (home_fd);
            if (local_fd < 0) {
                set_error (errbuf, errbuf_len, ".local directory failed ownership/mode/symlink check");
                return -1;
            }
            int state_fd = open_private_subdir_nofollow (local_fd, "state", env->caller_uid, 0022);
            close (local_fd);
            if (state_fd < 0) {
                set_error (errbuf, errbuf_len, ".local/state directory failed ownership/mode/symlink check");
                return -1;
            }
            int dir_fd = open_private_subdir_nofollow (state_fd, HYPR_NM_SUBDIR, env->caller_uid, 0077);
            close (state_fd);
            if (dir_fd < 0) {
                set_error (errbuf, errbuf_len, "Hotspot state directory failed ownership/mode/symlink check");
                return -1;
            }
            return dir_fd;
        }
    }

    set_error (errbuf, errbuf_len, "File path is outside the allowed user runtime directory");
    return -1;
}

static int open_validated_user_file (
    const char *path,
    const char *expected_suffix,
    bool allow_state_dir,
    int open_flags,
    bool truncate_after_verify,
    bool unlink_after_open,
    const HyprHotspotHelperEnv *env,
    char *errbuf,
    size_t errbuf_len
) {
    char parent_dir[PATH_MAX];
    char basename[NAME_MAX + 1];
    if (!split_safe_abs_path (path, parent_dir, sizeof (parent_dir), basename, sizeof (basename))) {
        set_error (errbuf, errbuf_len, "Invalid file path format");
        return -1;
    }
    if (!validate_runtime_basename (basename, expected_suffix)) {
        set_error (errbuf, errbuf_len, "Invalid runtime filename");
        return -1;
    }

    int dir_fd = open_validated_parent_dir (parent_dir, env, allow_state_dir, errbuf, errbuf_len);
    if (dir_fd < 0) {
        return -1;
    }

    int fd = openat (dir_fd, basename, open_flags | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) {
        close (dir_fd);
        set_error (errbuf, errbuf_len, "Unable to open user runtime file without following symlinks");
        return -1;
    }

    struct stat st;
    if (fstat (fd, &st) != 0
        || !S_ISREG (st.st_mode)
        || st.st_uid != env->caller_uid
        || st.st_nlink != 1
        || (st.st_mode & 0077) != 0) {
        close (fd);
        close (dir_fd);
        set_error (errbuf, errbuf_len, "User runtime file failed regular/owner/link/mode check");
        return -1;
    }

    if (truncate_after_verify) {
        if (ftruncate (fd, 0) != 0) {
            close (fd);
            close (dir_fd);
            set_error (errbuf, errbuf_len, "Failed to truncate user runtime file");
            return -1;
        }
    }

    if (unlink_after_open) {
        (void) unlinkat (dir_fd, basename, 0);
    }
    close (dir_fd);

    int cur_flags = fcntl (fd, F_GETFL);
    if (cur_flags >= 0) {
        (void) fcntl (fd, F_SETFL, cur_flags & ~O_NONBLOCK);
    }

    return fd;
}

static bool clear_cloexec (int fd) {
    int flags = fcntl (fd, F_GETFD);
    if (flags < 0) {
        return false;
    }
    return fcntl (fd, F_SETFD, flags & ~FD_CLOEXEC) == 0;
}

static bool ensure_staging_dir (const char *staging_dir, char *errbuf, size_t errbuf_len) {
    if (staging_dir == NULL || *staging_dir != '/') {
        set_error (errbuf, errbuf_len, "Invalid staging directory");
        return false;
    }
    if (mkdir (staging_dir, 0700) != 0 && errno != EEXIST) {
        set_error (errbuf, errbuf_len, "Unable to create staging directory");
        return false;
    }
    struct stat st;
    if (lstat (staging_dir, &st) != 0 || !S_ISDIR (st.st_mode)) {
        set_error (errbuf, errbuf_len, "Staging path is not a real directory");
        return false;
    }
    if (st.st_uid != geteuid () || (st.st_mode & 0077) != 0) {
        if (chmod (staging_dir, 0700) != 0 || lstat (staging_dir, &st) != 0
            || st.st_uid != geteuid () || (st.st_mode & 0077) != 0) {
            set_error (errbuf, errbuf_len, "Staging directory failed ownership/mode check");
            return false;
        }
    }
    return true;
}

static char *stage_passphrase_file (
    const char *user_passphrase_path,
    bool allow_raw_psk,
    const HyprHotspotHelperEnv *env,
    bool *is_raw_psk_out,
    char *errbuf,
    size_t errbuf_len
) {
    int user_fd = open_validated_user_file (
        user_passphrase_path,
        ".passphrase",
        false,
        O_RDONLY,
        false,
        true,
        env,
        errbuf,
        errbuf_len
    );
    if (user_fd < 0) {
        return NULL;
    }

    char buf[HYPR_RAW_PSK_HEX_LEN + 2];
    ssize_t nread = read (user_fd, buf, sizeof (buf));
    close (user_fd);
    if (nread <= 0 || nread > HYPR_RAW_PSK_HEX_LEN) {
        explicit_bzero (buf, sizeof (buf));
        set_error (errbuf, errbuf_len, "Invalid passphrase length");
        return NULL;
    }

    bool is_raw_psk = false;
    if (!hypr_hotspot_validate_passphrase (buf, (size_t) nread, allow_raw_psk, &is_raw_psk)) {
        explicit_bzero (buf, sizeof (buf));
        set_error (errbuf, errbuf_len, "Passphrase contains invalid characters or length");
        return NULL;
    }
    if (is_raw_psk_out != NULL) {
        *is_raw_psk_out = is_raw_psk;
    }

    if (!ensure_staging_dir (env->staging_dir, errbuf, errbuf_len)) {
        explicit_bzero (buf, sizeof (buf));
        return NULL;
    }

    char tmpl[PATH_MAX];
    int n = snprintf (tmpl, sizeof (tmpl), "%s/passphrase.XXXXXX", env->staging_dir);
    if (n <= 0 || (size_t) n >= sizeof (tmpl)) {
        explicit_bzero (buf, sizeof (buf));
        set_error (errbuf, errbuf_len, "Staging path too long");
        return NULL;
    }

    mode_t prev_umask = umask (0077);
    int stage_fd = mkstemp (tmpl);
    umask (prev_umask);
    if (stage_fd < 0) {
        explicit_bzero (buf, sizeof (buf));
        set_error (errbuf, errbuf_len, "Failed to create staged passphrase file");
        return NULL;
    }

    if (fchmod (stage_fd, 0600) != 0) {
        close (stage_fd);
        unlink (tmpl);
        explicit_bzero (buf, sizeof (buf));
        set_error (errbuf, errbuf_len, "Failed to secure staged passphrase file");
        return NULL;
    }

    ssize_t total = 0;
    while (total < nread) {
        ssize_t w = write (stage_fd, buf + total, (size_t) (nread - total));
        if (w <= 0) {
            close (stage_fd);
            unlink (tmpl);
            explicit_bzero (buf, sizeof (buf));
            set_error (errbuf, errbuf_len, "Failed to write staged passphrase file");
            return NULL;
        }
        total += w;
    }
    close (stage_fd);
    explicit_bzero (buf, sizeof (buf));

    char *staged_copy = strdup (tmpl);
    if (staged_copy == NULL) {
        unlink (tmpl);
        set_error (errbuf, errbuf_len, "Out of memory");
        return NULL;
    }
    return staged_copy;
}

typedef struct {
    char **items;
    size_t count;
    size_t cap;
} ArgvBuilder;

static bool argv_push (ArgvBuilder *b, const char *s) {
    if (b->count + 2 > b->cap) {
        size_t new_cap = b->cap == 0 ? 32 : b->cap * 2;
        char **next = realloc (b->items, new_cap * sizeof (char *));
        if (next == NULL) {
            return false;
        }
        b->items = next;
        b->cap = new_cap;
    }
    char *dup = strdup (s);
    if (dup == NULL) {
        return false;
    }
    b->items[b->count++] = dup;
    b->items[b->count] = NULL;
    return true;
}

static void argv_free (ArgvBuilder *b) {
    if (b->items != NULL) {
        for (size_t i = 0; i < b->count; i++) {
            free (b->items[i]);
        }
        free (b->items);
        b->items = NULL;
    }
    b->count = 0;
    b->cap = 0;
}

void hypr_hotspot_exec_plan_clear (HyprHotspotExecPlan *plan, bool unlink_staged_passphrase) {
    if (plan == NULL) {
        return;
    }
    if (plan->argv != NULL) {
        for (size_t i = 0; i < plan->argc; i++) {
            free (plan->argv[i]);
        }
        free (plan->argv);
        plan->argv = NULL;
    }
    plan->argc = 0;
    if (plan->pid_fd >= 0) {
        close (plan->pid_fd);
        plan->pid_fd = -1;
    }
    if (plan->log_fd >= 0) {
        close (plan->log_fd);
        plan->log_fd = -1;
    }
    if (plan->ready_fd >= 0) {
        close (plan->ready_fd);
        plan->ready_fd = -1;
    }
    if (plan->staged_passphrase_path != NULL) {
        if (unlink_staged_passphrase) {
            unlink (plan->staged_passphrase_path);
        }
        free (plan->staged_passphrase_path);
        plan->staged_passphrase_path = NULL;
    }
}

static int plan_stop (
    int argc,
    char *const argv[],
    const HyprHotspotHelperEnv *env,
    HyprHotspotExecPlan *plan,
    char *errbuf,
    size_t errbuf_len
) {
    if (argc != 4 || strcmp (argv[2], "--pid") != 0) {
        set_error (errbuf, errbuf_len, "Usage: hypr-hotspot-helper stop --pid <pid>");
        return 2;
    }

    const char *pid_str = argv[3];
    if (!hypr_hotspot_verify_create_ap_pid (
            env->proc_root, pid_str, env->create_ap_path, errbuf, errbuf_len)) {
        return 1;
    }

    ArgvBuilder out = {0};
    if (!argv_push (&out, env->create_ap_path)
        || !argv_push (&out, "--stop")
        || !argv_push (&out, pid_str)) {
        argv_free (&out);
        set_error (errbuf, errbuf_len, "Out of memory");
        return 1;
    }

    plan->argv = out.items;
    plan->argc = out.count;
    return 0;
}

static int plan_start (
    int argc,
    char *const argv[],
    const HyprHotspotHelperEnv *env,
    HyprHotspotExecPlan *plan,
    char *errbuf,
    size_t errbuf_len
) {
    const char *pidfile = NULL;
    const char *logfile = NULL;
    const char *ready_file = NULL;
    const char *gateway = NULL;
    const char *passphrase_file = NULL;
    const char *security = NULL;
    const char *band = NULL;
    const char *channel_str = NULL;
    const char *ap_iface = NULL;
    const char *uplink_iface = NULL;
    const char *ssid = NULL;
    bool hidden = false;

    for (int i = 2; i < argc; i++) {
        const char *arg = argv[i];
        if (strcmp (arg, "--hidden") == 0) {
            if (hidden) {
                set_error (errbuf, errbuf_len, "Duplicate --hidden flag");
                return 2;
            }
            hidden = true;
            continue;
        }
        if (i + 1 >= argc) {
            set_error (errbuf, errbuf_len, "Missing value for option");
            return 2;
        }
        const char *val = argv[++i];
        const char **slot = NULL;
        if (strcmp (arg, "--pidfile") == 0) slot = &pidfile;
        else if (strcmp (arg, "--logfile") == 0) slot = &logfile;
        else if (strcmp (arg, "--ready-file") == 0) slot = &ready_file;
        else if (strcmp (arg, "--gateway") == 0) slot = &gateway;
        else if (strcmp (arg, "--passphrase-file") == 0) slot = &passphrase_file;
        else if (strcmp (arg, "--security") == 0) slot = &security;
        else if (strcmp (arg, "--band") == 0) slot = &band;
        else if (strcmp (arg, "--channel") == 0) slot = &channel_str;
        else if (strcmp (arg, "--ap-iface") == 0) slot = &ap_iface;
        else if (strcmp (arg, "--uplink-iface") == 0) slot = &uplink_iface;
        else if (strcmp (arg, "--ssid") == 0) slot = &ssid;
        else {
            set_error (errbuf, errbuf_len, "Unrecognized option");
            return 2;
        }

        if (*slot != NULL) {
            set_error (errbuf, errbuf_len, "Duplicate option");
            return 2;
        }
        *slot = val;
    }

    if (pidfile == NULL || logfile == NULL || ready_file == NULL || gateway == NULL
        || security == NULL || band == NULL || channel_str == NULL
        || ap_iface == NULL || uplink_iface == NULL || ssid == NULL) {
        set_error (errbuf, errbuf_len, "Missing required start option");
        return 2;
    }

    if (!hypr_hotspot_validate_gateway (gateway)) {
        set_error (errbuf, errbuf_len, "Invalid RFC1918 gateway IPv4 address");
        return 2;
    }
    int channel = 0;
    if (!hypr_hotspot_validate_channel (band, channel_str, &channel)) {
        set_error (errbuf, errbuf_len, "Invalid frequency band or channel");
        return 2;
    }
    if (!hypr_hotspot_validate_iface (ap_iface)) {
        set_error (errbuf, errbuf_len, "Invalid AP interface name");
        return 2;
    }
    bool no_uplink = strcmp (uplink_iface, "none") == 0;
    if (!no_uplink && !hypr_hotspot_validate_iface (uplink_iface)) {
        set_error (errbuf, errbuf_len, "Invalid uplink interface name");
        return 2;
    }
    if (!hypr_hotspot_validate_ssid (ssid)) {
        set_error (errbuf, errbuf_len, "Invalid SSID length");
        return 2;
    }

    bool is_open = strcmp (security, "none") == 0;
    bool is_wpa2 = strcmp (security, "wpa2") == 0;
    bool is_wpa3 = strcmp (security, "wpa3") == 0;
    if (!is_open && !is_wpa2 && !is_wpa3) {
        set_error (errbuf, errbuf_len, "Invalid security mode");
        return 2;
    }
    if (is_open && passphrase_file != NULL) {
        set_error (errbuf, errbuf_len, "Passphrase file is not allowed when security is none");
        return 2;
    }
    if (!is_open && passphrase_file == NULL) {
        set_error (errbuf, errbuf_len, "Passphrase file is required for secured hotspot");
        return 2;
    }

    plan->pid_fd = open_validated_user_file (
        pidfile, ".pid", false, O_WRONLY, true, false, env, errbuf, errbuf_len);
    if (plan->pid_fd < 0) {
        return 1;
    }

    plan->log_fd = open_validated_user_file (
        logfile, ".log", true, O_WRONLY | O_APPEND, true, false, env, errbuf, errbuf_len);
    if (plan->log_fd < 0) {
        return 1;
    }

    plan->ready_fd = open_validated_user_file (
        ready_file, ".ready", false, O_WRONLY, true, false, env, errbuf, errbuf_len);
    if (plan->ready_fd < 0) {
        return 1;
    }

    if (!clear_cloexec (plan->pid_fd)
        || !clear_cloexec (plan->log_fd)
        || !clear_cloexec (plan->ready_fd)) {
        set_error (errbuf, errbuf_len, "Failed to prepare runtime file descriptors");
        return 1;
    }

    bool is_raw_psk = false;
    if (passphrase_file != NULL) {
        plan->staged_passphrase_path = stage_passphrase_file (
            passphrase_file, is_wpa2, env, &is_raw_psk, errbuf, errbuf_len);
        if (plan->staged_passphrase_path == NULL) {
            return 1;
        }
    }

    char pid_fd_str[16];
    char log_fd_str[16];
    char ready_fd_str[16];
    char channel_buf[16];
    snprintf (pid_fd_str, sizeof (pid_fd_str), "%d", plan->pid_fd);
    snprintf (log_fd_str, sizeof (log_fd_str), "%d", plan->log_fd);
    snprintf (ready_fd_str, sizeof (ready_fd_str), "%d", plan->ready_fd);
    snprintf (channel_buf, sizeof (channel_buf), "%d", channel);

    ArgvBuilder out = {0};
    bool ok = argv_push (&out, env->create_ap_path)
        && argv_push (&out, "--daemon")
        && argv_push (&out, "--pidfile-fd") && argv_push (&out, pid_fd_str)
        && argv_push (&out, "--logfile-fd") && argv_push (&out, log_fd_str)
        && argv_push (&out, "--ready-fd") && argv_push (&out, ready_fd_str)
        && argv_push (&out, "-g") && argv_push (&out, gateway);

    if (ok && plan->staged_passphrase_path != NULL) {
        ok = argv_push (&out, "--passphrase-file") && argv_push (&out, plan->staged_passphrase_path);
    }
    if (ok && is_raw_psk) {
        ok = argv_push (&out, "--psk");
    }
    if (ok && is_wpa3) {
        ok = argv_push (&out, "-w") && argv_push (&out, "3");
    }
    if (ok) {
        ok = argv_push (&out, "--freq-band") && argv_push (&out, band);
    }
    if (ok && hidden) {
        ok = argv_push (&out, "--hidden");
    }
    if (ok) {
        ok = argv_push (&out, "-c") && argv_push (&out, channel_buf);
    }
    if (ok && no_uplink) {
        ok = argv_push (&out, "-m") && argv_push (&out, "none")
            && argv_push (&out, "--") && argv_push (&out, ap_iface);
    } else if (ok) {
        ok = argv_push (&out, "--") && argv_push (&out, ap_iface) && argv_push (&out, uplink_iface);
    }
    if (ok) {
        ok = argv_push (&out, ssid);
    }

    if (!ok) {
        argv_free (&out);
        set_error (errbuf, errbuf_len, "Out of memory");
        return 1;
    }

    plan->argv = out.items;
    plan->argc = out.count;
    return 0;
}

int hypr_hotspot_helper_plan_exec (
    int argc,
    char *const argv[],
    const HyprHotspotHelperEnv *env,
    HyprHotspotExecPlan *plan,
    char *errbuf,
    size_t errbuf_len
) {
    if (plan == NULL || env == NULL || env->create_ap_path == NULL || *env->create_ap_path != '/') {
        set_error (errbuf, errbuf_len, "Invalid helper environment");
        return 1;
    }
    plan->argv = NULL;
    plan->argc = 0;
    plan->pid_fd = -1;
    plan->log_fd = -1;
    plan->ready_fd = -1;
    plan->staged_passphrase_path = NULL;

    if (argc < 2) {
        set_error (errbuf, errbuf_len, "Usage: hypr-hotspot-helper <start|stop> [options]");
        return 2;
    }

    int rc;
    if (strcmp (argv[1], "start") == 0) {
        rc = plan_start (argc, argv, env, plan, errbuf, errbuf_len);
    } else if (strcmp (argv[1], "stop") == 0) {
        rc = plan_stop (argc, argv, env, plan, errbuf, errbuf_len);
    } else {
        set_error (errbuf, errbuf_len, "Unknown subcommand (expected start or stop)");
        rc = 2;
    }

    if (rc != 0) {
        hypr_hotspot_exec_plan_clear (plan, true);
    }
    return rc;
}
