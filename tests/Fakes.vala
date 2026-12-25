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
        [CCode (cname = "fake_user_set_password")]
        public void set_password (string new_password, string hint) { password = new_password; }
        [CCode (cname = "fake_user_set_locked")]
        public void set_locked (bool value) { locked = value; }
    }

    public class UserManager : Object {
        private static UserManager? instance = null;
        public GenericArray<User> users = new GenericArray<User> ();
        public bool is_loaded { get; set; default = true; }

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
    }
}

namespace Polkit {
    public class UnixProcess : Object {
        public UnixProcess (int pid) {}
    }

    public class Permission : Object {
        // What the next permission object starts as, and the one the program ended up with
        public static bool grant = true;
        public bool allowed { get; set; }

        public Permission.sync (string action_id, UnixProcess subject) throws Error {
            allowed = grant;
        }

        public bool acquire () throws Error {
            return allowed;
        }
    }
}

namespace Passwd {
    public class Handler {
        public static string correct = "current-secret";
    }

    public delegate void AuthCallback (Handler handler, Error? error);

    public void passwd_authenticate (Handler handler, string password, AuthCallback callback) {
        Error? error = null;
        if (password != Handler.correct) {
            error = new IOError.PERMISSION_DENIED ("wrong password");
        }
        callback (handler, error);
    }
}
