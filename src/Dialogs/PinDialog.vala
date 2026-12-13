/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

public class SwitchboardPlugUserAccounts.PinDialog : Granite.Dialog {
    public unowned Act.User user { get; construct; }
    public signal void pin_set ();

    private Gtk.PasswordEntry password_entry;
    private Gtk.PasswordEntry pin_entry;
    private Gtk.PasswordEntry confirm_entry;
    private Gtk.Label error_label;
    private Gtk.Widget save_button;
    private bool saving = false;

    public PinDialog (Gtk.Window parent, Act.User user) {
        Object (
            transient_for: parent,
            user: user
        );
    }

    construct {
        password_entry = new Gtk.PasswordEntry () { show_peek_icon = true };
        pin_entry = new Gtk.PasswordEntry () { show_peek_icon = true };
        confirm_entry = new Gtk.PasswordEntry () { show_peek_icon = true };

        var explanation = new Gtk.Label (_("Unlock this computer with 4 to 12 digits instead of your password. The PIN only works on this computer, and your password keeps working.")) {
            wrap = true,
            max_width_chars = 40,
            xalign = 0,
            margin_bottom = 12
        };

        error_label = new Gtk.Label ("") {
            wrap = true,
            max_width_chars = 40,
            xalign = 0,
            visible = false
        };
        error_label.add_css_class (Granite.CssClass.ERROR);

        var form_box = new Gtk.Box (VERTICAL, 3) {
            margin_start = 12,
            margin_end = 12,
            valign = START,
            vexpand = true
        };
        form_box.append (explanation);
        form_box.append (new Granite.HeaderLabel (_("Current Password")) { mnemonic_widget = password_entry });
        form_box.append (password_entry);
        form_box.append (new Granite.HeaderLabel (_("PIN")) { mnemonic_widget = pin_entry });
        form_box.append (pin_entry);
        form_box.append (new Granite.HeaderLabel (_("Confirm PIN")) { mnemonic_widget = confirm_entry });
        form_box.append (confirm_entry);
        form_box.append (error_label);

        modal = true;
        default_width = 350;
        get_content_area ().append (form_box);

        add_button (_("Cancel"), Gtk.ResponseType.CANCEL);
        save_button = add_button (_("Set PIN"), Gtk.ResponseType.OK);
        save_button.add_css_class (Granite.CssClass.SUGGESTED);
        set_default_response (Gtk.ResponseType.OK);

        foreach (var entry in new Gtk.PasswordEntry[] { password_entry, pin_entry, confirm_entry }) {
            entry.changed.connect (validate);
            entry.activate.connect (() => {
                if (save_button.sensitive) {
                    response (Gtk.ResponseType.OK);
                }
            });
        }

        validate ();

        response.connect ((response_id) => {
            if (response_id == Gtk.ResponseType.OK) {
                save.begin ();
            } else {
                destroy ();
            }
        });
    }

    private static bool is_digits (string text) {
        for (int i = 0; i < text.length; i++) {
            if (!text[i].isdigit ()) {
                return false;
            }
        }

        return true;
    }

    private void validate () {
        var pin = pin_entry.text;
        string? problem = null;
        if (!is_digits (pin) || pin.length > 12) {
            problem = _("A PIN is 4 to 12 digits.");
        } else if (pin.length >= 4 && confirm_entry.text.length >= pin.length && confirm_entry.text != pin) {
            problem = _("The PINs do not match.");
        }

        show_error (problem);
        save_button.sensitive = !saving && password_entry.text != "" && pin.length >= 4 && pin.length <= 12
            && is_digits (pin) && confirm_entry.text == pin;
    }

    private void show_error (string? text) {
        error_label.label = text ?? "";
        error_label.visible = text != null;
    }

    private async void save () {
        saving = true;
        save_button.sensitive = false;

        var result = yield Pin.enroll (user.get_user_name (), password_entry.text, pin_entry.text);
        saving = false;

        if (result == "ok") {
            pin_set ();
            destroy ();
            return;
        }

        validate ();
        switch (result) {
            case "wrong-password":
                show_error (_("That is not your password."));
                break;
            case "weak-pin":
                show_error (_("Choose a PIN that is harder to guess."));
                break;
            case "password-too-long":
                show_error (_("Your password is too long to be used with a PIN."));
                break;
            default:
                show_error (_("The PIN could not be set up."));
                break;
        }
    }
}
