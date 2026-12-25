// The account list, each account's page, and what they ask AccountsService, systemd-homed and the PIN service to do

using SwitchboardPlugUserAccounts;

static string root;
static string me_name;
static string face;
static Act.User me;
static Act.User alex;
static Act.User kim;
static HomeServices services;
static PinService pins;
// Kept to the end: letting go of them waits for connections the libraries never drop
static Buses buses;

// oculus-pin: fields come NUL separated, and so does the reply
public class PinService {
    public GenericArray<string> requests = new GenericArray<string> ();
    public bool enrolled = false;
    public string enroll_reply = "ok";
    private ThreadedSocketService service = new ThreadedSocketService (4);

    public PinService (string path) {
        try {
            service.add_address (new UnixSocketAddress (path), STREAM, DEFAULT, null, null);
        } catch (Error e) {
            error (e.message);
        }
        service.run.connect ((connection) => {
            answer (connection);
            return true;
        });
        service.start ();
    }

    private void answer (SocketConnection connection) {
        try {
            var buffer = new uint8[512];
            size_t length;
            connection.input_stream.read_all (buffer, out length);
            string[] fields = {};
            size_t start = 0;
            for (size_t i = 0; i <= length; i++) {
                if (i == length || buffer[i] == 0) {
                    fields += ((string) buffer[start:i]).substring (0, (long) (i - start));
                    start = i + 1;
                }
            }

            string[] reply = { "ok" };
            lock (requests) {
                requests.add (string.joinv (" ", fields));
                if (fields[0] == "status") {
                    reply = { "ok", "yes", enrolled ? "yes" : "no" };
                } else if (fields[0] == "enroll") {
                    reply = { enroll_reply };
                    enrolled = enrolled || enroll_reply == "ok";
                } else if (fields[0] == "remove") {
                    enrolled = false;
                }
            }

            for (int i = 0; i < reply.length; i++) {
                if (i > 0) {
                    connection.output_stream.write ({ 0 });
                }
                connection.output_stream.write (reply[i].data);
            }
            connection.close ();
        } catch (Error e) {
            warning (e.message);
        }
    }

    public void reset () {
        lock (requests) {
            requests.remove_range (0, requests.length);
            enrolled = false;
            enroll_reply = "ok";
        }
    }

    public void set_enrolled (bool value) {
        lock (requests) {
            enrolled = value;
        }
    }

    public void set_enroll_reply (string reply) {
        lock (requests) {
            enroll_reply = reply;
        }
    }

    public bool asked (string request) {
        lock (requests) {
            foreach (unowned var seen in requests.data) {
                if (seen == request) {
                    return true;
                }
            }
        }
        return false;
    }
}

delegate bool Done ();

static void spin_until (Done done) {
    var deadline = get_monotonic_time () + 20 * TimeSpan.SECOND;
    while (!done ()) {
        assert_cmpint ((int) ((deadline - get_monotonic_time ()) / 1000), GT, 0);
        MainContext.default ().iteration (false);
        Thread.usleep (1000);
    }
}

static void settle () {
    var deadline = get_monotonic_time () + 200 * TimeSpan.MILLISECOND;
    spin_until (() => get_monotonic_time () > deadline);
}

static void collect (Gtk.Widget from, Type type, GenericArray<Gtk.Widget> found) {
    if (from.get_type ().is_a (type)) {
        found.add (from);
    }
    for (var child = from.get_first_child (); child != null; child = child.get_next_sibling ()) {
        collect (child, type, found);
    }
}

static GenericArray<Gtk.Widget> all (Gtk.Widget from, Type type) {
    var found = new GenericArray<Gtk.Widget> ();
    collect (from, type, found);
    return found;
}

static bool has_text (Gtk.Widget from, string text) {
    var found = all (from, typeof (Gtk.Label));
    foreach (unowned var widget in found.data) {
        if (text in ((Gtk.Label) widget).label) {
            return true;
        }
    }
    return false;
}

// The button that says this, whether by its label or by a label inside it
static Gtk.Button button (Gtk.Widget from, string text) {
    var found = all (from, typeof (Gtk.Button));
    foreach (unowned var widget in found.data) {
        var candidate = (Gtk.Button) widget;
        if (candidate.label == text || (candidate.child != null && has_text (candidate.child, text))) {
            return candidate;
        }
    }
    error ("no button says %s", text);
}

static Gtk.Window? toplevel (Type type) {
    var toplevels = Gtk.Window.get_toplevels ();
    for (uint i = 0; i < toplevels.get_n_items (); i++) {
        var window = (Gtk.Window) toplevels.get_item (i);
        if (window.get_type ().is_a (type) && window.visible) {
            return window;
        }
    }
    return null;
}

static Polkit.Permission permission () {
    return get_permission ();
}

// The parts of one account's page
class Page {
    public Widgets.UserSettingsView view;
    public Gtk.Window window;

    public Page (Act.User user) {
        view = new Widgets.UserSettingsView (user);
        window = new Gtk.Window () { child = view };
        window.present ();
    }

    ~Page () {
        window.destroy ();
    }

    public Gtk.Entry name_entry () {
        return (Gtk.Entry) all (view, typeof (Gtk.Entry))[0];
    }

    public Gtk.ComboBoxText account_type () {
        return (Gtk.ComboBoxText) all (view, typeof (Gtk.ComboBoxText))[0];
    }

    // The language list, then the region list
    public Gtk.ComboBox combo (int index) {
        int seen = 0;
        var found = all (view, typeof (Gtk.ComboBox));
        foreach (unowned var widget in found.data) {
            if (!(widget is Gtk.ComboBoxText) && seen++ == index) {
                return (Gtk.ComboBox) widget;
            }
        }
        assert_not_reached ();
    }

    public Gtk.Switch autologin () {
        var found = all (view, typeof (Granite.HeaderLabel));
        foreach (unowned var widget in found.data) {
            var label = (Granite.HeaderLabel) widget;
            if (label.label == "Log In automatically") {
                return (Gtk.Switch) label.mnemonic_widget;
            }
        }
        assert_not_reached ();
    }
}

static string code_of (Gtk.ComboBox box) {
    Gtk.TreeIter iter;
    assert_true (box.get_active_iter (out iter));
    Value cell;
    box.model.get_value (iter, 0, out cell);
    return cell.get_string ();
}

static void choose (Gtk.ComboBox box, string code) {
    Gtk.TreeIter iter;
    bool more = box.model.get_iter_first (out iter);
    while (more) {
        Value cell;
        box.model.get_value (iter, 0, out cell);
        if (cell.get_string () == code) {
            box.set_active_iter (iter);
            return;
        }
        more = box.model.iter_next (ref iter);
    }
    assert_not_reached ();
}

static void other_account_page () {
    var page = new Page (alex);
    assert_cmpstr (page.view.title, EQ, "Alex");
    assert_cmpstr (page.view.description, EQ, "Change how Alex signs in and what they can do.");
    assert_cmpstr (page.name_entry ().text, EQ, "Alex");
    assert_cmpint (page.account_type ().active, EQ, 0);
    assert_true (page.account_type ().sensitive);
    assert_true (button (page.view, "Remove Account").sensitive);
    assert_true (button (page.view, "Change Password…").sensitive);

    page.name_entry ().text = "  Alexis  ";
    page.name_entry ().activate ();
    assert_cmpstr (alex.real_name, EQ, "Alexis");
    assert_cmpstr (page.view.title, EQ, "Alexis");

    page.account_type ().active = 1;
    assert_true (alex.account_type == Act.UserAccountType.ADMINISTRATOR);
    page.account_type ().active = 0;
    assert_true (alex.account_type == Act.UserAccountType.STANDARD);

    var removals = 0;
    page.view.remove_user.connect (() => removals++);
    button (page.view, "Remove Account").clicked ();
    assert_cmpint (removals, EQ, 1);
    alex.real_name = "Alex";
}

static void automatic_login () {
    var page = new Page (alex);
    kim.automatic_login = true;
    page.autologin ().active = true;
    // Only one account can be logged into by itself
    assert_true (alex.automatic_login);
    assert_false (kim.automatic_login);
    page.autologin ().active = false;
    assert_false (alex.automatic_login);

    // A change made elsewhere moves the switch
    alex.set_automatic_login (true);
    assert_true (page.autologin ().active);
    alex.set_automatic_login (false);
    assert_false (page.autologin ().active);
}

static void account_lock () {
    var page = new Page (alex);
    alex.automatic_login = true;
    page.view.activate_action_variant ("user.enable", null);
    assert_true (alex.locked);
    // A locked account cannot be given a password or logged into by itself
    assert_false (button (page.view, "Change Password…").sensitive);
    assert_false (page.autologin ().sensitive);

    page.view.activate_action_variant ("user.enable", null);
    assert_false (alex.locked);
    assert_true (button (page.view, "Change Password…").sensitive);

    // An account still waiting for its password stays locked, and still has to set one once it is enabled
    alex.password_mode = Act.UserPasswordMode.SET_AT_LOGIN;
    page.view.activate_action_variant ("user.enable", null);
    assert_true (alex.locked);
    assert_true (alex.password_mode == Act.UserPasswordMode.SET_AT_LOGIN);

    // Enabling it asks for a password, and cancelling leaves it locked
    page.view.activate_action_variant ("user.enable", null);
    assert_true (alex.locked);
    var dialog = (ChangePasswordDialog) toplevel (typeof (ChangePasswordDialog));
    assert_cmpstr (dialog.reason, EQ, "This account has no password. Set one to enable it.");
    dialog.response (Gtk.ResponseType.CANCEL);
    settle ();
    assert_true (alex.locked);

    // The password that is set enables it
    page.view.activate_action_variant ("user.enable", null);
    dialog = (ChangePasswordDialog) toplevel (typeof (ChangePasswordDialog));
    dialog.request_password_change (Act.UserPasswordMode.REGULAR, "new-for-alex", null);
    assert_false (alex.locked);
    assert_cmpstr (alex.password, EQ, "new-for-alex");
    assert_false (alex.automatic_login);
    dialog.destroy ();
    settle ();

    // systemd-homed accounts are enabled as they are
    services.home.set_homed (alex.user_name);
    alex.password_mode = Act.UserPasswordMode.SET_AT_LOGIN;
    page.view.activate_action_variant ("user.enable", null);
    assert_true (alex.locked);
    page.view.activate_action_variant ("user.enable", null);
    assert_false (alex.locked);
    services.home.set_homed (null);
}

static void without_permission () {
    permission ().allow (false);
    var page = new Page (alex);
    assert_true (((Gtk.InfoBar) all (page.view, typeof (Gtk.InfoBar))[0]).revealed);
    assert_false (page.name_entry ().sensitive);
    assert_false (page.account_type ().sensitive);
    assert_false (page.autologin ().sensitive);
    assert_false (button (page.view, "Change Password…").sensitive);
    assert_false (page.combo (0).sensitive);

    // Nothing is changed by a page that may not change it
    page.name_entry ().text = "Intruder";
    page.name_entry ().activate ();
    page.account_type ().active = 1;
    page.autologin ().active = true;
    choose (page.combo (0), "fr");
    assert_cmpstr (alex.real_name, EQ, "Alex");
    assert_true (alex.account_type == Act.UserAccountType.STANDARD);
    assert_false (alex.automatic_login);
    assert_cmpstr (alex.language, EQ, "en_US.UTF-8");

    // A refused authentication leaves the lock as it was
    Test.expect_message ("useraccounts", LogLevelFlags.LEVEL_CRITICAL, "*not authorized*");
    permission ().refuse_acquire = true;
    page.view.activate_action_variant ("user.enable", null);
    Test.assert_expected_messages ();
    assert_false (alex.locked);
    permission ().refuse_acquire = false;

    // Unlocking the page enables it
    permission ().allow (true);
    assert_true (page.account_type ().sensitive);
    assert_true (page.name_entry ().sensitive);
    assert_false (((Gtk.InfoBar) all (page.view, typeof (Gtk.InfoBar))[0]).revealed);
}

static void language_and_region () {
    var page = new Page (alex);
    assert_cmpstr (code_of (page.combo (0)), EQ, "en");
    assert_cmpstr (code_of (page.combo (1)), EQ, "US");

    // A language with one region is set with it
    choose (page.combo (0), "fr");
    assert_cmpstr (alex.language, EQ, "fr_FR");
    assert_cmpstr (code_of (page.combo (1)), EQ, "FR");

    choose (page.combo (0), "en");
    choose (page.combo (1), "GB");
    assert_cmpstr (alex.language, EQ, "en_GB");

    // One without regions is set by itself
    choose (page.combo (0), "eo");
    assert_cmpstr (alex.language, EQ, "eo");

    // Without a language of its own, the account is shown with the system's
    alex.set_language ("");
    assert_cmpstr (code_of (page.combo (0)), EQ, "fr");
    alex.set_language ("en_US.UTF-8");
}

static void own_page () {
    // A page made while already unlocked offers no more
    var unlocked = new Page (me);
    assert_false (unlocked.account_type ().sensitive);
    assert_true (has_text (unlocked.view, "You cannot change this for the currently active user"));

    // Pages are made while still locked, then unlocked
    permission ().allow (false);
    var page = new Page (me);
    permission ().allow (true);
    assert_cmpstr (page.view.description, EQ, "Change your name, picture, password and sign-in options.");
    assert_false (button (page.view, "Remove Account").sensitive);
    assert_false (page.account_type ().sensitive);
    assert_true (has_text (page.view, "You cannot change this for the currently active user"));
    // Your own language is set on its own page
    assert_nonnull (button (page.view, ((Gtk.LinkButton) all (page.view, typeof (Gtk.LinkButton))[0]).label));
    page.view.activate_action_variant ("user.enable", null);
    assert_false (me.locked);

    // Your name can be changed without an administrator's rights
    permission ().allow (false);
    page.name_entry ().text = "Myself";
    page.name_entry ().activate ();
    assert_cmpstr (me.real_name, EQ, "Myself");
    assert_true (page.name_entry ().sensitive);
    permission ().allow (true);
}

static void last_administrator () {
    me.account_type = STANDARD;
    kim.account_type = ADMINISTRATOR;
    var page = new Page (kim);
    assert_false (button (page.view, "Remove Account").sensitive);
    assert_true (has_text (page.view, "You cannot remove the last administrator's privileges"));
    page.account_type ().active = 0;
    assert_true (kim.account_type == Act.UserAccountType.ADMINISTRATOR);
    assert_cmpint (page.account_type ().active, EQ, 1);
    me.account_type = ADMINISTRATOR;
    kim.account_type = STANDARD;
}

static void homed_account_type () {
    var log = Path.build_filename (root, "pkexec.log");
    var status = Path.build_filename (root, "pkexec.status");
    services.home.set_homed ("alex");
    var page = new Page (alex);
    // The helper decides: on success the record is left to AccountsService to announce
    put_file (status, "0");
    page.account_type ().active = 1;
    spin_until (() => get_file (log).has_suffix ("oculus-set-homed-admin alex administrator\n"));
    assert_true (alex.account_type == Act.UserAccountType.STANDARD);
    settle ();

    // A dismissed authentication dialog puts the list back without a word
    Test.expect_message ("useraccounts", LogLevelFlags.LEVEL_WARNING, "*Unable to change the account type*");
    put_file (status, "126");
    page.account_type ().active = 0;
    page.account_type ().active = 1;
    spin_until (() => page.account_type ().active == 0);
    Test.assert_expected_messages ();
    assert_null (toplevel (typeof (Granite.MessageDialog)));

    // A real failure says so
    Test.expect_message ("useraccounts", LogLevelFlags.LEVEL_WARNING, "*There would be no administrator left*");
    put_file (status, "1");
    page.account_type ().active = 1;
    spin_until (() => toplevel (typeof (Granite.MessageDialog)) != null);
    Test.assert_expected_messages ();
    var dialog = (Granite.MessageDialog) toplevel (typeof (Granite.MessageDialog));
    assert_cmpstr (dialog.primary_text, EQ, "Unable to change the account type");
    assert_cmpint (page.account_type ().active, EQ, 0);
    dialog.response (Gtk.ResponseType.CLOSE);
    services.home.set_homed (null);
}

static ChangePasswordDialog password_dialog (Page page) {
    button (page.view, "Change Password…").clicked ();
    return (ChangePasswordDialog) toplevel (typeof (ChangePasswordDialog));
}

static void passwords_as_administrator () {
    var page = new Page (alex);
    var dialog = password_dialog (page);
    dialog.request_password_change (Act.UserPasswordMode.REGULAR, "for-alex", null);
    assert_cmpstr (alex.password, EQ, "for-alex");
    dialog.request_password_change (Act.UserPasswordMode.NONE, null, null);
    assert_true (alex.password_mode == Act.UserPasswordMode.NONE);
    dialog.request_password_change (Act.UserPasswordMode.SET_AT_LOGIN, null, null);
    assert_true (alex.password_mode == Act.UserPasswordMode.SET_AT_LOGIN);
    dialog.destroy ();
    settle ();
    // Someone else's PIN is not touched
    assert_false (pins.asked ("update alex for-alex"));

    // Your own follows your password, and the authentication is dropped before asking
    var own = new Page (me);
    var released = permission ().released;
    dialog = password_dialog (own);
    assert_cmpint (permission ().released, EQ, released + 1);
    permission ().allow (true);
    dialog.request_password_change (Act.UserPasswordMode.REGULAR, "mine-now", null);
    spin_until (() => pins.asked ("update %s mine-now".printf (me_name)));
    dialog.destroy ();
}

static void passwords_as_oneself () {
    permission ().allow (false);
    var page = new Page (me);
    var dialog = password_dialog (page);
    var keyring_log = Path.build_filename (root, "keyring.log");

    Passwd.Handler.failure = null;
    dialog.request_password_change (Act.UserPasswordMode.REGULAR, "brand-new", "old-one");
    assert_cmpstr (Passwd.Handler.changed_to, EQ, "brand-new");
    // The saved passwords and the PIN follow
    spin_until (() => get_file (keyring_log) == "change old-one brand-new" && pins.asked ("update %s brand-new".printf (me_name)));

    Passwd.Handler.failure = "Password is too similar";
    dialog.request_password_change (Act.UserPasswordMode.REGULAR, "brand-new2", "brand-new");
    var message = (Granite.MessageDialog) toplevel (typeof (Granite.MessageDialog));
    assert_cmpstr (message.secondary_text, EQ, "Password is too similar");
    message.response (Gtk.ResponseType.CLOSE);
    assert_cmpstr (Passwd.Handler.changed_to, EQ, "brand-new");
    Passwd.Handler.failure = null;
    dialog.destroy ();
    permission ().allow (true);
}

static void pin_sign_in () {
    pins.set_enrolled (false);
    var page = new Page (me);
    spin_until (() => button_if_shown (page.view, "Set Up PIN…"));

    button (page.view, "Set Up PIN…").clicked ();
    var dialog = (PinDialog) toplevel (typeof (PinDialog));
    var entries = all (dialog, typeof (Gtk.PasswordEntry));
    ((Gtk.PasswordEntry) entries[0]).text = "secret";
    ((Gtk.PasswordEntry) entries[1]).text = "4821";
    ((Gtk.PasswordEntry) entries[2]).text = "4821";
    var set_pin = button (dialog, "Set PIN");

    // Each refusal is explained, and the dialog stays
    string[] replies = { "wrong-password", "weak-pin", "password-too-long", "unavailable", "error" };
    string[] messages = {
        "That is not your password.", "Choose a PIN that is harder to guess.", "too long to be used with a PIN",
        "The PIN could not be set up.", "The PIN could not be set up."
    };
    for (int i = 0; i < replies.length; i++) {
        pins.set_enroll_reply (replies[i]);
        set_pin.clicked ();
        spin_until (() => has_text (dialog, messages[i]) && set_pin.sensitive);
        assert_true (dialog.visible);
    }

    pins.set_enroll_reply ("ok");
    set_pin.clicked ();
    spin_until (() => !dialog.visible && button_if_shown (page.view, "Change PIN…"));
    assert_true (pins.asked ("enroll %s secret 4821".printf (me_name)));

    var found = all (page.view, typeof (Gtk.Button));

    foreach (unowned var widget in found.data) {
        if (((Gtk.Button) widget).tooltip_text == "Remove PIN") {
            assert_true (widget.visible);
            ((Gtk.Button) widget).clicked ();
        }
    }
    spin_until (() => button_if_shown (page.view, "Set Up PIN…"));
    assert_true (pins.asked ("remove " + me_name));
}

static bool button_if_shown (Gtk.Widget from, string label) {
    var found = all (from, typeof (Gtk.Button));
    foreach (unowned var widget in found.data) {
        if (((Gtk.Button) widget).label == label && widget.parent.visible) {
            return true;
        }
    }
    return false;
}

static void pin_service_missing () {
    string path = Pin.socket_path;
    Pin.socket_path = Path.build_filename (root, "nothing-there");
    Pin.Status status = { true, true };
    string? enrolled = null;
    var finished = false;
    Pin.get_status.begin (me_name, (obj, res) => status = Pin.get_status.end (res));
    Test.expect_message ("useraccounts", LogLevelFlags.LEVEL_WARNING, "*Could not set up the PIN*");
    Pin.enroll.begin (me_name, "a", "1234", (obj, res) => enrolled = Pin.enroll.end (res));
    Pin.update.begin (me_name, "a", (obj, res) => Pin.update.end (res));
    Pin.remove.begin (me_name, (obj, res) => {
        Pin.remove.end (res);
        finished = true;
    });
    spin_until (() => finished && enrolled != null && !status.available);
    assert_false (status.enrolled);
    assert_cmpstr (enrolled, EQ, "error");
    Test.assert_expected_messages ();
    Pin.socket_path = path;
}

static void avatar () {
    var page = new Page (alex);
    var remove = button (page.view, "Remove");
    remove.clicked ();
    assert_cmpstr (alex.icon_file, EQ, "");
    alex.icon_file = face;

    var utils = new UserUtils (alex, page.view);
    var picture = new Gdk.Pixbuf (RGB, false, 8, 8, 8);
    picture.fill ((uint32) 0x800000ff);
    utils.change_avatar (picture);
    var first = alex.icon_file;
    assert_true (first.has_prefix (Environment.get_tmp_dir ()));
    // A second picture does not write over the first
    utils.change_avatar (picture);
    assert_cmpstr (alex.icon_file, NE, first);
    assert_true (FileUtils.test (alex.icon_file, EXISTS));

    // Changing someone else's picture needs authentication
    permission ().allow (false);
    permission ().refuse_acquire = true;
    Test.expect_message ("useraccounts", LogLevelFlags.LEVEL_CRITICAL, "*not authorized*");
    var before = alex.icon_file;
    utils.change_avatar (null);
    Test.assert_expected_messages ();
    assert_cmpstr (alex.icon_file, EQ, before);
    permission ().refuse_acquire = false;
    utils.change_avatar (null);
    assert_cmpstr (alex.icon_file, EQ, "");
    alex.icon_file = face;
    permission ().allow (true);
}

static Gtk.ListBox accounts (Gtk.Widget main_view) {
    return (Gtk.ListBox) all (main_view, typeof (Gtk.ListBox))[0];
}

static string listed (Gtk.Widget main_view) {
    string[] names = {};
    for (int i = 0; accounts (main_view).get_row_at_index (i) != null; i++) {
        names += ((Widgets.UserItem) accounts (main_view).get_row_at_index (i)).user.user_name;
    }
    return string.joinv (",", names);
}

static Widgets.UserSettingsView shown_page (Gtk.Widget main_view) {
    var stack = (Gtk.Stack) all (main_view, typeof (Gtk.Stack))[0];
    return (Widgets.UserSettingsView) stack.visible_child;
}

static void account_list () {
    var manager = Act.UserManager.get_default ();
    var daemon = new Act.User ("daemon", "Daemon");
    daemon.system_account = true;
    var late = new Act.User ("late", "Late");
    late.is_loaded = false;
    late.icon_file = face;
    manager.users.add (daemon);
    manager.users.add (late);

    var plug = new UserAccountsPlug ();
    var view = plug.get_widget ();
    assert_true (plug.get_widget () == view);
    var window = new Gtk.Window () { child = view };
    window.present ();
    var stack = (Gtk.Stack) all (view, typeof (Gtk.Stack))[0];

    // Your own account comes first
    assert_cmpstr (listed (view), EQ, me_name + ",alex,kim,daemon,late");
    assert_null (stack.get_child_by_name ("daemon"));
    assert_null (stack.get_child_by_name ("late"));
    late.is_loaded = true;
    assert_nonnull (stack.get_child_by_name ("late"));

    accounts (view).select_row (accounts (view).get_row_at_index (2));
    assert_true (shown_page (view).user == kim);

    var guest = new Act.User ("guest", "Guest");
    guest.icon_file = face;
    manager.users.add (guest);
    manager.user_added (guest);
    assert_true (listed (view).has_suffix (",guest"));
    // The page shown stays with the highlighted account
    assert_true (shown_page (view).user == kim);
    // Announced again, it keeps its page; a new object for the same name replaces it
    var page = stack.get_child_by_name ("guest");
    manager.user_added (guest);
    assert_true (stack.get_child_by_name ("guest") == page);
    var again = new Act.User ("guest", "Guest Again");
    again.icon_file = face;
    manager.user_added (again);
    assert_true (((Widgets.UserSettingsView) stack.get_child_by_name ("guest")).user == again);
    var cleared = new Act.User ("x", "x");
    cleared.user_name = null;
    manager.user_added (cleared);
    manager.user_removed (cleared);

    manager.users.remove (guest);
    manager.users.remove (late);
    manager.users.remove (daemon);
    manager.user_removed (guest);
    manager.user_removed (late);
    assert_null (stack.get_child_by_name ("guest"));
    assert_cmpstr (listed (view), EQ, me_name + ",alex,kim");

    // Removing only marks the account; Undo brings it back
    accounts (view).select_row (accounts (view).get_row_at_index (1));
    button (shown_page (view), "Remove Account").clicked ();
    assert_cmpstr (listed (view), EQ, me_name + ",kim");
    assert_true (check_removal (alex));
    assert_cmpuint (manager.deleted.length, EQ, 0);
    var toast = (Granite.Toast) all (view, typeof (Granite.Toast))[0];
    assert_cmpstr (toast.title, EQ, "Removed “alex”");
    toast.default_action ();
    assert_cmpstr (listed (view), EQ, me_name + ",alex,kim");

    // Leaving the page removes what is still marked and gives the rights back
    accounts (view).select_row (accounts (view).get_row_at_index (2));
    button (shown_page (view), "Remove Account").clicked ();
    var released = permission ().released;
    plug.shown ();
    plug.hidden ();
    assert_cmpuint (manager.deleted.length, EQ, 1);
    assert_true (manager.deleted[0] == kim);
    assert_cmpuint (get_removal_list ().length (), EQ, 0);
    assert_cmpint (permission ().released, EQ, released + 1);
    manager.users.add (kim);
    permission ().allow (true);
    window.destroy ();
}

static void creating_needs_permission () {
    var view = new Widgets.MainView ();
    var window = new Gtk.Window () { child = view };
    window.present ();
    var add = button (view, "Create User Account…");

    // A dismissed dialog says nothing; a refusal does
    permission ().allow (false);
    permission ().cancel_acquire = true;
    add.clicked ();
    assert_null (toplevel (typeof (Granite.MessageDialog)));
    assert_null (toplevel (typeof (NewUserDialog)));
    permission ().cancel_acquire = false;
    permission ().refuse_acquire = true;
    add.clicked ();
    var message = (Granite.MessageDialog) toplevel (typeof (Granite.MessageDialog));
    assert_cmpstr (message.primary_text, EQ, "Unable to acquire permission");
    message.response (Gtk.ResponseType.CLOSE);
    assert_null (toplevel (typeof (NewUserDialog)));
    permission ().refuse_acquire = false;
    add.clicked ();
    var dialog = toplevel (typeof (NewUserDialog));
    assert_nonnull (dialog);
    assert_true (permission ().allowed);
    dialog.destroy ();

    // Removing asks in the same way
    accounts (view).select_row (accounts (view).get_row_at_index (1));
    var page = shown_page (view);
    permission ().allow (false);
    permission ().cancel_acquire = true;
    page.remove_user ();
    assert_cmpuint (get_removal_list ().length (), EQ, 0);
    permission ().cancel_acquire = false;
    permission ().refuse_acquire = true;
    page.remove_user ();
    message = (Granite.MessageDialog) toplevel (typeof (Granite.MessageDialog));
    assert_cmpstr (message.secondary_text, EQ, "An account cannot be removed without the required system permission.");
    message.response (Gtk.ResponseType.CLOSE);
    assert_cmpuint (get_removal_list ().length (), EQ, 0);
    permission ().refuse_acquire = false;
    permission ().allow (true);
    window.destroy ();
}

static void search_results () {
    var plug = new UserAccountsPlug ();
    Gee.TreeMap<string, string>? results = null;
    plug.search.begin ("password", (obj, res) => results = plug.search.end (res));
    spin_until (() => results != null);
    assert_true (results.has_key ("User Accounts → Change Password"));
    assert_cmpint (results.size, EQ, 6);
}

static void put_file (string path, string contents) {
    try {
        FileUtils.set_contents (path, contents);
    } catch (Error e) {
        error (e.message);
    }
}

static string get_file (string path) {
    try {
        string contents;
        FileUtils.get_contents (path, out contents);
        return contents;
    } catch (Error e) {
        // Not written yet
        return "";
    }
}

static void script (string path, string body) {
    put_file (path, "#!/bin/sh\n" + body);
    FileUtils.chmod (path, 0700);
}

// An account as it starts, whatever the case before did to it. The program keeps hold of the objects, so they stay
static void reset_user (Act.User user, string name, Act.UserAccountType type) {
    user.real_name = name;
    user.account_type = type;
    user.password_mode = REGULAR;
    user.automatic_login = false;
    user.locked = false;
    user.language = "en_US.UTF-8";
    user.icon_file = face;
    user.password = null;
}

static void set_up (void* fixture) {
    reset_user (alex, "Alex", STANDARD);
    reset_user (me, "Me", ADMINISTRATOR);
    reset_user (kim, "Kim", STANDARD);
    var manager = Act.UserManager.get_default ();
    manager.users.remove_range (0, manager.users.length);
    manager.deleted.remove_range (0, manager.deleted.length);
    foreach (unowned var user in new Act.User[] { alex, me, kim }) {
        manager.users.add (user);
    }
    permission ().refuse_acquire = false;
    permission ().cancel_acquire = false;
    permission ().allow (true);
    Passwd.Handler.failure = null;
    Passwd.Handler.changed_to = null;
    Pin.socket_path = root + "/pin.sock";
    pins.reset ();
    services.home.set_homed (null);
    FileUtils.remove (root + "/pkexec.log");
    FileUtils.remove (root + "/pkexec.status");
    FileUtils.remove (root + "/keyring.log");
}

// Closes what the case opened, failed or not, and lets what it started finish
static void tear_down (void* fixture) {
    var toplevels = Gtk.Window.get_toplevels ();
    Gtk.Window[] open = {};
    for (uint i = 0; i < toplevels.get_n_items (); i++) {
        open += (Gtk.Window) toplevels.get_item (i);
    }
    foreach (unowned var window in open) {
        window.destroy ();
    }
    clear_removal_list ();
    settle ();
}

public static int main (string[] args) {
    try {
        root = DirUtils.make_tmp ("accounts-views-XXXXXX");
    } catch (Error e) {
        error (e.message);
    }
    // Before GLib remembers them
    Environment.set_variable ("HOME", root, true);
    Environment.set_variable ("TMPDIR", root, true);
    Environment.set_variable ("PATH", root + ":" + Environment.get_variable ("PATH"), true);
    script (root + "/pkexec", ("echo \"$@\" >> '%s/pkexec.log'\n"
        + "status=$(cat '%s/pkexec.status')\n"
        + "[ $status = 1 ] && echo 'There would be no administrator left' >&2\nexit $status\n").printf (root, root));
    script (root + "/keyring", "{ printf '%%s ' \"$1\"; tr '\\0' ' '; } > '%s/keyring.log'\n".printf (root));

    buses = new Buses ();
    services = buses.services;
    if (!Gtk.init_check ()) {
        buses.stop ();
        return 77;
    }

    Test.init (ref args);
    Log.set_always_fatal (LogLevelFlags.LEVEL_ERROR | LogLevelFlags.LEVEL_CRITICAL);
    Granite.init ();
    Pin.socket_path = root + "/pin.sock";
    pins = new PinService (Pin.socket_path);
    Widgets.UserSettingsView.keyring_helper = root + "/keyring";
    installed_languages = { "en_US.UTF-8", "en_GB.UTF-8", "fr_FR.UTF-8", "eo" };

    face = root + "/face.png";
    try {
        var picture = new Gdk.Pixbuf (RGB, false, 8, 8, 8);
        picture.fill (0x336699ff);
        picture.save (face, "png");
    } catch (Error e) {
        error (e.message);
    }

    me_name = Environment.get_user_name ();
    alex = new Act.User ("alex", "Alex");
    me = new Act.User (me_name, "Me", ADMINISTRATOR);
    kim = new Act.User ("kim", "Kim");

    var suite = new TestSuite ("views");
    suite.add (new TestCase ("page-other", set_up, (fixture) => other_account_page (), tear_down));
    suite.add (new TestCase ("page-automatic-login", set_up, (fixture) => automatic_login (), tear_down));
    suite.add (new TestCase ("page-lock", set_up, (fixture) => account_lock (), tear_down));
    suite.add (new TestCase ("page-no-permission", set_up, (fixture) => without_permission (), tear_down));
    suite.add (new TestCase ("page-language", set_up, (fixture) => language_and_region (), tear_down));
    suite.add (new TestCase ("page-own", set_up, (fixture) => own_page (), tear_down));
    suite.add (new TestCase ("page-last-admin", set_up, (fixture) => last_administrator (), tear_down));
    suite.add (new TestCase ("page-homed", set_up, (fixture) => homed_account_type (), tear_down));
    suite.add (new TestCase ("password-administrator", set_up, (fixture) => passwords_as_administrator (), tear_down));
    suite.add (new TestCase ("password-own", set_up, (fixture) => passwords_as_oneself (), tear_down));
    suite.add (new TestCase ("pin-sign-in", set_up, (fixture) => pin_sign_in (), tear_down));
    suite.add (new TestCase ("pin-missing", set_up, (fixture) => pin_service_missing (), tear_down));
    suite.add (new TestCase ("avatar", set_up, (fixture) => avatar (), tear_down));
    suite.add (new TestCase ("list", set_up, (fixture) => account_list (), tear_down));
    suite.add (new TestCase ("list-permission", set_up, (fixture) => creating_needs_permission (), tear_down));
    suite.add (new TestCase ("plug-search", set_up, (fixture) => search_results (), tear_down));
    TestSuite.get_root ().add_suite ((owned) suite);
    var result = Test.run ();
    buses.stop ();
    return result;
}
