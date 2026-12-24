# Netlogger Client web app (unofficial)

The public interface is read-only. Checking in, sending chat, subscribing, monitoring and running nets are not included. The contact log, favourites, seen message IDs and settings live in local storage for this browser and origin. Export contacts before clearing site data.

## Run with synthetic data

From `web/` with Bun 1.3:

```sh
bun install --frozen-lockfile
bun run check
bun test
bun run build
NETLOGGER_FIXTURES=1 PORT=8787 bun start
```

Open `http://127.0.0.1:8787/`. Set the call sign to `K0EDL` for next or `ZZ2BBB` for up. Set the grid to `OJ11` and select a station with a different grid. The fixture server reuses one sample roster for all live nets. It never contacts NetLogger.

Append `?scenario=empty`, `offline`, `loading`, `stale`, `rate_limited`, `captcha_blocked` or `error` to the root URL, for example `http://127.0.0.1:8787/?scenario=stale`. For `?scenario=closed`, open a net. With `?scenario=closing`, the net closes on the next check-in refresh, about 20 seconds after the first request. Restart the fixture server to reset its cache.

## Start on edserve after installing this branch

Use a stable checkout containing this app at `~/projects/netlogger-client`, with Bun under `~/.bun`. Run as the linger-enabled account. The unit asks Tailscale for the local IPv4 address and fails closed if unavailable. It listens only on that address. Access follows tailnet permissions. There is no separate app login.

```sh
cd ~/projects/netlogger-client/web
bun install --frozen-lockfile
bun run build
install -Dm644 netlogger-client.service ~/.config/systemd/user/netlogger-client.service
systemctl --user daemon-reload
systemctl --user enable --now netlogger-client.service
systemctl --user status netlogger-client.service
printf 'http://%s:8787/\n' "$(tailscale ip -4)"
```

Open the printed address from a tailnet device. To stop and disable the service, run `systemctl --user disable --now netlogger-client.service`. After updating the checkout, rebuild and run `systemctl --user restart netlogger-client.service`.

## Request budget and data

One Bun process serves the Preact bundle and JSON routes. It shares in-flight calls and up to 128 normalised results across browsers. Only request timestamps and back-off deadlines persist in `~/.local/state/netlogger-client/budget.sqlite`. The limiter applies to every live server using this account, including development. Separate devices behind the same public IP can still consume the upstream quota. A 429 pauses all upstream calls. A challenge stops fetching for the process. Do not retry or bypass a challenge.

Check-ins refresh every 20 seconds, chat every 30 seconds and active nets and monitors every minute. Hidden pages pause polling. Turn notices are visual and can lag behind net control. Chat retains the latest 500 messages after continuation. Ages measure time since the server fetched data, not time since a station transmitted.

The optional live smoke check needs a temporary loopback server with fixtures off. Run `PORT=26842 bun start` and, once in another terminal in `web/`, `PORT=26842 LIVE_CHECK=1 bun live-check.ts`. Stop that server with Ctrl+C. The check requests active nets and one roster, then prints only status, counts, ages and privacy scan results. The test suite uses no live service.

ADIF exports use UTF-8 with field lengths in Unicode code points, not bytes, as specified by the shared contract. Some older importers assume ASCII. Ambiguous frequencies stay visible but do not produce a FREQ field. The export uses the current operator settings.
