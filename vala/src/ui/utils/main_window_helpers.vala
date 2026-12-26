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

namespace MainWindowHelpers {
    public Gtk.Button build_back_button () {
        var back_btn = new Gtk.Button ();
        back_btn.add_css_class (MainWindowCssClasses.NAV_BACK);
        back_btn.add_css_class (MainWindowCssClasses.BUTTON);

        var content = new Gtk.Box (Gtk.Orientation.HORIZONTAL, MainWindowUiMetrics.SPACING_TOOLBAR);
        var icon = new Gtk.Image.from_icon_name ("go-previous-symbolic");
        icon.add_css_class (MainWindowCssClasses.ICON_SIZE_14);
        icon.add_css_class (MainWindowCssClasses.ICON_SIZE);
        icon.add_css_class (MainWindowCssClasses.BACK_ICON);

        var label = new Gtk.Label (_("Back"));
        label.add_css_class (MainWindowCssClasses.BACK_LABEL);

        content.append (icon);
        content.append (label);
        back_btn.set_child (content);

        return back_btn;
    }

    public void sync_password_visibility_icon (Gtk.Entry entry) {
        bool reveal = entry.get_visibility ();
        MainWindowIconResources.set_password_visibility_icon (entry, reveal);
        entry.set_icon_tooltip_text (
            Gtk.EntryIconPosition.SECONDARY,
            reveal ? _("Hide password") : _("Show password")
        );
    }

    public void clear_listbox (Gtk.ListBox? listbox) {
        if (listbox == null) {
            return;
        }

        Gtk.Widget? child = listbox.get_first_child ();
        while (child != null) {
            Gtk.Widget? next = child.get_next_sibling ();
            listbox.remove (child);
            child = next;
        }
    }

    public void clear_box (Gtk.Box? box) {
        if (box == null) {
            return;
        }

        Gtk.Widget? child = box.get_first_child ();
        while (child != null) {
            Gtk.Widget? next = child.get_next_sibling ();
            box.remove (child);
            child = next;
        }
    }

    public static Gtk.Widget build_details_row (string? key, string? value) {
        var content = new Gtk.Box (Gtk.Orientation.HORIZONTAL, MainWindowUiMetrics.SPACING_INFO_GROUP);
        content.add_css_class (MainWindowCssClasses.DETAILS_ITEM);
        content.add_css_class (MainWindowCssClasses.DETAILS_ROW);

        string key_text = display_text_or_na (key);
        string value_text = display_text_or_na (value);

        var key_label = new Gtk.Label (key_text);
        key_label.set_xalign (0.0f);
        key_label.set_halign (Gtk.Align.START);
        key_label.set_valign (Gtk.Align.CENTER);
        key_label.set_hexpand (true);
        key_label.add_css_class (MainWindowCssClasses.DETAILS_ITEM_KEY);
        key_label.add_css_class (MainWindowCssClasses.DETAILS_KEY);

        var value_label = new Gtk.Label (value_text);
        value_label.set_xalign (1.0f);
        value_label.set_halign (Gtk.Align.END);
        value_label.set_valign (Gtk.Align.CENTER);
        value_label.set_wrap (true);
        value_label.set_max_width_chars (30);
        value_label.add_css_class (MainWindowCssClasses.DETAILS_ITEM_VALUE);
        value_label.add_css_class (MainWindowCssClasses.DETAILS_VALUE);

        content.append (key_label);
        content.append (value_label);

        // Keep the public component base on the node that owns the visible row
        // surface. This lets `.nm-data-row { --nm-data-row-*: ...; }` scope the
        // internal ListBoxRow adapter without relying on tokens flowing upward
        // from a child content box.
        var row = new Gtk.ListBoxRow ();
        row.set_selectable (false);
        row.add_css_class (MainWindowCssClasses.DATA_ROW);
        row.set_child (content);
        return row;
    }
public Gtk.Widget build_details_section (string title, out Gtk.ListBox rows_container) {
    var section = new Gtk.Box (Gtk.Orientation.VERTICAL, MainWindowUiMetrics.SPACING_TOOLBAR);
    section.add_css_class (MainWindowCssClasses.SECTION);
    section.add_css_class (MainWindowCssClasses.DETAILS_SECTION);

    var heading = new Gtk.Label (title);
    heading.set_xalign (0.0f);
    heading.set_hexpand (true);
    heading.add_css_class (MainWindowCssClasses.DETAILS_GROUP_TITLE);
    section.append (heading);

    rows_container = new Gtk.ListBox ();
    rows_container.set_selection_mode (Gtk.SelectionMode.NONE);
    rows_container.add_css_class ("boxed-list");
    rows_container.add_css_class (MainWindowCssClasses.DATA_LIST);
    rows_container.add_css_class (MainWindowCssClasses.DETAILS_ROWS);
    section.append (rows_container);

    return section;
}

public Gtk.Box build_collapsible_section (
    string title,
    out Gtk.Box content_box,
    int spacing = 0,
    string? extra_class = null,
    bool initially_expanded = true
) {
    bool has_extra = extra_class != null && extra_class != "";

    var container = new Gtk.Box (Gtk.Orientation.VERTICAL, spacing);
    container.add_css_class (MainWindowCssClasses.SECTION);
    container.add_css_class (MainWindowCssClasses.EDIT_COLLAPSIBLE);
    if (has_extra) {
        container.add_css_class (extra_class);
    }

    var toggle_button = new Gtk.Button ();
    toggle_button.set_has_frame (false);
    toggle_button.set_halign (Gtk.Align.FILL);
    toggle_button.set_hexpand (true);
    toggle_button.add_css_class (MainWindowCssClasses.EDIT_SECTION_TOGGLE);
    if (has_extra) {
        toggle_button.add_css_class (extra_class + "-toggle");
    }

    var toggle_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, MainWindowUiMetrics.SPACING_HEADER);
    toggle_row.set_halign (Gtk.Align.FILL);
    toggle_row.set_hexpand (true);
    toggle_row.add_css_class (MainWindowCssClasses.EDIT_SECTION_TOGGLE_ROW);

    var toggle_icon = new Gtk.Image ();
    MainWindowIconResources.set_expand_indicator_icon (toggle_icon, false);
    toggle_icon.add_css_class (MainWindowCssClasses.EDIT_SECTION_TOGGLE_ICON);
    if (has_extra) {
        toggle_icon.add_css_class (extra_class + "-toggle-icon");
    }
    toggle_row.append (toggle_icon);

    var toggle_label = new Gtk.Label (title);
    toggle_label.set_xalign (0.0f);
    toggle_label.set_hexpand (true);
    toggle_label.add_css_class (MainWindowCssClasses.EDIT_SECTION_TOGGLE_LABEL);
    if (has_extra) {
        toggle_label.add_css_class (extra_class + "-toggle-label");
    }
    toggle_row.append (toggle_label);

    toggle_button.set_child (toggle_row);
    container.append (toggle_button);

    content_box = new Gtk.Box (Gtk.Orientation.VERTICAL, MainWindowUiMetrics.SPACING_HEADER);
    content_box.add_css_class (MainWindowCssClasses.EDIT_SECTION_CONTENT);
    if (has_extra) {
        content_box.add_css_class (extra_class + "-content");
    }

    var content_revealer = new Gtk.Revealer ();
    content_revealer.set_transition_type (Gtk.RevealerTransitionType.SLIDE_DOWN);
    content_revealer.set_transition_duration (MainWindowUiMetrics.TRANSITION_REVEALER_MS);
    content_revealer.add_css_class (MainWindowCssClasses.EDIT_SECTION_REVEALER);
    if (has_extra) {
        content_revealer.add_css_class (extra_class + "-revealer");
    }
    content_revealer.set_child (content_box);
    container.append (content_revealer);

    set_collapsible_state (container, toggle_button, content_revealer, toggle_icon, initially_expanded);

    toggle_button.clicked.connect (() => {
        bool expanded = !content_revealer.get_reveal_child ();
        set_collapsible_state (container, toggle_button, content_revealer, toggle_icon, expanded);
    });

    return container;
}

public void set_collapsible_state (
    Gtk.Box container,
    Gtk.Button toggle_button,
    Gtk.Revealer content_revealer,
    Gtk.Image toggle_icon,
    bool expanded
) {
    content_revealer.set_reveal_child (expanded);
    MainWindowIconResources.set_expand_indicator_icon (toggle_icon, expanded);
    if (expanded) {
        container.add_css_class (MainWindowCssClasses.IS_EXPANDED);
        container.remove_css_class (MainWindowCssClasses.IS_COLLAPSED);
        toggle_button.set_tooltip_text (_("Collapse section"));
    } else {
        container.add_css_class (MainWindowCssClasses.IS_COLLAPSED);
        container.remove_css_class (MainWindowCssClasses.IS_EXPANDED);
        toggle_button.set_tooltip_text (_("Expand section"));
    }
}
}
