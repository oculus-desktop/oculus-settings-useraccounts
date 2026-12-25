// Usernames and passwords, the dialogs that collect them, and how an account is shown

using SwitchboardPlugUserAccounts;

static void collect (Gtk.Widget root, Type type, GenericArray<Gtk.Widget> found) {
    if (root.get_type ().is_a (type)) {
        found.add (root);
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        collect (child, type, found);
    }
}

static GenericArray<Gtk.Widget> all (Gtk.Widget root, Type type) {
    var found = new GenericArray<Gtk.Widget> ();
    collect (root, type, found);
    return found;
}

static Gtk.Button? button (Gtk.Widget root, string label) {
    var buttons = all (root, typeof (Gtk.Button));
    foreach (unowned var widget in buttons.data) {
        if (((Gtk.Button) widget).label == label) {
            return (Gtk.Button) widget;
        }
    }
    return null;
}

static bool has_text (Gtk.Widget root, string text) {
    var labels = all (root, typeof (Gtk.Label));
    foreach (unowned var widget in labels.data) {
        if (text in ((Gtk.Label) widget).label) {
            return true;
        }
    }
    return false;
}

static Act.User admin;
static Act.User child;

static void usernames () {
    assert_cmpstr (gen_username ("Mary-Jane O'Neil 2nd"), EQ, "maryjaneoneil2nd");
    assert_cmpstr (gen_username ("42 Zoë"), EQ, "zoe");
    assert_true (is_valid_username ("kim2"));
    assert_false (is_valid_username ("2kim"));
    assert_false (is_valid_username ("Kim"));
    assert_false (is_valid_username ("kim smith"));
    assert_true (is_taken_username ("admin"));
    assert_false (is_taken_username ("nobody-here"));
}

static void administrators_and_removal () {
    assert_true (is_last_admin (admin));
    assert_false (is_last_admin (child));
    assert_false (is_last_admin (null));

    assert_false (check_removal (child));
    mark_removal (child);
    mark_removal (admin);
    assert_true (check_removal (child));
    assert_cmpuint (get_removal_list ().length (), EQ, 2);
    undo_removal ();
    assert_false (check_removal (admin));
    assert_true (check_removal (child));
    clear_removal_list ();
    assert_false (check_removal (child));
}

static void delta_user () {
    var user = new Act.User ("sam", "Sam");
    var delta = new DeltaUser (user);
    assert_null (delta.real_name);
    delta.update ();
    assert_cmpstr (delta.real_name, EQ, "Sam");
    assert_cmpstr (delta.language, EQ, "en_US.UTF-8");
    user.locked = true;
    user.account_type = ADMINISTRATOR;
    delta.update ();
    assert_true (delta.locked);
    assert_true (delta.account_type == Act.UserAccountType.ADMINISTRATOR);
}

static void user_item () {
    var user = new Act.User ("sam", "Sam Smith");
    var item = new Widgets.UserItem (user);
    var header = (Granite.HeaderLabel) all (item, typeof (Granite.HeaderLabel))[0];
    var lock_revealer = (Gtk.Revealer) all (item, typeof (Gtk.Revealer))[0];
    assert_cmpstr (header.label, EQ, "Sam Smith");
    assert_cmpstr (header.secondary_text, EQ, "sam");
    assert_false (lock_revealer.reveal_child);

    user.real_name = "Sam Jones";
    user.locked = true;
    user.account_type = ADMINISTRATOR;
    user.changed ();
    assert_cmpstr (header.label, EQ, "Sam Jones");
    assert_cmpstr (header.secondary_text, EQ, "sam (Administrator)");
    assert_true (lock_revealer.reveal_child);
}

// Without cracklib's dictionary no password passes the strength check, so those assertions cannot run
static bool can_judge_strength () {
    if (FileUtils.test ("/usr/share/cracklib/pw_dict.pwd", EXISTS)
        || FileUtils.test ("/usr/share/cracklib/pw_dict.pwd.gz", EXISTS)) {
        return true;
    }
    Test.skip ("cracklib has no dictionary here");
    return false;
}

static void password_editor () {
    if (!can_judge_strength ()) {
        return;
    }
    var editor = new Widgets.PasswordEditor ();
    var entries = all (editor, typeof (Gtk.Entry));
    var password = (Gtk.Entry) entries[0];
    var confirm = (Gtk.Entry) entries[1];
    var level = (Gtk.LevelBar) all (editor, typeof (Gtk.LevelBar))[0];
    assert_false (confirm.sensitive);

    password.text = "abc";
    assert_true (confirm.sensitive);
    assert_false (editor.is_obscure);
    assert_cmpfloat (level.value, EQ, 0);

    password.text = "Tr0ub4dor-and-3-horses!";
    assert_true (editor.is_obscure);
    assert_cmpfloat (level.value, GT, 0);
    assert_false (editor.is_valid);
    assert_null (editor.get_password ());

    confirm.text = "different";
    assert_false (editor.is_valid);
    assert_true (has_text (editor, "Passwords do not match"));
    confirm.text = password.text;
    assert_true (editor.is_valid);
    assert_cmpstr (editor.get_password (), EQ, "Tr0ub4dor-and-3-horses!");

    var show = (Gtk.CheckButton) all (editor, typeof (Gtk.CheckButton))[0];
    show.active = true;
    assert_true (password.visibility && confirm.visibility);

    password.text = "";
    assert_false (confirm.sensitive);
    assert_cmpstr (confirm.text, EQ, "");
    assert_false (editor.is_valid);
}

static void new_user () {
    var dialog = new NewUserDialog (new Gtk.Window ());
    var create = button (dialog, "Create User");
    var entries = all (dialog, typeof (Gtk.Entry));
    var full_name = (Gtk.Entry) entries[0];
    var username = (Gtk.Entry) entries[1];
    var password = (Gtk.Entry) entries[2];
    var confirm = (Gtk.Entry) entries[3];

    full_name.text = "Admin";
    assert_cmpstr (username.text, EQ, "admin");
    assert_true (has_text (dialog, "Username is already taken"));
    username.text = "Not Valid";
    assert_true (has_text (dialog, "lowercase letters and numbers"));

    full_name.text = "Robin Lee";
    assert_cmpstr (username.text, EQ, "robinlee");
    assert_false (create.sensitive);
    password.text = "Tr0ub4dor-and-3-horses!";
    confirm.text = password.text;
    assert_true (create.sensitive);

    ((Gtk.DropDown) all (dialog, typeof (Gtk.DropDown))[0]).selected = 1;
    create.clicked ();
    var users = Act.UserManager.get_default ().users;
    var made = users[users.length - 1];
    assert_cmpstr (made.user_name, EQ, "robinlee");
    assert_cmpstr (made.real_name, EQ, "Robin Lee");
    assert_true (made.account_type == Act.UserAccountType.ADMINISTRATOR);
    assert_cmpstr (made.password, EQ, "Tr0ub4dor-and-3-horses!");
    assert_false (made.locked);
    users.remove_index (users.length - 1);
}

static void new_user_without_permission () {
    get_permission ().allow (false);
    var dialog = new NewUserDialog (new Gtk.Window ());
    ((Gtk.Entry) all (dialog, typeof (Gtk.Entry))[0]).text = "Robin Lee";
    var before = Act.UserManager.get_default ().users.length;
    dialog.response (Gtk.ResponseType.OK);
    assert_cmpuint (Act.UserManager.get_default ().users.length, EQ, before);
    get_permission ().allow (true);
}

static void change_password_as_admin () {
    var dialog = new ChangePasswordDialog (new Gtk.Window (), child);
    var change = button (dialog, "Change Password");
    var entries = all (dialog, typeof (Gtk.Entry));
    // Only the new password and its confirmation: an administrator is not asked for the old one
    assert_cmpuint (entries.length, EQ, 2);
    string? sent = null;
    string? old = "unset";
    dialog.request_password_change.connect ((mode, new_password, current) => {
        sent = new_password;
        old = current;
    });
    assert_false (change.sensitive);
    ((Gtk.Entry) entries[0]).text = "abc";
    ((Gtk.Entry) entries[1]).text = "abc";
    assert_true (change.sensitive);
    change.clicked ();
    assert_cmpstr (sent, EQ, "abc");
    assert_null (old);
}

static void change_password_as_oneself () {
    if (!can_judge_strength ()) {
        return;
    }
    get_permission ().allow (false);
    var dialog = new ChangePasswordDialog (new Gtk.Window (), child);
    var change = button (dialog, "Change Password");
    var entries = all (dialog, typeof (Gtk.Entry));
    assert_cmpuint (entries.length, EQ, 3);
    var current = (Gtk.Entry) entries[0];

    current.text = "guess";
    assert_cmpstr (current.get_icon_name (SECONDARY), EQ, "go-jump-symbolic");
    current.activate ();
    assert_cmpstr (current.get_icon_name (SECONDARY), EQ, "process-error-symbolic");
    assert_true (current.sensitive);

    current.text = Passwd.Handler.correct;
    current.activate ();
    assert_false (current.sensitive);

    // Without an administrator's rights a weak password is not enough
    ((Gtk.Entry) entries[1]).text = "abc";
    ((Gtk.Entry) entries[2]).text = "abc";
    assert_false (change.sensitive);
    ((Gtk.Entry) entries[1]).text = "Tr0ub4dor-and-3-horses!";
    ((Gtk.Entry) entries[2]).text = "Tr0ub4dor-and-3-horses!";
    assert_true (change.sensitive);

    string? old = null;
    dialog.request_password_change.connect ((mode, new_password, was) => old = was);
    change.clicked ();
    assert_cmpstr (old, EQ, Passwd.Handler.correct);
    get_permission ().allow (true);
}

// Only what the dialog accepts is checked: saving would talk to the real PIN service
static void pin_rules () {
    var dialog = new PinDialog (new Gtk.Window (), child);
    var save = button (dialog, "Set PIN");
    var entries = all (dialog, typeof (Gtk.PasswordEntry));
    var password = (Gtk.PasswordEntry) entries[0];
    var pin = (Gtk.PasswordEntry) entries[1];
    var confirm = (Gtk.PasswordEntry) entries[2];

    password.text = "current";
    pin.text = "12a4";
    assert_true (has_text (dialog, "A PIN is 4 to 12 digits."));
    assert_false (save.sensitive);
    pin.text = "123";
    confirm.text = "123";
    assert_false (save.sensitive);
    pin.text = "4821";
    confirm.text = "4822";
    assert_true (has_text (dialog, "The PINs do not match."));
    assert_false (save.sensitive);
    confirm.text = "4821";
    assert_true (save.sensitive);
    password.text = "";
    assert_false (save.sensitive);
    button (dialog, "Cancel").clicked ();
}

static void crop_avatar () {
    string path;
    var picture = new Gdk.Pixbuf (RGB, false, 8, 800, 600);
    picture.fill (0x336699ff);
    try {
        FileUtils.close (FileUtils.open_tmp ("avatar-XXXXXX.png", out path));
        picture.save (path, "png");
    } catch (Error e) {
        error (e.message);
    }

    var dialog = new Dialogs.AvatarDialog (path);
    var crop = (Widgets.CropView) all (dialog, typeof (Widgets.CropView))[0];
    assert_cmpint (crop.width_request, EQ, 400);
    assert_cmpint (crop.height_request, EQ, 300);
    // Three quarters of the shorter side, in the middle
    assert_cmpint (crop.get_selection ().width, EQ, 450);
    assert_cmpint (crop.get_selection ().height, EQ, 450);

    Gdk.Pixbuf? chosen = null;
    dialog.request_avatar_change.connect ((pixbuf) => chosen = pixbuf);
    button (dialog, "Change Avatar").clicked ();
    assert_cmpint (chosen.width, EQ, 200);
    assert_cmpint (chosen.height, EQ, 200);
    FileUtils.unlink (path);
}

static void set_up (void* fixture) {
    var manager = Act.UserManager.get_default ();
    manager.users.remove_range (0, manager.users.length);
    foreach (unowned var user in new Act.User[] { admin, child }) {
        user.locked = false;
        user.real_name = user == admin ? "Admin" : "Child";
        user.account_type = user == admin ? Act.UserAccountType.ADMINISTRATOR : Act.UserAccountType.STANDARD;
        manager.users.add (user);
    }
    get_permission ().allow (true);
}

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
}

// Without polkit there is no permission to hand out, and the program says why
static void permission_unavailable () {
    if (Test.subprocess ()) {
        Polkit.Permission.unavailable = true;
        get_permission ();
        return;
    }
    Test.trap_subprocess (null, 0, 0);
    Test.trap_assert_failed ();
    Test.trap_assert_stderr ("*polkit is not running*");
}

static Buses buses;

public static int main (string[] args) {
    buses = new Buses ();
    if (!Gtk.init_check ()) {
        buses.stop ();
        return 77;
    }
    Test.init (ref args);
    Log.set_always_fatal (LogLevelFlags.LEVEL_ERROR | LogLevelFlags.LEVEL_CRITICAL);
    // The subprocess case needs no styling, and has no desktop to ask for it
    if (!Test.subprocess ()) {
        Granite.init ();
    }

    admin = new Act.User ("admin", "Admin", ADMINISTRATOR);
    child = new Act.User ("child", "Child");

    var suite = new TestSuite ("accounts");
    suite.add (new TestCase ("usernames", set_up, (fixture) => usernames (), tear_down));
    suite.add (new TestCase ("removal", set_up, (fixture) => administrators_and_removal (), tear_down));
    suite.add (new TestCase ("delta-user", set_up, (fixture) => delta_user (), tear_down));
    suite.add (new TestCase ("user-item", set_up, (fixture) => user_item (), tear_down));
    suite.add (new TestCase ("password-editor", set_up, (fixture) => password_editor (), tear_down));
    suite.add (new TestCase ("new-user", set_up, (fixture) => new_user (), tear_down));
    suite.add (new TestCase ("new-user-not-allowed", set_up, (fixture) => new_user_without_permission (), tear_down));
    suite.add (new TestCase ("change-password-admin", set_up, (fixture) => change_password_as_admin (), tear_down));
    suite.add (new TestCase ("change-password-own", set_up, (fixture) => change_password_as_oneself (), tear_down));
    suite.add (new TestCase ("pin", set_up, (fixture) => pin_rules (), tear_down));
    suite.add (new TestCase ("avatar", set_up, (fixture) => crop_avatar (), tear_down));
    suite.add (new TestCase ("permission-unavailable", (fixture) => {}, (fixture) => permission_unavailable (),
                            (fixture) => {}));
    TestSuite.get_root ().add_suite ((owned) suite);
    var result = Test.run ();
    buses.stop ();
    return result;
}
