# NOTORYX Independent on Linux

An early version for PCs with an Intel or AMD processor (64 bit). It is built
automatically on Ubuntu 24.04. **Nobody has tried it with a radio yet**, so
expect rough edges.

## Start it

1. Unpack the `tar.gz` where you want to keep it, and keep the folder
   together: the program needs the `lib` and `data` folders next to it.
2. Run `./notoryx_independent`.
3. To get it in your app menu, run `./add-to-menu.sh`. It only writes one file
   in your home folder. Run it again if you move the folder.

It needs GTK 3 and libsecret, which most desktops already have. On Ubuntu and
Debian: `sudo apt install libgtk-3-0 libsecret-1-0`. The system has to be about
as new as Ubuntu 24.04, or newer.

## Connect a radio

**USB.** Most systems only let some accounts use serial ports. If the app says
your account isn't allowed to, add yourself to the group that is, then log out
and in again:

- Ubuntu, Debian, Fedora: `sudo usermod -aG dialout "$USER"`
- Arch: `sudo usermod -aG uucp "$USER"`

`ls -l /dev/ttyACM0` shows the group on your system. Never run the app as
administrator to get around this.

**Bluetooth.** Uses the system's own Bluetooth service (BlueZ). Pair the radio
in your desktop's Bluetooth settings first, and check there that the PIN is the
one on your radio. The app never answers a pairing question for you.

**Wi-Fi.** Radios on your network work as on a phone.

## What works and what doesn't

| Feature | On Linux |
|---|---|
| Chats, contacts, map, tools | Yes |
| Bluetooth, USB and Wi-Fi radios | Built in, not tried with a radio yet |
| Notifications | Yes, in a normal desktop session. No reply button |
| Saved passwords and keys | Yes, with a keyring such as GNOME Keyring or KWallet. Without one they are not kept |
| Location | Yes, if GeoClue is running and allows it |
| Choosing and saving files | Yes |
| App lock | With the app's own PIN. There is no fingerprint or system unlock |
| Encrypted chat history | Not switched on by itself, as it is on phones |
| Scanning QR codes with a camera | No. Paste the link instead |
| Reading messages aloud | No |
| Translating messages on the device | No |
| Bluetooth firmware updates | No |
| Check-in reminder while the app is closed | No |
| Blocking screenshots | No |
| Home screen widget, quick settings tile, icon shortcuts | No, those belong to Android |

## Build it yourself

    sudo apt install clang cmake ninja-build pkg-config libgtk-3-dev \
        liblzma-dev libsecret-1-dev
    flutter build linux --release

The result is in `build/linux/x64/release/bundle`.
