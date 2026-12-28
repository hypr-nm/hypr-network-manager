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
using Gtk;
using Gdk;

[CCode (cname = "gtk_style_context_add_provider_for_display", cheader_filename = "gtk/gtk.h")]
private extern void gtk_style_provider_add_for_display (
    Gdk.Display display,
    Gtk.StyleProvider provider,
    uint priority
);

[CCode (cname = "gtk_style_context_remove_provider_for_display", cheader_filename = "gtk/gtk.h")]
private extern void gtk_style_provider_remove_for_display (
    Gdk.Display display,
    Gtk.StyleProvider provider
);

public class NetworkManager : Gtk.Application {
    private AppConfig config;
    private MainWindow? window;
    private GenericArray<BlankWindow> dismiss_overlays = new GenericArray<BlankWindow> ();
    private bool is_daemon;
    private bool initial_activation_skipped = false;
    private Gtk.CssProvider? current_css_provider = null;

    public NetworkManager (AppConfig config, bool daemon_mode) {
        Object (application_id: "yeab212.hypr-network-manager");
        this.config = config;
        this.is_daemon = daemon_mode;
    }

    private void debug_log (string message) {
        log_debug ("app", message);
    }

    private string get_local_base_css_path () {
        return Path.build_filename (
            Environment.get_user_config_dir (),
            "hypr-network-manager",
            "themes",
            "base.css"
        );
    }

    private string get_system_base_css_path () {
        return Path.build_filename (
            "/etc",
            "xdg",
            "hypr-network-manager",
            "themes",
            "base.css"
        );
    }

    private string get_bundled_base_css_path () {
        return Path.build_filename (Environment.get_current_dir (), "themes", "base.css");
    }

    private string? resolve_base_css_path () {
        string local_css = get_local_base_css_path ();
        if (FileUtils.test (local_css, FileTest.EXISTS)) {
            return local_css;
        }

        foreach (unowned string sys_dir in Environment.get_system_config_dirs ()) {
            string candidate = Path.build_filename (
                sys_dir,
                "hypr-network-manager",
                "themes",
                "base.css"
            );
            if (FileUtils.test (candidate, FileTest.EXISTS)) {
                return candidate;
            }
        }

        string system_css = get_system_base_css_path ();
        if (FileUtils.test (system_css, FileTest.EXISTS)) {
            return system_css;
        }

        string bundled_css = get_bundled_base_css_path ();
        if (FileUtils.test (bundled_css, FileTest.EXISTS)) {
            return bundled_css;
        }

        return null;
    }

    private string inline_css_imports (string file_path, int depth = 0, HashTable<string, bool>? visited = null) {
        if (depth > 20) {
            log_warn ("app", "inline_css_imports: Max recursion depth reached at " + file_path);
            return "";
        }

        var _visited = visited ?? new HashTable<string, bool> (str_hash, str_equal);
        if (_visited.contains (file_path)) {
            log_warn ("app", "inline_css_imports: Circular import detected at " + file_path);
            return "";
        }
        _visited.insert (file_path, true);

        string content = "";
        if (file_path.has_prefix ("resource:///")) {
            try {
                Bytes bytes = resources_lookup_data (file_path.substring (11), ResourceLookupFlags.NONE);
                if (bytes != null) {
                    content = (string) bytes.get_data ();
                }
            } catch (Error e) {
                log_warn ("app", "inline_css_imports: Failed to load resource " + file_path);
            }
        } else {
            try {
                // Ensure the path is absolute to prevent arbitrary directory traversal from CWD
                string abs_path = Path.is_absolute (file_path) ? file_path : Path.build_filename (
                    Environment.get_current_dir (), file_path);

                // Add an arbitrary sanity limit to the file size (e.g. 5MB)
                var file = File.new_for_path (abs_path);
                var info = file.query_info (FileAttribute.STANDARD_SIZE, FileQueryInfoFlags.NONE, null);
                if (info.get_size () > 5 * 1024 * 1024) {
                    log_warn ("app", "inline_css_imports: File too large " + abs_path);
                    return "";
                }

                FileUtils.get_contents (abs_path, out content);
            } catch (Error e) {
                log_warn ("app", "inline_css_imports: Failed to load file " + file_path);
            }
        }

        if (content == "") {
            return "";
        }

        try {
            var regex = new Regex ("@import\\s+(?:url\\([\"']?([^\"']+)[\"']?\\)|[\"']([^\"']+)[\"'])\\s*;");
            return regex.replace_eval (content, content.length, 0, 0, (match_info, result) => {
                string import_target = match_info.fetch (1);
                if (import_target == null || import_target == "") {
                     import_target = match_info.fetch (2);
                }

                if (import_target == null || import_target == "") {
                    return false;
                }

                string target_path = "";

                bool is_core = import_target == "structure.css"
                    || import_target.has_suffix ("/structure.css")
                    || import_target == "core-components.css"
                    || import_target.has_suffix ("/core-components.css");

                if (is_core) {
                    debug_log (
                    "inline_css_imports: ignoring core import %s because core styles are loaded.".printf (
                        import_target));
                    return false;
                }

                if (import_target.has_prefix ("resource:///")) {
                    target_path = import_target;
                } else if (Path.is_absolute (import_target)) {
                    target_path = import_target;
                } else {
                    string dir = "";
                    if (file_path.has_prefix ("resource:///")) {
                        int last_slash = file_path.last_index_of ("/");
                        if (last_slash >= 0) {
                            dir = file_path.substring (0, last_slash);
                        } else {
                            dir = "resource:///";
                        }
                    } else {
                        dir = Path.get_dirname (file_path);
                    }
                    target_path = Path.build_filename (dir, import_target);
                }

                string inlined = inline_css_imports (target_path, depth + 1, _visited);
                result.append (inlined);
                return false;
            });
        } catch (Error e) {
            return content;
        }
    }

    private bool load_css_from_string (string css_data, uint priority) {
        var provider = new Gtk.CssProvider ();
        provider.load_from_string (css_data);
        var display = Gdk.Display.get_default ();
        if (display == null) {
            return false;
        }

        if (current_css_provider != null) {
            gtk_style_provider_remove_for_display (display, current_css_provider);
        }
        current_css_provider = provider;

        gtk_style_provider_add_for_display (display, provider, priority);
        log_info ("app", "load_theme_css: loaded and inlined stylesheet successfully");
        return true;
    }

    private void load_theme_css (bool force_reload = false) {
        string? css_path = resolve_base_css_path ();

        var master_builder = new StringBuilder ();

        master_builder.append (inline_css_imports (
            "resource:///yeab212/hypr-network-manager/styles/structure.css"));
        master_builder.append (inline_css_imports (
            "resource:///yeab212/hypr-network-manager/styles/core-components.css"));
        master_builder.append (inline_css_imports (
            "resource:///yeab212/hypr-network-manager/styles/default-theme-tokens.css"));
        master_builder.append (inline_css_imports (
            "resource:///yeab212/hypr-network-manager/styles/default-theme-overrides.css"));

        if (css_path != null) {
            master_builder.append (inline_css_imports (css_path));
        } else {
            log_info (
                "app",
                "load_theme_css: no external stylesheet found; using embedded default theme"
            );
        }

        string inlined_css = master_builder.str;
        if (inlined_css == "") {
            log_warn ("app", "load_theme_css: resolved stylesheet is empty; outcome=skipping");
            return;
        }

        if (!load_css_from_string (inlined_css, Gtk.STYLE_PROVIDER_PRIORITY_USER)) {
            log_warn ("app", "load_theme_css: failed to apply inlined stylesheet; outcome=continuing");
        }
    }

    private void register_app_icon_resources () {
        var display = Gdk.Display.get_default ();
        if (display == null) {
            return;
        }

        var icon_theme = Gtk.IconTheme.get_for_display (display);
        icon_theme.add_resource_path ("/yeab212/hypr-network-manager/icons/hicolor/symbolic/actions");
    }

    private void hide_dismiss_overlays () {
        for (uint i = 0; i < dismiss_overlays.length; i++) {
            dismiss_overlays[i].close ();
        }
        dismiss_overlays.remove_range (0, dismiss_overlays.length);
    }

    private void show_dismiss_overlays () {
        if (window == null || !window.is_layer_shell_active) {
            return;
        }

        hide_dismiss_overlays ();

        var display = Gdk.Display.get_default ();
        if (display == null) {
            return;
        }

        var monitors = display.get_monitors ();
        uint count = monitors.get_n_items ();
        for (uint i = 0; i < count; i++) {
            var monitor = monitors.get_item (i) as Gdk.Monitor;
            if (monitor == null) {
                continue;
            }
            var overlay = new BlankWindow (this, monitor, window.current_layer_mode);
            dismiss_overlays.add (overlay);
            overlay.present ();
        }
    }

    private void present_main_window () {
        if (window == null) {
            return;
        }

        // Map dismiss overlays strictly before MainWindow so compositors
        // (including Hyprland 0.57+ reverse-order hit-testing and wlroots)
        // stack MainWindow above BlankWindow within the same layer.
        show_dismiss_overlays ();
        window.present ();
    }

    public void request_dismiss_from_overlay () {
        if (window == null) {
            return;
        }
        if (window.has_active_transient_surfaces ()) {
            debug_log ("request_dismiss_from_overlay: ignoring click while transient surface is active");
            return;
        }
        request_close ();
    }

    public void request_close () {
        if (window != null) {
            window.close ();
        }
    }

    protected override void startup () {
        base.startup ();
        // Keep the primary process resident after its window is hidden.
        this.hold ();

        var quit_action = new SimpleAction ("quit", null);
        quit_action.activate.connect (() => {
            log_info ("app", "quit_action: received; exiting");
            this.quit ();
        });
        this.add_action (quit_action);
    }

    protected override void activate () {
        if (window != null) {
            if (window.visible) {
                request_close ();
            } else {
                load_theme_css (true);
                window.prepare_for_presentation ();
                present_main_window ();
            }
            return;
        }

        register_app_icon_resources ();
        load_theme_css (true);

        try {
            window = new MainWindow (
                this,
                config
            );
        } catch (Error e) {
            log_error ("app", "window_init: failed to initialize network manager client error=" + e.message);
            quit ();
            return;
        }
        window.close_request.connect (() => {
            hide_dismiss_overlays ();

            // Conceal the window without terminating the resident application.
            window.visible = false;
            return true;
        });
        window.unmap.connect (() => {
            hide_dismiss_overlays ();
        });

        if (is_daemon && !initial_activation_skipped) {
            initial_activation_skipped = true;
            // Load application logic in background to pre-warm the rendering pipeline
            // but keep the window totally hidden untoggled!
            return;
        }

        present_main_window ();
    }
}
