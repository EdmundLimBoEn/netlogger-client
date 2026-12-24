# Shared data contract (v1)

Both apps parse NetLogger XML into these shapes. The web server returns them as JSON; the iOS app builds the same shapes in Swift. Shared fixtures in `fixtures/` pin the behaviour: each `fixtures/xml/*.xml` has an expected result in `fixtures/expected/*.json`.

Schema: `contract/schema.json`.

## Parsing rules (both apps)

1. Responses are **ISO-8859-1** (Latin-1). Decode as Latin-1 unless the XML declaration or HTTP `Content-Type` names another charset. Never assume UTF-8.
2. Ignore unknown elements and attributes. Do not depend on element order or on optional elements being present. Missing text is `""` for strings and `null` for numbers.
3. Element names are matched case-insensitively and trimmed (the spec samples contain `< ServerName >`). The PDF text layer drops "ti" ligatures; the real tag is `CreationDateUTC` and `aim_time`.
4. **Drop at the parser, before anything else sees the data:** `Street`, `Zip`, `IP_ADDR`, `srcIP`, and any element whose name contains `street`, `zip`, `postal`, `address` or `ip` (case-insensitive), except nothing else is known to match. Dropped values must never appear in normalised output, caches, logs, error messages or committed files.
5. `Header/Warning` nodes are collected into `warnings` and written to developer logs only (never shown in the UI, and sanitised of dropped fields).
6. Frequency and band are free text. Keep `frequency` and `band` exactly as typed (trimmed). `frequencyMHz` is a number only when the text is unambiguous: optional spaces, one decimal point or none, optional trailing `MHz`/`kHz` (kHz divided by 1000), and the result within 0.1 to 1300 MHz. `"3.964.20"` (two dots) and `"50241"` (no unit, out of range) give `null`. `adifBand` comes from the band text when it names a band (`80m`, `2m`, `70cm`...), otherwise from `frequencyMHz` when that falls inside one ADIF band, otherwise `null`.
7. `NetControl` can be blank; show a readable placeholder such as "No net control listed".
8. Times in the data are UTC (`Header/TimeZone` is UTC). `Date`/`ClosedAt`/`aim_time`/`lastupdate` format is `YYYY-MM-DD HH:MM:SS`. `0000-00-00 00:00:00` means unknown and becomes `null`. Normalised times are ISO 8601 UTC strings.
9. Response codes: read `ResponseCode` wherever it appears (root, ServerList, CheckinList, MonitorList, AIMTranscript, MessageList). A `CheckinList`, `MonitorList` or `AIMTranscript` 404 means an empty result, not an error. For AIM, 404 means no new messages. An `Error` node with 404 for a live net means the net is no longer active (closed).
10. HTTP 429, or a body that is an hCaptcha/challenge page (HTML instead of XML), are distinct states: `rate_limited` and `captcha_blocked`. Never try to solve or bypass a challenge.

## Result envelope

Every fetch result carries:

```json
{ "state": "ok", "fetchedAt": "2026-12-25T00:00:00Z", "ageSeconds": 12, "retryAfterSeconds": null, "data": {} }
```

`state` is one of: `ok`, `empty`, `loading`, `offline`, `stale`, `rate_limited`, `captcha_blocked`, `error`, `closed`.
`stale` means the last good data is shown but the latest refresh failed or is older than twice the normal refresh interval. Cached data is kept and shown with its age in every failure state.

## Shapes

### Net (active or past)
`serverName, netName, altNetName, displayName, frequency, frequencyMHz, band, adifBand, mode, logger, netControl, openedAt, monitoringCount`
Past nets add: `netId, closedAt, lastActivityAt, aimEnabled`.
`displayName` is `altNetName` when non-empty, else `netName`. Requests always use the original `netName` plus `serverName`.
Elapsed time is computed on the client from `openedAt` and the current time.

### Check-in
`serialNo, callsign, state, remarks, qslInfo, cityCountry, firstName, preferredName, status, county, grid, memberId, country, dxcc`
`isCurrent` is true when `serialNo` equals the list's `pointer`.

### Check-in list
`serverName, netName, checkinCount, pointer, checkins[]`

### Chat (AIM)
`serverName, netName, nextRequestId, messages[]` with message `id, callsign, message, sentAt`.
Start with `id=-100`; afterwards request `id=<AIMNextRequestID>`. Never send `id=-1`.

### Monitors
`serverName, netName, monitorCount, monitors[]` with `callsign, lastUpdateAt`. Monitor call signs arrive as `"VA3RCA-KEVIN - v3.1.7W"`; `callsign` keeps the raw text and `stationCall` is the part before the first `-` when it looks like a call sign.

### System message
`id, postedBy, postedAt, netControlOnly, expiresAt, target, text` where `text` is sanitised: only `b, i, u, br, p, a[href^=http/https]` survive; everything else is stripped to text. Sort ascending by numeric id. Remember seen ids locally.

## Rate limiter (both apps)

Sliding 60-second window per endpoint, counted across all callers in the process (web: the one server; iOS: the app, persisted to disk so relaunching does not reset it):

| Endpoint | Max per 60 s |
|---|---|
| GetActiveNets | 1 |
| GetCheckins | 3 |
| GetPastNets | 1 |
| GetPastNetCheckins | 10 |
| GetAIM | 3 |
| GetMonitors | 1 |
| GetSystemMessages | 1 (spec says "as required"; we cap at 1) |

- When a call would exceed the limit, do not send it; serve cached data and report when the next refresh is allowed.
- On HTTP 429: stop **all** endpoints until `Retry-After` (seconds or HTTP date) has passed; if absent, wait 600 s. Persist the back-off.
- GetPastNets with `Interval` > 7 must include `NetNameLike`.
- User-Agent: `NetloggerClient/0.1 (K0EDL; +https://github.com/EdmundLimBoEn/netlogger-client)`.
- Suggested refresh while a screen is visible: active nets every 60 s; live check-ins every 20 s; chat every 30 s; monitors every 60 s. Pause when not visible.

## Turn detection

Given the check-in list in serial order, `pointer` (serial of the station being worked) and the user's call sign (compare case-insensitively, ignoring a `-suffix` such as `/P` or `-NAME` only on the list side if present):

- `your_turn`: the check-in whose serial equals `pointer` has the user's call sign.
- `next`: the user's check-in is the first one after the pointer in list order.
- `waiting`: the user is checked in later; report how many stations are ahead.
- `passed`: the user's check-in is before the pointer.
- `not_checked_in`: the user's call sign is not in the list.
- `unknown`: pointer missing or not found in the list.
- When the net is closed, no turn alert is shown.

If the user appears more than once, use the occurrence that gives the most urgent state (your_turn > next > waiting > passed).

## Grid distance and bearing

Maidenhead locator, 4 or 6 characters, case-insensitive. Invalid or empty grid: no distance. Distance is the great-circle distance on a sphere of radius 6371.0088 km, from the centre of each grid square. Bearing is the initial great-circle bearing in degrees true, 0-359. Miles = km × 0.621371.

Reference values (for tests):
- JO22 (centre 5.0417 E, 52.5208 N) to JO62 (35.0417 E, 52.5208 N): about 2043 km, bearing about 86°.
- FN31 to FN31: 0 km.

Compute exact expected values independently (not from the implementation under test).

## Contact log and ADIF

Entry: `id, callsign, startedAtUtc, band, frequency, frequencyMHz, mode, rstSent, rstReceived, name, grid, notes, netName, createdAt, updatedAt`.
Duplicate warning: same call sign (case-insensitive) and same UTC date, when the new entry's time is within 30 minutes of an existing one, or same call sign and same net name on the same UTC date.

ADIF 3 export: header ending in `<EOH>`, then one record per entry ending `<EOR>`. Fields: `CALL`, `QSO_DATE` (YYYYMMDD, UTC), `TIME_ON` (HHMMSS, UTC), `BAND` (only when known), `FREQ` (MHz with dot decimal, only when known), `MODE`, `RST_SENT`, `RST_RCVD`, `NAME`, `GRIDSQUARE`, `COMMENT`, `STATION_CALLSIGN`, `MY_GRIDSQUARE`. Each field is `<NAME:length>` where length is the character count of the value; omit empty fields. Non-ASCII characters are written as-is in UTF-8 and the file declares nothing else; tests must check lengths for non-ASCII values by character count and document the choice.
