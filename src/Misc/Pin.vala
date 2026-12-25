/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

// PIN sign-in, through the oculus-pin service (see oculus-desktop/oculus-keyring)
namespace SwitchboardPlugUserAccounts.Pin {
    private const string SOCKET_PATH = "/run/oculus-pin.sock";
    // Set by tests to use a stand-in service instead
    public string? socket_path;

    public struct Status {
        bool available;
        bool enrolled;
    }

    // Sends the fields NUL separated and returns the reply's fields
    private async string[] request (string[] fields) throws Error {
        var client = new SocketClient ();
        var connection = yield client.connect_async (new UnixSocketAddress (socket_path ?? SOCKET_PATH), null);

        var message = new ByteArray ();
        for (int i = 0; i < fields.length; i++) {
            if (i > 0) {
                message.append ({ 0 });
            }

            message.append (fields[i].data);
        }

        yield connection.output_stream.write_all_async (message.data, Priority.DEFAULT, null, null);
        Memory.set (message.data, 0, message.len);
        connection.socket.shutdown (false, true);

        var buffer = new uint8[256];
        size_t length;
        yield connection.input_stream.read_all_async (buffer[0:255], Priority.DEFAULT, null, out length);

        string[] reply = {};
        size_t start = 0;
        for (size_t i = 0; i <= length; i++) {
            if (i == length || buffer[i] == 0) {
                reply += ((string) buffer[start:i]).substring (0, (long) (i - start));
                start = i + 1;
            }
        }

        return reply;
    }

    public async Status get_status (string user_name) {
        try {
            var reply = yield request ({ "status", user_name });
            if (reply.length == 3 && reply[0] == "ok") {
                return { reply[1] == "yes", reply[2] == "yes" };
            }
        } catch (Error e) {
            debug ("PIN sign-in is not available: %s", e.message);
        }

        return { false, false };
    }

    // Returns "ok", "wrong-password", "weak-pin", "password-too-long", "unavailable" or "error"
    public async string enroll (string user_name, string password, string pin) {
        try {
            var reply = yield request ({ "enroll", user_name, password, pin });
            return reply[0];
        } catch (Error e) {
            warning ("Could not set up the PIN: %s", e.message);
            return "error";
        }
    }

    // After a password change: a PIN keeps working, and gives the new password from now on. The PIN itself is not needed.
    public async void update (string user_name, string new_password) {
        // The change may still be on its way through the account services
        for (int attempt = 0; attempt < 10; attempt++) {
            try {
                var reply = yield request ({ "update", user_name, new_password });
                if (reply[0] != "wrong-password") {
                    return;
                }
            } catch (Error e) {
                debug ("Could not update the PIN: %s", e.message);
                return;
            }

            Timeout.add (500, update.callback);
            yield;
        }
    }

    public async void remove (string user_name) {
        try {
            yield request ({ "remove", user_name });
        } catch (Error e) {
            debug ("Could not remove the PIN: %s", e.message);
        }
    }
}
