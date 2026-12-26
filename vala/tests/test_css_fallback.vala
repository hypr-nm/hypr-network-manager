/*
 * Copyright (C) 2026 hypr-network-manager Developers
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 */

using GLib;
using Gtk;

private const string RESOURCE_PREFIX =
    "/yeab212/hypr-network-manager/styles/";

private static string? themes_dir_path = null;

private string read_style_resource (string filename) {
    try {
        Bytes bytes = resources_lookup_data (
            RESOURCE_PREFIX + filename,
            ResourceLookupFlags.NONE
        );
        return (string) bytes.get_data ();
    } catch (Error e) {
        Test.message ("Missing style resource %s: %s", filename, e.message);
        assert_not_reached ();
    }
}

private void test_embedded_default_theme () {
    string[] layers = {
        "structure.css",
        "core-components.css",
        "default-theme-tokens.css",
        "default-theme-overrides.css"
    };
    var css = new StringBuilder ();

    foreach (unowned string layer in layers) {
        string contents = read_style_resource (layer);
        assert (contents.strip () != "");
        css.append (contents);
        css.append_c ('\n');
    }

    bool parse_failed = false;
    var provider = new Gtk.CssProvider ();
    provider.parsing_error.connect ((section, error) => {
        parse_failed = true;
        Test.message ("Embedded fallback CSS failed to parse: %s", error.message);
    });
    provider.load_from_string (css.str);

    assert (!parse_failed);
}

private string inline_css_for_headless (string path) {
    string contents;
    try {
        FileUtils.get_contents (path, out contents);
    } catch (FileError e) {
        Test.message ("Could not read theme CSS %s: %s", path, e.message);
        assert_not_reached ();
    }

    string dir = Path.get_dirname (path);
    var out_css = new StringBuilder ();
    foreach (unowned string line in contents.split ("\n")) {
        string trimmed = line.strip ();
        if (trimmed.has_prefix ("@import url(\"") && trimmed.has_suffix ("\");")) {
            string rel = trimmed.substring (13, trimmed.length - 16);
            out_css.append (inline_css_for_headless (Path.build_filename (dir, rel)));
            out_css.append_c ('\n');
            continue;
        }
        // GTK's -gtk-icontheme() parser requires a live Gdk.Display.
        if (trimmed.contains ("-gtk-icontheme(")) {
            out_css.append ("  -gtk-icon-source: none;\n");
            continue;
        }
        out_css.append (line);
        out_css.append_c ('\n');
    }
    return out_css.str;
}

private void assert_css_file_parses (string path) {
    assert (FileUtils.test (path, FileTest.IS_REGULAR));
    bool parse_failed = false;
    var provider = new Gtk.CssProvider ();
    provider.parsing_error.connect ((section, error) => {
        parse_failed = true;
        Test.message ("Theme CSS %s failed to parse: %s", path, error.message);
    });
    if (Gdk.Display.get_default () != null) {
        provider.load_from_path (path);
    } else {
        provider.load_from_string (inline_css_for_headless (path));
    }
    assert (!parse_failed);
}

private void test_bundled_themes_parse () {
    assert (themes_dir_path != null);
    string[] theme_files = {
        "base.css",
        "default/base.css",
        "modern/base.css",
        "nord/base.css",
        "nord/tokens-storm.css",
        "catppuccin/base.css"
    };
    foreach (unowned string rel in theme_files) {
        assert_css_file_parses (Path.build_filename (themes_dir_path, rel));
    }
}

int main (string[] args) {
    for (int i = 1; i < args.length; i++) {
        if (!args[i].has_prefix ("-")) {
            themes_dir_path = args[i];
            break;
        }
    }
    Gtk.init_check ();
    Test.init (ref args);
    Test.add_func ("/css/embedded-default-theme", test_embedded_default_theme);
    if (themes_dir_path != null) {
        Test.add_func ("/css/bundled-themes-parse", test_bundled_themes_parse);
    }
    return Test.run ();
}
