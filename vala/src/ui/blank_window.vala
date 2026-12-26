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

// SPDX-License-Identifier: GPL-3.0-or-later
//
// Portions of this file are adapted from SwayNotificationCenter:
// https://github.com/ErikReider/SwayNotificationCenter
// Original license: GPL-3.0

using Constants;
using Gtk;
using Gdk;
using GtkLayerShell;

[CCode (cname = "gtk_style_context_add_provider_for_display", cheader_filename = "gtk/gtk.h")]
private extern void blank_window_style_provider_add_for_display (
    Gdk.Display display,
    Gtk.StyleProvider provider,
    uint priority
);

public class BlankWindow : Gtk.ApplicationWindow {
    private static Gtk.CssProvider? shared_css_provider = null;
    private static bool shared_css_registered = false;

    private Gtk.Box click_surface;
    private Gtk.GestureClick blank_window_gesture;

    private static void ensure_shared_css_provider () {
        if (shared_css_registered) {
            return;
        }
        var display = Gdk.Display.get_default ();
        if (display == null) {
            return;
        }
        shared_css_provider = new Gtk.CssProvider ();
        shared_css_provider.load_from_string (
            "blankwindow, blankwindow.background, .blank-window, .blank-window-surface {"
            + "background-color: transparent;"
            + "background-image: none;"
            + "background: transparent;"
            + "border: none;"
            + "box-shadow: none;"
            + "}"
        );
        blank_window_style_provider_add_for_display (
            display,
            shared_css_provider,
            // Beat ~/.config/gtk-4.0/gtk.css (STYLE_PROVIDER_PRIORITY_USER = 800)
            // so user GTK themes styling .background cannot make the overlay opaque.
            Gtk.STYLE_PROVIDER_PRIORITY_USER + 1
        );
        shared_css_registered = true;
    }

    public BlankWindow (NetworkManager app, Gdk.Monitor monitor, GtkLayerShell.Layer layer) {
        Object (application: app, css_name: "blankwindow");

        Gdk.Rectangle monitor_geometry = monitor.get_geometry ();

        set_decorated (false);
        set_resizable (false);
        set_focusable (false);
        set_default_size (monitor_geometry.width, monitor_geometry.height);
        set_size_request (monitor_geometry.width, monitor_geometry.height);

        click_surface = new Gtk.Box (Gtk.Orientation.VERTICAL, MainWindowUiMetrics.SPACING_NONE);
        click_surface.set_hexpand (true);
        click_surface.set_vexpand (true);
        click_surface.set_can_target (true);
        click_surface.set_sensitive (true);
        click_surface.add_css_class (MainWindowCssClasses.BLANK_WINDOW_SURFACE);
        set_child (click_surface);

        blank_window_gesture = new Gtk.GestureClick ();
        ((Gtk.Widget) this).add_controller (blank_window_gesture);

        blank_window_gesture.touch_only = false;
        blank_window_gesture.exclusive = true;
        blank_window_gesture.button = Gdk.BUTTON_PRIMARY;
        blank_window_gesture.propagation_phase = Gtk.PropagationPhase.BUBBLE;

        blank_window_gesture.pressed.connect ((n_press, x, y) => {
            app.request_dismiss_from_overlay ();
        });

        GtkLayerShell.init_for_window (this);
        GtkLayerShell.set_namespace (this, "hypr-network-manager-dismiss");
        GtkLayerShell.set_layer (this, layer);
        GtkLayerShell.set_monitor (this, monitor);
        GtkLayerShell.set_anchor (this, GtkLayerShell.Edge.TOP, true);
        GtkLayerShell.set_anchor (this, GtkLayerShell.Edge.RIGHT, true);
        GtkLayerShell.set_anchor (this, GtkLayerShell.Edge.BOTTOM, true);
        GtkLayerShell.set_anchor (this, GtkLayerShell.Edge.LEFT, true);
        GtkLayerShell.set_margin (this, GtkLayerShell.Edge.TOP, 0);
        GtkLayerShell.set_margin (this, GtkLayerShell.Edge.RIGHT, 0);
        GtkLayerShell.set_margin (this, GtkLayerShell.Edge.BOTTOM, 0);
        GtkLayerShell.set_margin (this, GtkLayerShell.Edge.LEFT, 0);
        GtkLayerShell.set_keyboard_mode (this, GtkLayerShell.KeyboardMode.NONE);
        GtkLayerShell.set_exclusive_zone (this, -1);

        add_css_class (MainWindowCssClasses.BLANK_WINDOW);
        ensure_shared_css_provider ();
    }

    protected override void snapshot (Gtk.Snapshot snapshot) {
        Gdk.RGBA color = Gdk.RGBA () {
            red = 0,
            green = 0,
            blue = 0,
            alpha = 0,
        };
        snapshot.append_color (color, Graphene.Rect.zero ());
        base.snapshot (snapshot);
    }
}
