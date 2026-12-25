// Stand-ins with the same names as the libraries the program uses

namespace Act {
    public enum UserAccountType {
        STANDARD,
        ADMINISTRATOR
    }

    public enum UserPasswordMode {
        REGULAR,
        SET_AT_LOGIN,
        NONE
    }

    public class User : Object {
        public string real_name { get; set; default = ""; }
        public string user_name { get; set; default = ""; }
        public UserAccountType account_type { get; set; }
        public UserPasswordMode password_mode { get; set; }
        public bool automatic_login { get; set; }
        public bool locked { get; set; }
        public string language { get; set; default = "en_US.UTF-8"; }
        public bool is_loaded { get; set; default = true; }
        public bool system_account = false;
        public string icon_file = "";
        public string? password = null;

        public signal void changed ();

        public User (string user_name, string real_name, UserAccountType type = UserAccountType.STANDARD) {
            Object (user_name: user_name, real_name: real_name, account_type: type);
        }

        [CCode (cname = "fake_user_real_name")]
        public unowned string get_real_name () { return _real_name; }
        [CCode (cname = "fake_user_user_name")]
        public unowned string get_user_name () { return _user_name; }
        [CCode (cname = "fake_user_account_type")]
        public UserAccountType get_account_type () { return account_type; }
        [CCode (cname = "fake_user_automatic_login")]
        public bool get_automatic_login () { return automatic_login; }
        [CCode (cname = "fake_user_locked")]
        public bool get_locked () { return locked; }
        [CCode (cname = "fake_user_password_mode")]
        public UserPasswordMode get_password_mode () { return password_mode; }
        [CCode (cname = "fake_user_language")]
        public unowned string get_language () { return _language; }
        [CCode (cname = "fake_user_icon_file")]
        public unowned string get_icon_file () { return icon_file; }
        [CCode (cname = "fake_user_is_system_account")]
        public bool is_system_account () { return system_account; }

        // Like AccountsService, a change is stored and then announced
        [CCode (cname = "fake_user_set_password")]
        public void set_password (string new_password, string hint) {
            password = new_password;
            password_mode = UserPasswordMode.REGULAR;
            locked = false;
            changed ();
        }
        [CCode (cname = "fake_user_set_locked")]
        public void set_locked (bool value) { locked = value; changed (); }
        [CCode (cname = "fake_user_change_real_name")]
        public void set_real_name (string value) { real_name = value; changed (); }
        [CCode (cname = "fake_user_change_account_type")]
        public void set_account_type (UserAccountType value) { account_type = value; changed (); }
        [CCode (cname = "fake_user_change_language")]
        public void set_language (string value) { language = value; changed (); }
        [CCode (cname = "fake_user_change_automatic_login")]
        public void set_automatic_login (bool value) { automatic_login = value; changed (); }
        [CCode (cname = "fake_user_change_password_mode")]
        public void set_password_mode (UserPasswordMode value) {
            // Changing the mode also unlocks the account
            if (value != password_mode) {
                locked = false;
            }
            password_mode = value;
            changed ();
        }
        [CCode (cname = "fake_user_change_icon_file")]
        public void set_icon_file (string value) { icon_file = value; }
    }

    public class UserManager : Object {
        private static UserManager? instance = null;
        public GenericArray<User> users = new GenericArray<User> ();
        public GenericArray<User> deleted = new GenericArray<User> ();
        public bool is_loaded { get; set; default = true; }

        public signal void user_added (User user);
        public signal void user_removed (User user);

        public static unowned UserManager get_default () {
            if (instance == null) {
                instance = new UserManager ();
            }
            return instance;
        }

        public SList<weak User> list_users () {
            var list = new SList<weak User> ();
            foreach (unowned var user in users.data) {
                list.append (user);
            }
            return list;
        }

        public User create_user (string user_name, string real_name, UserAccountType type) throws Error {
            var user = new User (user_name, real_name, type);
            user.locked = true;
            users.add (user);
            return user;
        }

        public bool delete_user (User user, bool remove_files) throws Error {
            deleted.add (user);
            users.remove (user);
            return true;
        }
    }
}

namespace Polkit {
    public class UnixProcess : Object {
        public UnixProcess (int pid) {}
    }

    public class Permission : GLib.Permission {
        // What the next permission object starts as, and the one the program ended up with
        public static bool grant = true;
        // As when polkit cannot be reached
        public static bool unavailable = false;
        // What the authentication dialog answers: nothing, or the error it ends with
        public bool refuse_acquire = false;
        public bool cancel_acquire = false;
        public int released = 0;

        public Permission.sync (string action_id, UnixProcess subject) throws Error {
            if (unavailable) {
                throw new IOError.FAILED ("polkit is not running");
            }
            allow (grant);
        }

        public void allow (bool value) {
            impl_update (value, true, true);
        }

        public override bool acquire (Cancellable? cancellable = null) throws Error {
            if (cancel_acquire) {
                throw new IOError.CANCELLED ("dismissed");
            }
            if (refuse_acquire) {
                throw new IOError.PERMISSION_DENIED ("not authorized");
            }
            allow (true);
            return true;
        }

        public override bool release (Cancellable? cancellable = null) throws Error {
            released++;
            allow (false);
            return true;
        }
    }
}

namespace Passwd {
    public class Handler {
        public static string correct = "current-secret";
        // What the passwd program says to the next change: nothing, or why it failed
        public static string? failure = null;
        public static string? changed_to = null;
    }

    public delegate void AuthCallback (Handler handler, Error? error);

    public void passwd_authenticate (Handler handler, string password, AuthCallback callback) {
        Error? error = null;
        if (password != Handler.correct) {
            error = new IOError.PERMISSION_DENIED ("wrong password");
        }
        callback (handler, error);
    }

    public void passwd_change_password (Handler handler, string password, AuthCallback callback) {
        Error? error = null;
        if (Handler.failure != null) {
            error = new IOError.FAILED (Handler.failure);
        } else {
            Handler.changed_to = password;
        }
        callback (handler, error);
    }
}
