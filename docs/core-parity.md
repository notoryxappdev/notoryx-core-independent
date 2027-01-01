# Matching NOTORYX Core

NOTORYX Independent is being brought up to NOTORYX Core's look and features,
with every part written fresh here. This is the working list. It came from
reading both apps' source on 2026-12-29, not from running them, so check a row
against the current code before starting it. Sizes are the effort to build it
here: S, M or L.

Rules for every row: no code from outside projects
(`tools/check_independence.py` must pass), wording in all 18 languages, tests,
and a radio check before it's called done.

## Batch 1: look and layout

- [x] Six Core themes (BLACKOUT, Tactical, Okabe-Ito, Night Ops, Rose Gold,
      Bubblegum), plus Automatic and High contrast
- [x] Core's fonts, leather and glow backgrounds, rounded tiles
- [x] Five tabs: Home, Chats, Nodes, Map, More, on a floating bar
- [x] Home: radio card, node counts, quick actions, SOS and Check in,
      best repeaters, trip, field tools
- [x] Chats: filters, pins, swipe to read or pin
- [x] Nodes: search and type filters

## Batch 2: radio commands the later work needs

Tested against a scripted radio, not yet on a real one.

- [x] Asking a repeater or room server (50, 57): neighbours, who has access,
      owner's note, regions it passes on
- [x] Asking the mesh for a path (52)
- [x] The radio's own GPS: on or off, and how often (40, 41)
- [x] Path ID size, 1 to 3 bytes (61)
- [x] Passing a contact on, and sharing its signed card (16, 17)
- [x] Repeat for others, with the allowed frequencies (60)
- [x] Extra delivery receipts, and who can read battery, position and sensors
- [x] Region name for area messages (68)
- [ ] Planning an area route (67): the command is in, its map screen comes with
      "Flood corridor" in batch 6

## Batch 3: everyday chat and alerts

Tested against a scripted radio, not yet on a real one. The notification
buttons haven't been tried on a phone yet either.

- [x] Writing while the radio is away: it waits in the chat and goes out when
      the radio is back, for up to 24 hours
- [x] Replying from a notification, and marking as read there
- [x] Copying text, deleting a message, marking unread, names to tap after an @
- [x] Bookmarks
- [x] Message filters: your own rules, spam or not spam, and a list of what was
      hidden and why
- [x] Delivery help: why a message didn't arrive and what to try
- [x] How long a message takes to send, shown while typing
- [x] Alerts for each chat, and one summary for a busy channel
- [x] Alerts: a favourite is back, your radio hears nothing, it stopped
      answering, a new node
- [x] A warning when a name looks like a favourite's
- [x] Who passed on my advert
- [x] GIFs, loaded only once you turn them on
- [x] Contact groups, sorting, and removing old contacts by itself
- [x] Web links that open in the browser, clearing a chat, a line above what's
      new, the date on older messages
- [x] Notifications that go once the chat is read, and an entry for each kind
      in Android's settings

A second comparison on 2026-12-30 found more, still to do:

| Feature | Now | Size |
|---|---|---|
| Whether a repeater passed on your channel post, and how often | adverts only | M |
| One switch each for direct message and channel alerts | chat by chat | S |
| How much of a message an alert shows | follows the app lock | S |
| Opening a chat at the first new message | line only | S |
| A person's details from their chat | missing | S |
| Spam filter off for one channel; the same spam from several names | missing | S-M |
| New messages read aloud by themselves | by hand | S |
| Translating by itself, and before sending | by hand | M |
| Channel messages your radio missed, from the internet | missing | M |
| Asking the online analyzer about one message | whole radio only | S |
| Tapping a quote to go to the message, more emoji | missing | S |
| Finding a chat by name, your own order of chats | pins only | S |
| Number of tries, Cyrillic to Latin letters | fixed / missing | S each |

## Batch 4: safety, trips and teams

Tested against a scripted radio, not yet on a real one or on a phone. The PIN
store, the reminder with the app closed, the camera, the file dialogs and the
TAK feed all need a real device.

- [x] Trip page: plan, start and end, roster, readiness, notes, dead zones (also
      on the map), export
- [x] Check-in reminder that fires with the app closed
- [x] "Are you OK?" to everyone on the trip, with a tally of who answered
- [x] App PIN, and a duress PIN that opens the app with the private parts
      out of sight; nothing is deleted or sent
- [x] Waypoints and routes: GPX, KML and GeoJSON in and out, map layer
- [x] Team setup by encrypted code, as a QR or a file
- [x] Team tracking on a private channel, and replaying a day
- [x] TAK: positions out to a TAK app, and its positions on the map
- [x] Checklists, with runs and a history
- [x] Communities by QR
- [x] Safety check-ins from other apps shown in plain words

Team tracking runs only while the app is open.

## Batch 5: repeaters and fleet

Tested against a scripted radio, not yet on a real repeater. The exact replies
of repeater firmware, waits over several hops and the phone's password store
all need real devices.

- [x] Repeater settings form: reads each setting, saves only what changed and
      reads it back
- [x] Saved logins, help when a login fails, logging back in, setting a
      repeater's clock
- [x] Battery watch: trend and days to empty, with alerts
- [x] Fleet page, and one change on many repeaters with undo
- [x] Repeater report card, help with the path width filter
- [x] Starting a repeater's firmware update over the air
- [x] A region for each channel, and one region list from several repeaters
- [x] Live sensor updates, and refreshing telemetry by itself

## Batch 6: map, coverage and routes

Tested against a scripted radio and made up replies from map services, not yet
on a real radio or phone. Driving, GPS while standing still, real map
downloads and the area limit on capable firmware all need real devices.

- [x] Coverage hexagons outside wardriving, signed reports, sharing with other
      maps
- [x] Coverage gaps, capture and compare, one page for all of it
- [x] Antenna coverage by terrain
- [x] Line of sight between any two points
- [x] Trail areas and walking routes offline
- [x] Wardrive modes, noise graph, exports, guide
- [x] Saved networks, sightings and change alerts
- [x] Map area download, list view, grid formats
- [x] Message path you can play, route ranking, typed path trace
- [x] Flood corridor
- [x] Node import and contacts export

## Batch 7: tools, help and connections

Tested against scripted radios and made up servers, not yet on a real radio or
phone. Several Bluetooth links at once, a real MQTT server, photos over the
air, the Android widget and tile, and the Linux app all need real devices.

- [x] Settings in groups, with a search
- [x] Automation rules and bot commands
- [x] Several radios at once, up to three
- [x] Diagnostics page, support file and radio feature list
- [x] Connection page, setup guide and demo radio
- [x] Troubleshooting guide, What's new, plain words on privacy
- [x] Field statistics and signal statistics
- [x] MQTT: several servers and incoming packets
- [x] Colour photos over the mesh, in a format of our own that Core can't read
- [x] Repeater ID tool for 2 and 3 byte IDs
- [x] Finding Wi-Fi radios, buzzer switch, battery type
- [x] App and radio update notices
- [x] Widget with battery and unread, quick settings tile
- [x] A separate theme for the phone's dark mode, chat zoom
- [x] Linux build

## Batch 8: chat extras

Tested against scripted radios and made up servers, not yet on a real radio or
phone.

- [x] Whether a repeater passed on your channel message, how often and by whom
- [x] Asking the online analyzer who heard one message
- [x] Channel messages your radio missed, from the internet, for a chosen area
- [x] Calls for help in the open emergency format raise the alarm
- [x] Tapping a quote goes to the message, and a chat opens at the first new one
- [x] More emoji to react with
- [x] A person's details, route, readings and commands from their chat
- [x] Searching chats by name, your own order and other sort orders
- [x] Switches for direct and channel alerts, and how much an alert shows
- [x] Spam filter: skip a channel, several names, long runs, number of copies
- [x] Reading new messages aloud by themselves
- [x] Translating new messages by themselves, and your own before sending
- [x] Shorter Cyrillic messages with letters that look the same
- [x] Number of tries for a direct message

## Batch 9: what a fresh comparison found

Tested against scripted radios and made up servers, not yet on a real radio,
phone or car.

- [x] Map: filters, press and hold, shared places as a layer, guessed places,
      a dark map, names beside markers, which reading is shown
- [x] Sharing files and text to other apps, opening a place in the map app
- [x] Choosing units, with Fahrenheit
- [x] Messages read out and answered by voice in the car
- [x] App links on iPhone and Mac, finding Wi-Fi radios on iPhone
- [x] A region for one repeater or room
- [x] More bot commands, and choosing who and where they answer
- [x] Weather warnings posted to a channel
- [x] Always flood, or always one route, for one contact
- [x] Notices when radio settings look wrong or a route looks old
- [x] Packet log filters, details and CSV
- [x] Zone alerts around waypoints and along routes
- [x] Repeater console help and history, ping with several tries
- [x] Path graph with periods, fleet history from an Ops station
- [x] Channels by typed key, hopping rules in the firmware, adverts when moving
- [x] Tracks from the radio's GPS, and rounded for privacy
- [x] More trip checks, health score with noise, bookmarks for one chat
- [x] Copying your own signed advert, undoing an added node

## Batch 10: behaviour and looks, compared once more

Tested against scripted radios, not yet on a real radio or phone.

- [x] A PIN that quietly calls for help, off by default, with a way to practise
- [x] Chats: swipe to reply, one plus menu, Enter sends, the chat list beside
      the open chat on wide screens
- [x] A full page for each contact, and who may read battery and position
- [x] Nodes: last heard on every row, and "Show all" when filters hide some
- [x] Repeater pages in sections, with the repeater's own clock
- [x] Back goes Home first and keeps the radio connected
- [x] The SOS button with a screen reader, a keyboard and no animations
- [x] Map zoom buttons, quick filters and a card for each node
- [x] Settings first under More, one search, and a clearer Connect page
- [x] One signal colour scale for both apps
- [x] Direct messages in order, and waiting times learned from each contact
- [x] Missed answers while connecting no longer end the connection
- [x] One notification for each chat, unread number on the icon (Apple)
- [x] Plain words for Bluetooth, USB and storage errors
- [x] USB radios on Windows, and telling two of the same model apart

Later: a version for the web browser, and updating repeaters over LoRa through
a second radio once the app has been tried on real radios.

## Already ahead of Core

Radio firmware updates in the app, offline map packs from a file, High
contrast and Automatic themes, photos with no model download, small
translation models, noise history that's kept, longer telemetry history, and
importing a Core backup.
