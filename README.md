<p align="center">
  <img src="docs/banner.jpg" alt="NOTORYX Independent: the steel eagle-N emblem with the words NOTORYX Independent, Engineered for independence">
</p>

# NOTORYX Independent

Off-grid messaging over your [MeshCore](https://meshcore.io/) LoRa radio,
for Android, Mac and Windows (iPhone builds in CI). A companion app written
from scratch for this repository, part of the NOTORYX family. MIT licensed.

<table>
  <tr>
    <td><img src="docs/screenshots/home.png" width="220" alt="Home tab in the BLACKOUT theme: the radio's battery and signal, node counts, quick actions, SOS and Check in"></td>
    <td><img src="docs/screenshots/conversation.png" width="220" alt="The #trail channel with received messages, a SARNEG message with a tap-to-decode line, and one sent message"></td>
    <td><img src="docs/screenshots/nodes.png" width="220" alt="Nodes tab with search, type filters, repeaters, people and a room in their chosen colours, one marked stale"></td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/traffic.png" width="220" alt="Live Traffic map with an advert drawn hop by hop and its route card"></td>
    <td><img src="docs/screenshots/node.png" width="220" alt="Node details for a repeater, with Open, Route, Compass, Terrain, Photo or colour, Journal and Telemetry buttons"></td>
    <td><img src="docs/screenshots/terrain.png" width="220" alt="Terrain profile showing a hill cutting into the Fresnel zone, 38% clear"></td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/compass.png" width="220" alt="Compass arrow pointing to a repeater 17 km away, turn right 23 degrees"></td>
    <td><img src="docs/screenshots/settings.png" width="220" alt="Radio settings: name, position, transmit power and LoRa settings"></td>
    <td><img src="docs/screenshots/sarneg.png" width="220" alt="SARNEG code word screen with the word hidden, a not-encryption warning, and change, share and scan buttons"></td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/appearance.png" width="220" alt="Appearance with the eight themes, BLACKOUT selected"></td>
    <td><img src="docs/screenshots/background.png" width="220" alt="Chats on frosted glass cards over a blue and purple mesh gradient"></td>
    <td>Screens rendered from the app with a test radio and made-up names and places, in the default BLACKOUT theme (December 29, 2026). Regenerate them with <code>flutter test tools/screenshots --update-goldens</code>.</td>
  </tr>
</table>

## Status

Test builds are out on the releases page. **Test 62** fixes three
things that the first test with real radios found, one of them about the SOS. Test 61 makes chats,
contacts, repeaters and the map easier to use, sends messages in order, and can call for
help from a second PIN. It also adds map filters, sharing to other apps, miles and °F,
messages in the car, kept routes and US weather warnings. Test 59 is
the biggest one so far: a new
look with five tabs, safety tools, trips and teams, repeater care, coverage and route
tools, automation, several radios at once, and many chat extras. Its features are listed in
[docs/core-parity.md](docs/core-parity.md). Test 58 added
**frequency hopping** settings for radios whose firmware supports it and loads chats in
pages. Test 57 shows which
saved radio is which when two share a name, and fixes the QR scanner's messages. Test 56 added
scanning a QR code **from a photo** and a path trace that shows **where a route stops**. Test 55 added
a **Tools tab** with search, a **Get started** list and a **mesh health score**. Test 54 added
opt-in **network stats sharing** for the live network numbers on meshmayhem.org (off by
default). Tests 52 and 53 added sort chats by most-recent message, scroll to oldest unread, a CLI firmware guard and
confirmation for destructive commands, a **reachability label** for contacts, telemetry subscribe
on connect (firmware v1.18+), **in-app nRF52 firmware updates** over Bluetooth (Nordic DFU),
a **Who Relays Me** screen, a **relay attribution badge** on messages, **deep-link sharing**
(open a contact or position from a link or QR code), and **path trace on the map** (tap a node
to see the route its messages took). Get it from
[notoryx-core-independent-releases](https://github.com/notoryxappdev/notoryx-core-independent-releases/releases),
which also explains which file to pick and how to get automatic updates
with Obtainium.

Many features have only been checked by automated tests and CI so far, not
on real radios. Until this app matches the current NOTORYX Core, that one
keeps shipping from
[notoryx-core-releases](https://gitlab.com/notoryx1/notoryx-core-releases)
and stays the one to use every day. The two install side by side:

| | Current NOTORYX Core | This app (NOTORYX Independent) |
|---|---|---|
| Android app ID | `com.bastionmesh.bastion` | `com.bastionmesh.notoryx_core` |
| Mac bundle ID | `com.bastionmesh.bastion` | `com.bastionmesh.notoryxCore` |

## What it does

**Connecting**
- Bluetooth, USB (Android, Mac and Windows) or Wi-Fi to a MeshCore companion
  radio; firmware v1.18 is the main target. USB on Windows is new and has not
  been tried with a radio yet.
- Reconnects by itself, and stays connected in the background on Android.
- Change the radio's name, position, power and LoRa settings, or pick your
  area's usual settings from local and community presets.
- **In-app nRF52 firmware updates** over Bluetooth (Nordic DFU) for supported
  radios.

**Messages**
- Channel and direct messages with retries, flood fallback and resend, the
  route each message took, and what to try when one didn't arrive.
- **Write while the radio is away**: the message waits in its chat and goes out
  when the radio is back.
- Unread counts, search, quick messages, drafts, reactions, replies,
  forwarding, scheduled messages, bookmarks, and names to tap after an @.
- Notifications you can **reply to without opening the app**, alert levels for
  each chat, and one summary for a busy channel.
- **Message filters**: your own rules, hiding posts like the ones you mark as
  spam, and a list of everything hidden and why.
- **GIFs** sent as a short code, off until you turn them on.
- Auto-replies, bot commands, read aloud, on-device translation, link
  previews and images from links (tap to load), and tiny photos over the
  mesh.
- Signed SOS and channel posts, blocking, highlighted mentions, and
  opt-in community moderation.
- **Relay attribution badge** on messages (which repeater carried each
  received message).
- **SARNEG code words** (Radio settings → SARNEG code word): send grid
  references, frequencies and times as letters instead of digits, from a
  10-letter word your team agrees on. A SARNEG button codes the numbers
  before you press Send, received `[SARNEG]` messages get a tap-to-decode
  line, and the word is shared by QR code or text, with optional words for
  given days. Copied text and decoded results clear after a minute, and the
  app warns about well-known words. The same format works in every NOTORYX
  app. It keeps numbers away from a casual listener; it is **not
  encryption**.

**Nodes and the map**
- Contacts with QR sharing, favourites, your own groups, sorting, a contact
  meter, and ways to make room when the radio is full, by itself if you like.
- A warning when a contact's name could be taken for a favourite's.
- A photo or colour for any node, shown wherever it appears (on this phone
  only).
- Map that keeps the places you've viewed for use with no signal (up to
  500 MB), plus your own MBTiles packs; track log with GPX export, zone
  and trail alerts, wardrive coverage map.
- **Terrain check:** ground profile between you and a node, with its
  Fresnel zone and a clear / partly blocked / blocked verdict.
- **Live Traffic map** of packets heard, hop by hop, a stale-node badge and
  range rings around your position.
- **Compass:** an arrow to any node, from your radio's or your phone's
  position.
- Node journal, timeline, telemetry and noise-floor history, path trace and
  **path trace on the map** (tap a node to see the route its messages took),
  route view and picker, path graph, observer reach, packet log, and a
  nearby repeater test.
- **Reachability label** on each contact (can this node be reached right now).
- **Who Relays Me** screen (which repeaters carry your traffic), and **who
  passed on my advert** (send one and watch which repeaters pick it up).
- **Ask the mesh for a path** to a contact, see the way there and back, and
  use it as the route.
- **Deep-link sharing**: open a contact or position from a link, QR code or
  another app.

**Repeaters and rooms**
- Log in, status, console, ping, neighbours by name and signal, who has
  access and changing it, the regions a repeater passes on, its owner's
  note, repeater names and IDs, antenna hunt, network scan across presets,
  MQTT packet feed.

**Your radio**
- Repeat for others (on the frequencies the radio allows), path ID size,
  extra delivery receipts, the radio's own GPS, and who can read its
  battery, position and sensors.

**Safety and field work**
- SOS that repeats until answered, SOS relay, check-ins to up to six trip
  contacts, trip brief, field log, SALUTE and 9-Line reports, field guide.
- Alerts when a favourite is back in range, your radio hears nothing or stops
  answering, or a new node appears.

**Look and privacy**
- **BLACKOUT** theme by default (black and steel grey, with red and amber
  kept for warnings), plus Tactical, Okabe-Ito for colour blindness, Night Ops,
  Rose Gold, Bubblegum, Automatic and High contrast; chat text size; backgrounds (solid, gradient, mesh gradient or your
  own photo) with frosted-glass lists that keep text at 4.5:1 contrast.
- App lock, encrypted chat history, encrypted backup and restore,
  identity key backup.
- **Opt-in network stats** (Radio settings → Share network stats), off by
  default: a small summary of what your radio hears (packet count, best
  signal, most hops, scrambled node IDs) for the live network numbers on
  meshmayhem.org. Never messages, names or locations.
- 18 languages (AI-translated) with a language picker.

What leaves the phone, and when, is in [`docs/PRIVACY.md`](docs/PRIVACY.md).

## The independence rule

No code from meshcore-open goes into this repository, copied or adapted.
Everything is written from MeshCore's
[companion protocol](https://github.com/meshcore-dev/MeshCore/blob/main/docs/companion_protocol.md)
and the firmware source.

CI enforces this: `tools/check_independence.py` compares every source file
against the latest meshcore-open and fails on any copied block or leftover
name. Run it locally before pushing:

```bash
git clone --depth 1 https://github.com/zjs81/meshcore-open.git /tmp/meshcore-open
python3 tools/check_independence.py /tmp/meshcore-open .
```

## Development

```bash
flutter pub get
flutter analyze
flutter test
```

To refresh the screenshots above after a UI change:

```bash
flutter test tools/screenshots --update-goldens
```

The screenshots use the Roboto and Material Icons fonts from the Flutter
SDK cache. That Roboto has no arrow glyphs (`→`), which phones draw from a
fallback font; set `SCREENSHOT_FONTS` to a folder with the same file names
(for example Roboto with arrows added) to render them.

<!-- disclaimer:start -->
## Disclaimer

### Radio use and FCC rules

NOTORYX Independent is software that controls a radio. It doesn't certify a transmitter, grant a license or decide whether a setting is legal. You are responsible for what your radio transmits. Before you transmit, check your exact radio, antenna, firmware, settings and region against the manufacturer's instructions and the rules that apply to you. A region, a preset or a channel name in the app, or a frequency such as 915 MHz, is not proof of compliance.

- **United States, license-free use (FCC Part 15):** check the equipment authorization for your device and follow its conditions on antenna, power, installation and RF exposure. Being inside 902–928 MHz doesn't make every radio, antenna, power level, bandwidth or operating mode legal. Part 15 devices must not cause harmful interference and must accept any they receive. If the FCC tells you to stop because of harmful interference, stop until it is fixed.
- **Amateur radio (FCC Part 97):** if you operate under amateur rules instead, you need the right license and must follow the rules on bands, station identification and permitted traffic. Messages encoded to obscure their meaning are restricted, so don't assume that mesh encryption is allowed on amateur bands. SARNEG code words hide meaning too, so don't use them on amateur bands.
- **Outside the United States:** follow your own regulator. Frequencies, power, antenna limits, permitted modes and duty-cycle limits differ, so don't copy settings from another country without checking.
- **Frequency hopping:** turning hopping on, or passing a rule check in the software, doesn't make a radio compliant. The checks are estimates, not a certification.

Official references: [FCC equipment authorization search](https://apps.fcc.gov/oetcf/eas/reports/GenericSearch.cfm), [47 CFR § 15.5 (Part 15 conditions)](https://www.ecfr.gov/current/title-47/section-15.5), [§ 15.203 (antennas)](https://www.ecfr.gov/current/title-47/section-15.203), [§ 15.247 (spread-spectrum and digitally modulated devices)](https://www.ecfr.gov/current/title-47/section-15.247) and [§ 97.113 (prohibited amateur transmissions)](https://www.ecfr.gov/current/title-47/section-97.113). This is general information, not legal advice or a ruling on your equipment.

### Privacy and limits

- **Off-grid doesn't mean anonymous.** Public channels, node names, adverts and shared positions can be seen by anyone in range, and online too if a node that hears them passes them on. Before you share an export, log or screenshot, take out private messages, node IDs, addresses, locations and keys.
- **What stays and what leaves.** There are no accounts, ads or usage analytics. Messages, contacts and settings are kept in the app's private storage. Online maps and elevation checks contact outside services, which see your IP address. MQTT, the coverage map, community moderation and network stats sharing are off until you turn them on.
- **Testing is limited.** These are test builds. Many features have only been checked by automated tests, not on real radios.
- **Not for emergencies or life safety.** SOS, check-ins and alerts only reach people on the mesh who are in range. They don't contact 911 or any emergency service, and delivery is never guaranteed. Carry another way to call for help, such as a phone, a satellite messenger or a locator beacon.
<!-- disclaimer:end -->

## License

MIT, see [`LICENSE`](LICENSE). Vendored third-party code keeps its own
license: `third_party/usb_serial` is BSD-3-Clause (see its `LICENSE`).
Dependencies are listed in `pubspec.yaml` with their own licenses.
