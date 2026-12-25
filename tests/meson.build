# Built only for `meson test`
src = meson.project_source_root() / 'src'

# Fakes.vala stands in for AccountsService, polkit and the passwd program, so the tests change no account
test('accounts', executable(
        'test-accounts',
        'AccountsTest.vala',
        'Fakes.vala',
        pkgdatadir_declaration,
        src / 'Dialogs' / 'AvatarDialog.vala',
        src / 'Dialogs' / 'ChangePasswordDialog.vala',
        src / 'Dialogs' / 'NewUserDialog.vala',
        src / 'Dialogs' / 'PinDialog.vala',
        src / 'Misc' / 'DeltaUser.vala',
        src / 'Misc' / 'Pin.vala',
        src / 'Misc' / 'Utils.vala',
        src / 'Widgets' / 'CropView.vala',
        src / 'Widgets' / 'ErrorRevealer.vala',
        src / 'Widgets' / 'PasswordEditor.vala',
        src / 'Widgets' / 'UserItem.vala',
        dependencies: [
            dependency('gee-0.8'),
            dependency('gio-2.0'),
            dependency('gio-unix-2.0'),
            dependency('glib-2.0'),
            dependency('gnome-desktop-4'),
            dependency('gobject-2.0'),
            dependency('granite-7'),
            dependency('gtk4'),
            dependency('libadwaita-1'),
            dependency('pwquality'),
            posix_dep,
            meson.get_compiler('c').find_library('m'),
        ],
        build_by_default: false,
    ),
    env: ['DBUS_SYSTEM_BUS_ADDRESS=unix:path=/nonexistent'],
)
