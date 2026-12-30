# Matching NOTORYX Core

NOTORYX Independent is being brought up to NOTORYX Core's look and features,
with every part written fresh here. This is the working list. It came from
reading both apps' source on 2026-12-29, not from running them, so check a row
against the current code before starting it. Sizes are the effort to build it
here: S, M or L.

Rules for every row: no code from outside projects
(`tools/check_independence.py` must pass), wording in all 18 languages, tests,
and a radio check before it's called done.

## Batch 1: look and layout (this branch)

- [x] Six Core themes (BLACKOUT, Tactical, Okabe-Ito, Night Ops, Rose Gold,
      Bubblegum), plus Automatic and High contrast
- [x] Core's fonts, leather and glow backgrounds, rounded tiles
- [x] Five tabs: Home, Chats, Nodes, Map, More, on a floating bar
- [x] Home: radio card, node counts, quick actions, SOS and Check in,
      best repeaters, trip, field tools
- [x] Chats: filters, pins, swipe to read or pin
- [x] Nodes: search and type filters

## Batch 2: radio commands the later work needs

| Command | Unlocks | Size |
|---|---|---|
| 50 binary request, push 0x8C | neighbours, access list, live sensors, fleet | M |
| 52 path discovery, push 0x8D | asking the mesh for a path | S |
| 40 / 41 custom settings | radio GPS switch and interval | S |
| 61 path hash size | choosing 1, 2 or 3 byte paths | S |
| 57 anonymous request | finding regions from repeaters | S |
| 16 / 17 share and export contact | contact sharing by the radio | S |
| 67 / 68 flood corridor | corridor, custom firmware only | S |

Already in the app's commands but with no switch yet: off-grid repeat,
telemetry privacy, extra acknowledgements (S each).

## Batch 3: everyday chat and alerts

| Feature | Now | Size |
|---|---|---|
| Offline outbox, sent on reconnect | missing | M |
| Reply from a notification | missing | S-M |
| Copy text, delete a message, mark unread, @ suggestions | missing | S each |
| Message bookmarks | missing | S |
| Message filters: own rules, spam or not spam, list of what was hidden | partial | M |
| Delivery help: why it failed and what to try | partial | S |
| Airtime cost while typing | missing | S |
| Per-channel alerts, busy channel digest | partial | S |
| Alerts: favourite back in range, quiet radio, silent link, new node | missing | S each |
| Lookalike name warning | missing | S |
| Who passed on my advert | missing | S |
| GIFs | missing | S-M |
| Contact groups, sorting, removing old nodes by itself | partial | S-M |

## Batch 4: safety, trips and teams

| Feature | Now | Size |
|---|---|---|
| Trip hub: start and end, roster, readiness, notes, dead zones, export | partial | L |
| Check-in reminder that fires with the app closed | missing | M |
| "Are you OK?" to everyone on the trip, with a tally | missing | S-M |
| App PIN and duress PIN | missing | M |
| Waypoints and routes: GPX, KML, GeoJSON, map layer | missing | M |
| Team setup by encrypted QR or file | missing | M |
| Team tracking, day replay | partial / missing | M each |
| TAK feed and map layer | missing | M |
| Checklists | missing | M |
| Communities by QR | missing | M |
| Safety messages from other apps | missing | S |

## Batch 5: repeaters and fleet

| Feature | Now | Size |
|---|---|---|
| Repeater settings form | console only | L |
| Saved logins, login help, logging back in, clock fix | missing | M |
| Access list | set only | S-M |
| Neighbours for guests | partial | S-M |
| Battery watch: trend and days to empty | missing | M |
| Fleet page and one change on many repeaters | missing | L |
| Repeater report card, path size filter help | missing | S each |
| Repeater firmware update over the air | missing | L |
| Region list, discovery and per-channel regions | partial | M |
| Live sensor updates | missing | M |

## Batch 6: map, coverage and routes

| Feature | Now | Size |
|---|---|---|
| Coverage hexagons outside wardriving, signed reports | partial | M |
| Coverage gaps, capture and compare, one page for all of it | missing | S-M each |
| Antenna coverage by terrain | missing | M |
| Line of sight between any two points | partial | M |
| Trail areas and walking routes offline | missing | L |
| Wardrive modes, noise graph, exports, guide | partial | M-L |
| Saved networks, sightings and change alerts | partial | M |
| Map area download, list view, grid formats | missing | S-M each |
| Animated message path, route ranking, typed path trace | partial | M |
| Flood corridor | partial | M |
| Node import and contacts export | missing | S each |

## Batch 7: tools, help and connections

| Feature | Now | Size |
|---|---|---|
| Settings in groups | one long page | S-M |
| Automation rules | auto-replies only | L |
| Several radios at once | one at a time | L |
| Diagnostics page and support file, radio feature list | partial | M |
| Connection page, setup guide, demo radio | partial | S-M each |
| Troubleshooting guide, What's new, plain words on privacy | missing | S each |
| Field stats, signal statistics | missing | M / S |
| MQTT: several servers, incoming packets | publish only | L |
| Colour photos over the mesh | small grey ones | L |
| Repeater ID tool for 2 and 3 byte IDs | partial | S-M |
| Finding Wi-Fi radios, buzzer switch, battery type | missing | S each |
| App and radio update notices | missing | S each |
| Widget with battery and unread, quick settings tile | partial | S-M |
| A separate theme for the phone's dark mode, chat zoom | partial | S each |
| Linux build | missing | M |

## Already ahead of Core

Radio firmware updates in the app, offline map packs from a file, High
contrast and Automatic themes, photos with no model download, small
translation models, noise history that's kept, longer telemetry history, and
importing a Core backup.
