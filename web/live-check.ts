import type { Envelope } from "./service";

// Explicit opt-in. Only print counts and status, even on failure.
if (process.env.LIVE_CHECK !== "1") throw Error("Set LIVE_CHECK=1");
async function read(kind: string, params = new URLSearchParams()) {
  const url = new URL(
    `/api/${kind}`,
    `http://127.0.0.1:${Number(process.env.PORT)}`,
  );
  url.search = params.toString();
  const response = await fetch(url);
  const value: Envelope = await response.json();
  const clean =
    !/"\w*(?:street|postal|address|zip|ip)\w*"\s*:|\b(?:\d{1,3}\.){3}\d{1,3}\b/i.test(
      JSON.stringify(value),
    );
  console.info(
    kind,
    value.state,
    value.ageSeconds,
    "seconds old; privacy scan:",
    clean,
  );
  if (
    !clean ||
    value.state !== "ok" ||
    !value.fetchedAt ||
    value.ageSeconds === null
  )
    throw Error("Check failed");
  return value.data;
}
const active = await read("activeNets");
if (active?.kind !== "activeNets") throw Error();
console.info("Active:", active.nets.length);
const [net] = active.nets.sort(
  (a, b) => (b.monitoringCount ?? 0) - (a.monitoringCount ?? 0),
);
if (!net?.netName || !net.serverName) throw Error();
const query = new URLSearchParams({
  NetName: net.netName,
  ServerName: net.serverName,
});
const live = await read("checkins", query);
if (
  live?.kind !== "checkins" ||
  !live.checkinList.checkins.some((c) => c.callsign)
)
  throw Error();
console.info(
  "Stations:",
  live.checkinList.checkins.length,
  "current:",
  live.checkinList.checkins.filter((c) => c.isCurrent).length,
);
