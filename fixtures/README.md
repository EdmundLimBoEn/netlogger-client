# Fixtures

All synthetic. No live NetLogger data is committed.

- `xml/`: NetLogger-style XML responses, encoded as ISO-8859-1 (check-in and chat fixtures contain Latin-1 characters such as José and Björn).
- `expected/`: the normalised result each XML file must parse to, following `contract/CONTRACT.md`.

Privacy check: the XML contains synthetic street addresses, ZIP codes and IP addresses (`Street`, `Zip`, `IP_ADDR`, `srcIP`, values like "Synthetic Street" and 192.0.2.x). None of them may appear in parser output, caches or logs.

Notes on expected values:
- `frequency` and `band` are kept as typed. `3.964.20` and `50241` give `frequencyMHz: null`.
- `checkins-closed.xml` is the response for a net that is no longer active.
- `aim-none.xml` is a 404 meaning no new chat messages, not an error.
- System message text is sanitised: scripts, images and `javascript:` links are removed; `<b>` and http(s) links may stay. Messages are sorted by id ascending.
- Past check-ins have no `Pointer`, so `pointer` is null.
