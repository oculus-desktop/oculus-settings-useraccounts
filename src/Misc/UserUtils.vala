/*
* Copyright (c) 2014-2017 elementary LLC. (https://elementary.io)
*
* This program is free software; you can redistribute it and/or
* modify it under the terms of the GNU General Public
* License as published by the Free Software Foundation; either
* version 3 of the License, or (at your option) any later version.
*
* This program is distributed in the hope that it will be useful,
* but WITHOUT ANY WARRANTY; without even the implied warranty of
* MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
* General Public License for more details.
*
* You should have received a copy of the GNU General Public
* License along with this program; if not, write to the
* Free Software Foundation, Inc., 51 Franklin Street, Fifth Floor,
* Boston, MA 02110-1301 USA
*/

namespace SwitchboardPlugUserAccounts {
    public class UserUtils {
        private unowned Act.User user;
        private unowned Widgets.UserSettingsView widget;

        public UserUtils (Act.User user, Widgets.UserSettingsView widget) {
            this.user = user;
            this.widget = widget;
        }

        public void change_full_name (string new_full_name) {
            if (get_current_user () == user || get_permission ().allowed) {
                if (new_full_name != user.get_real_name ()) {
                    debug ("Setting real name for %s to %s".printf (user.get_user_name (), new_full_name));
                    user.set_real_name (new_full_name);
                } else
                    widget.update_real_name ();
            }
        }

        public void change_user_type (int new_user_type) {
            if (get_permission ().allowed) {
                if (user.get_account_type () == Act.UserAccountType.STANDARD && new_user_type == 1) {
                    debug ("Setting account type for %s to Administrator".printf (user.get_user_name ()));
                    set_account_type (Act.UserAccountType.ADMINISTRATOR);
                } else if (user.get_account_type () == Act.UserAccountType.ADMINISTRATOR
                            && new_user_type == 0 && !is_last_admin (user)) {
                    debug ("Setting account type for %s to Standard".printf (user.get_user_name ()));
                    set_account_type (Act.UserAccountType.STANDARD);
                } else
                    widget.update_account_type ();
            }
        }

        private void set_account_type (Act.UserAccountType account_type) {
            if (is_homed_user (user.get_user_name ())) {
                set_homed_account_type.begin (account_type);
            } else {
                user.set_account_type (account_type);
            }
        }

        private static bool is_homed_user (string user_name) {
            try {
                Bus.get_sync (BusType.SYSTEM).call_sync (
                    "org.freedesktop.home1", "/org/freedesktop/home1", "org.freedesktop.home1.Manager", "GetHomeByName",
                    new Variant ("(s)", user_name), null, DBusCallFlags.NONE, -1
                );
                return true;
            } catch (Error e) {
                debug ("%s is not a systemd-homed account: %s", user_name, e.message);
                return false;
            }
        }

        // accountsservice only edits /etc/group, which does not change the groups of a systemd-homed account
        private async void set_homed_account_type (Act.UserAccountType account_type) {
            // The view can be replaced while the helper runs
            Widgets.UserSettingsView view = widget;
            Act.User target = user;
            var type_name = account_type == Act.UserAccountType.ADMINISTRATOR ? "administrator" : "standard";

            try {
                var helper = new Subprocess (
                    SubprocessFlags.STDERR_PIPE,
                    "pkexec", Build.LIBEXECDIR + "/oculus-set-homed-admin", target.get_user_name (), type_name
                );

                string? errors;
                yield helper.communicate_utf8_async (null, null, null, out errors);

                if (helper.get_successful ()) {
                    return;
                }

                warning ("Unable to change the account type of %s: %s", target.get_user_name (), errors);

                // 126: the authentication dialog was dismissed
                if (!helper.get_if_exited () || helper.get_exit_status () != 126) {
                    var dialog = new Granite.MessageDialog.with_image_from_icon_name (
                        _("Unable to change the account type"),
                        _("The account was not changed."),
                        "system-users",
                        Gtk.ButtonsType.CLOSE
                    ) {
                        badge_icon = new ThemedIcon ("dialog-error"),
                        modal = true,
                        transient_for = (Gtk.Window?) view.get_root ()
                    };
                    dialog.show_error_details (errors ?? "");
                    dialog.response.connect (dialog.destroy);
                    dialog.present ();
                }
            } catch (Error e) {
                warning ("Unable to change the account type of %s: %s", target.get_user_name (), e.message);
            }

            view.update_account_type ();
        }

        public void change_language (string new_lang) {
            if (get_current_user () == user || get_permission ().allowed) {
                if (new_lang != "" && new_lang != user.get_language ()) {
                    debug ("Setting language for %s to %s".printf (user.get_user_name (), new_lang));
                    user.set_language (new_lang);
                } else {
                    widget.update_language ();
                    widget.update_region (null);
                }
            }
        }

        public void change_autologin (bool new_autologin) {
            if (get_permission ().allowed) {
                if (user.get_automatic_login () && !new_autologin) {
                    debug ("Removing automatic login for %s".printf (user.get_user_name ()));
                    user.set_automatic_login (false);
                } else if (!user.get_automatic_login () && new_autologin) {
                    debug ("Setting automatic login for %s".printf (user.get_user_name ()));
                    foreach (Act.User temp_user in get_usermanager ().list_users ()) {
                        if (temp_user.get_automatic_login () && temp_user != user)
                            temp_user.set_automatic_login (false);
                    }
                    user.set_automatic_login (true);
                }
            }
        }

        public void change_avatar (Gdk.Pixbuf? new_pixbuf) {
            if (get_current_user () != user) {
                var permission = get_permission ();
                if (!permission.allowed) {
                    try {
                        permission.acquire ();
                    } catch (Error e) {
                        critical (e.message);
                        return;
                    }
                }
            }

            if (new_pixbuf != null) {
                var path = Path.build_filename (Environment.get_tmp_dir (), "user-icon-0");
                int i = 0;
                while (FileUtils.test (path, FileTest.EXISTS)) {
                    path = Path.build_filename (Environment.get_tmp_dir (), "user-icon-%d".printf (i));
                    i++;
                }
                try {
                    debug ("Saving temporary avatar file to %s".printf (path));
                    new_pixbuf.savev (path, "png", {}, {});
                    debug ("Setting avatar icon file for %s from temporary file %s".printf (user.get_user_name (), path));
                    user.set_icon_file (path);
                } catch (Error e) {
                    critical (e.message);
                }
            } else {
                debug ("Setting no avatar icon file for %s".printf (user.get_user_name ()));
                user.set_icon_file ("");
            }
        }
    }
}
