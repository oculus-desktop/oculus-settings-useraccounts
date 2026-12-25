// Stand-ins on private buses, so that no test reaches the person's own session or the system

// systemd-homed and locale1, on the private system bus
[DBus (name = "org.freedesktop.home1.Manager")]
public class FakeHome : Object {
    public GenericSet<string> homes = new GenericSet<string> (str_hash, str_equal);

    [DBus (visible = false)]
    public void set_homed (string? name) {
        lock (homes) {
            if (name == null) {
                homes.remove_all ();
            } else {
                homes.add (name);
            }
        }
    }

    public void get_home_by_name (string name, out uint32 uid) throws DBusError, IOError {
        uid = 60001;
        lock (homes) {
            if (!homes.contains (name)) {
                throw new DBusError.FAILED ("No such home");
            }
        }
    }
}

[DBus (name = "org.freedesktop.locale1")]
public class FakeLocale : Object {
    public string[] locale {
        owned get { return { "LC_TIME=C", "LANG=fr_FR.UTF-8" }; }
    }
}

// Granite asks AccountsService for the person's colour scheme
[DBus (name = "org.freedesktop.Accounts")]
public class FakeAccounts : Object {
    public ObjectPath find_user_by_name (string name) throws DBusError, IOError {
        return new ObjectPath ("/org/freedesktop/Accounts/User1000");
    }

    public ObjectPath find_user_by_id (int64 uid) throws DBusError, IOError {
        return new ObjectPath ("/org/freedesktop/Accounts/User1000");
    }
}

// Answers from a thread of its own: the program calls these services and waits
public class HomeServices {
    public FakeHome home = new FakeHome ();
    private int ready = 0;

    public HomeServices (string address) {
        new Thread<void> ("fake-services", () => {
            var context = new MainContext ();
            context.push_thread_default ();
            try {
                var bus = new DBusConnection.for_address_sync (address,
                    DBusConnectionFlags.AUTHENTICATION_CLIENT | DBusConnectionFlags.MESSAGE_BUS_CONNECTION);
                bus.register_object ("/org/freedesktop/Accounts", new FakeAccounts ());
                bus.register_object ("/org/freedesktop/home1", home);
                bus.register_object ("/org/freedesktop/locale1", new FakeLocale ());
                foreach (unowned var name in new string[] { "org.freedesktop.home1", "org.freedesktop.locale1", "org.freedesktop.Accounts" }) {
                    bus.call_sync ("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
                                   "RequestName", new Variant ("(su)", name, 0), null, DBusCallFlags.NONE, -1);
                }
            } catch (Error e) {
                error (e.message);
            }
            AtomicInt.set (ref ready, 1);
            new MainLoop (context).run ();
        });
        while (AtomicInt.get (ref ready) == 0) {
            Thread.usleep (1000);
        }
    }
}

// A session bus and a system bus of the program's own. Start them before GTK: starting one forks, and a fork with
// graphics drivers loaded can hang as it exits
public class Buses {
    public HomeServices services;
    private TestDBus system = new TestDBus (TestDBusFlags.NONE);
    private TestDBus session = new TestDBus (TestDBusFlags.NONE);

    public Buses () {
        // A private bus hides the display, so that is put back
        var display = Environment.get_variable ("DISPLAY");
        system.up ();
        Environment.set_variable ("DBUS_SYSTEM_BUS_ADDRESS", system.get_bus_address (), true);
        session.up ();
        if (display != null) {
            Environment.set_variable ("DISPLAY", display, true);
        }
        services = new HomeServices (system.get_bus_address ());
    }

    public void stop () {
        session.stop ();
        system.stop ();
    }
}
