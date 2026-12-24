# Netlogger Client (unofficial)

An unofficial, read-only companion for following [NetLogger](https://netlogger.org) nets. Not affiliated with, endorsed by, or connected to NetLogger or its authors.

Two apps share one data contract and one set of synthetic fixtures:

- `web/`: a TypeScript web app plus one small server that fetches, caches and normalises NetLogger data to JSON, so every browser shares one upstream request budget. Runs on a home server and is reachable only over a private tailnet.
- `ios/`: a native SwiftUI iPhone app (iOS 26+) that calls NetLogger directly with its own persisted rate limiter.

## What it does

- Active nets: frequency, band, mode, net control, monitoring count, elapsed time; search, band filter, favourites pinned on top.
- Live net: check-in list with the station being worked marked, search, station details, read-only chat (AIM), monitors, visible data age, and a notice when a net closes while open.
- Turn alert: with your call sign saved, tells you when you are next and when you are up, while the net is open and the app is in the foreground.
- Past nets and their check-ins.
- Personal contact log stored on the device: RST sent/received, notes, band/mode/frequency prefilled from the net, UTC time, duplicate warning, edit, delete, ADIF export.
- Settings: call sign, name, grid, km or miles. Bearing and distance from your grid when a station has a grid.
- NetLogger system messages, sanitised.

## What it does not do

The public NetLogger XML Data Service (specification 1.3.5) is read-only. **Checking in to a net, sending chat (AIM), subscribing to or monitoring a net, and opening or running a net are not included.** Those need developer access that is not part of the public specification. This project does not use undocumented endpoints.

## Privacy

NetLogger responses can contain street addresses, ZIP codes and IP addresses. Both apps drop those fields in the parser. They are never shown, stored, logged or committed. All fixtures in this repo are synthetic.

## Rate limits

NetLogger limits calls per minute per address: active nets 1, check-ins 3, past nets 1, past net check-ins 10, chat 3, monitors 1. Both apps enforce these before sending, and on HTTP 429 stop all calls until `Retry-After` has passed. Devices on one home network probably share NetLogger's limit, so a phone and the web server on the same connection draw from the same budget.

## Layout

- `contract/`: shared data contract (JSON Schema plus notes).
- `fixtures/`: synthetic NetLogger XML responses and the expected normalised JSON.
- `docs/DESIGN.md`: design notes.
- `docs/NEW-STRINGS.md`: every user-facing string, as readable placeholders for the owner to rewrite.
