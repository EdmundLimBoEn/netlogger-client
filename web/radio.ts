export function mhz(raw: string) {
  const match = /^(\d+(?:\.\d+)?)\s*(kHz|MHz)?$/i.exec(raw.trim());
  if (!match) return null;
  const n = Number(match[1]) / (match[2]?.toLowerCase() === "khz" ? 1000 : 1);
  return n >= 0.1 && n <= 1300 ? n : null;
}

const bands: Record<string, [number, number]> = {
  "2190m": [0.1357, 0.1378],
  "630m": [0.472, 0.479],
  "560m": [0.501, 0.504],
  "160m": [1.8, 2],
  "80m": [3.5, 4],
  "60m": [5.06, 5.45],
  "40m": [7, 7.3],
  "30m": [10.1, 10.15],
  "20m": [14, 14.35],
  "17m": [18.068, 18.168],
  "15m": [21, 21.45],
  "12m": [24.89, 24.99],
  "10m": [28, 29.7],
  "8m": [40, 45],
  "6m": [50, 54],
  "5m": [54, 69.9],
  "4m": [70, 71],
  "2m": [144, 148],
  "1.25m": [222, 225],
  "70cm": [420, 450],
  "33cm": [902, 928],
  "23cm": [1240, 1300],
};
export function adifBand(raw: string, freq: number | null) {
  const band = raw
    .trim()
    .toLowerCase()
    .replace(/\s+(?=c?m$)/, "");
  if (Object.hasOwn(bands, band)) return band;
  const matches = Object.keys(bands).filter(
    (b) => freq !== null && freq >= bands[b][0] && freq <= bands[b][1],
  );
  return matches.length === 1 ? matches[0] : null;
}

type Queue = {
  pointer: string | null;
  checkins: { serialNo: string; callsign: string }[];
};
export function turn(list: Queue, call: string) {
  const user = call.trim().toUpperCase();
  const index = list.checkins.findIndex((c) => c.serialNo === list.pointer);
  if (!user || index < 0)
    return { state: "unknown", stationsAhead: null } as const;
  const matches = list.checkins.flatMap(({ callsign }, i) => {
    const c = callsign.toUpperCase();
    return c === user || c.startsWith(user + "-") || c.startsWith(user + "/")
      ? [i - index]
      : [];
  });
  const next = matches.find((n) => n >= 0);
  if (next === undefined)
    return {
      state: matches.length ? "passed" : "not_checked_in",
      stationsAhead: null,
    } as const;
  return {
    state: next === 0 ? "your_turn" : next === 1 ? "next" : "waiting",
    stationsAhead: Math.max(0, next - 1),
  } as const;
}

const rad = Math.PI / 180;
export function centre(raw: string) {
  const grid = raw.toUpperCase();
  if (!/^[A-R]{2}\d{2}([A-X]{2})?$/.test(grid)) return null;
  function axis(i: number) {
    const fraction =
      grid.length === 4 ? 0.5 : (grid.charCodeAt(i + 4) - 65 + 0.5) / 24;
    return (
      ((grid.charCodeAt(i) - 65) * 10 + Number(grid[i + 2]) + fraction - 90) *
      rad
    );
  }
  return { lon: 2 * axis(0), lat: axis(1) };
}
export function path(from: string, to: string, miles = false) {
  const a = centre(from),
    b = centre(to);
  if (!a || !b) return null;
  const { sin, cos, atan2, sqrt } = Math,
    d = b.lon - a.lon;
  const h =
    sin((b.lat - a.lat) / 2) ** 2 + cos(a.lat) * cos(b.lat) * sin(d / 2) ** 2;
  const distance =
    2 *
    6371.0088 *
    atan2(sqrt(h), sqrt(Math.max(0, 1 - h))) *
    (miles ? 0.621371 : 1);
  const bearing =
    atan2(
      sin(d) * cos(b.lat),
      cos(a.lat) * sin(b.lat) - sin(a.lat) * cos(b.lat) * cos(d),
    ) / rad;
  return { distance, bearing: (bearing + 360) % 360 };
}

export interface Profile {
  callsign: string;
  name: string;
  grid: string;
  units: string;
}
export interface Contact {
  id: string;
  callsign: string;
  startedAtUtc: string;
  band: string;
  frequency: string;
  frequencyMHz: number | null;
  mode: string;
  rstSent: string;
  rstReceived: string;
  name: string;
  grid: string;
  notes: string;
  netName: string;
  createdAt: string;
  updatedAt: string;
}
export function duplicate(a: Contact, b: Contact) {
  return (
    a.id !== b.id &&
    a.callsign.toUpperCase() === b.callsign.toUpperCase() &&
    a.startedAtUtc.slice(0, 10) === b.startedAtUtc.slice(0, 10) &&
    (Math.abs(Date.parse(a.startedAtUtc) - Date.parse(b.startedAtUtc)) <=
      1800000 ||
      (a.netName !== "" && a.netName === b.netName))
  );
}
export function adif(entries: Contact[], profile: Profile) {
  const records = entries.map((c) => {
    const utc = c.startedAtUtc.replace(/[-:T]/g, "");
    const mode = c.mode.toUpperCase();
    const fields = {
      CALL: c.callsign,
      QSO_DATE: utc.slice(0, 8),
      TIME_ON: utc.slice(8, 14),
      BAND: adifBand(c.band, c.frequencyMHz),
      FREQ: c.frequencyMHz?.toString(),
      MODE: ["USB", "LSB"].includes(mode) ? "SSB" : mode,
      RST_SENT: c.rstSent,
      RST_RCVD: c.rstReceived,
      NAME: c.name,
      GRIDSQUARE: centre(c.grid) ? c.grid : "",
      COMMENT: c.notes,
      STATION_CALLSIGN: profile.callsign,
      MY_GRIDSQUARE: profile.grid,
    };
    return (
      Object.entries(fields)
        .map(([key, v]) => (v ? `<${key}:${[...v].length}>${v}` : ""))
        .join("") + "<EOR>\r\n"
    );
  });
  return "Netlogger Client\r\n<ADIF_VER:5>3.1.4<EOH>\r\n" + records.join("");
}
