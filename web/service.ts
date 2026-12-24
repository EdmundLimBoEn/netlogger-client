import { Database } from "bun:sqlite";
import { Challenge, parse, sources, type Kind, type Parsed } from "./xml";

export type State =
  | "ok"
  | "empty"
  | "loading"
  | "offline"
  | "stale"
  | "rate_limited"
  | "captcha_blocked"
  | "closed"
  | "error";
export interface Envelope {
  state: State;
  fetchedAt: string | null;
  ageSeconds: number | null;
  retryAfterSeconds: number | null;
  data: Parsed | null;
}
export class Budget {
  constructor(private db: Database) {
    db.run("PRAGMA busy_timeout=3000");
    db.run("CREATE TABLE IF NOT EXISTS calls (kind TEXT, at INTEGER)");
  }
  pause(header: string | null, now: number) {
    const until =
      header && /^\d+$/.test(header)
        ? now + 1000 * Number(header)
        : Date.parse(header ?? "");
    this.db.run("INSERT INTO calls VALUES ('pause',?)", [
      Number.isSafeInteger(until) ? until : now + 600000,
    ]);
  }
  paused(now: number) {
    const row = this.db
      .query<{ until: number | null }, []>(
        "SELECT max(at) AS until FROM calls WHERE kind='pause'",
      )
      .get();
    return Math.max(0, (row?.until ?? 0) - now);
  }
  reserve(kind: Kind, now: number) {
    return this.db
      .transaction(() => {
        this.db.run("DELETE FROM calls WHERE at <= ?", [now - 60000]);
        const delay = this.paused(now);
        if (delay) return delay;
        const rows = this.db
          .query<{ at: number }, [string]>(
            "SELECT at FROM calls WHERE kind=? ORDER BY at",
          )
          .all(kind);
        if (rows.length >= sources[kind][2]) return rows[0].at + 60000 - now;
        this.db.run("INSERT INTO calls VALUES (?,?)", [kind, now]);
        return 0;
      })
      .immediate();
  }
}

function parameters(kind: Kind, q: URLSearchParams) {
  const read = (key: string) => q.get(key)?.trim() ?? "";
  const p = new URLSearchParams();
  if (kind === "pastNets") {
    const days = read("Interval") || "7",
      name = read("NetNameLike");
    if (!/^[1-9]\d{0,2}$/.test(days) || (+days > 7 && !name)) return null;
    p.set("Interval", days);
    if (name) p.set("NetNameLike", name);
  } else if (kind !== "activeNets" && kind !== "systemMessages") {
    for (const key of [
      "ServerName",
      "NetName",
      ...(kind === "pastCheckins" ? ["NetID"] : []),
    ]) {
      if (!read(key)) return null;
      p.set(key, read(key));
    }
  }
  return p;
}
type Entry = { at: number; data: Parsed; state: "ok" | "empty" | "closed" };
function result(
  state: State,
  entry?: Entry,
  wait = 0,
  now = Date.now(),
): Envelope {
  return {
    state,
    fetchedAt: entry ? new Date(entry.at).toISOString() : null,
    ageSeconds: entry ? Math.floor((now - entry.at) / 1000) : null,
    retryAfterSeconds: wait ? Math.ceil(wait / 1000) : null,
    data: entry?.data ?? null,
  };
}
function count(data: Parsed) {
  switch (data.kind) {
    case "activeNets":
    case "pastNets":
      return data.nets.length;
    case "checkins":
    case "pastCheckins":
      return data.checkinList.checkins.length;
    case "aim":
      return data.aim.messages.length;
    case "monitors":
      return data.monitors.monitors.length;
    case "systemMessages":
      return data.systemMessages.length;
    case "error":
      return 0;
  }
}
export class Service {
  private cache = new Map<string, Entry>();
  private pending = new Map<string, Promise<Envelope>>();
  private blocked = false;
  constructor(
    private budget: Budget,
    private fixtures: boolean,
    private send: (url: URL, options: RequestInit) => Promise<Response> = fetch,
    private clock = Date.now,
  ) {}
  async read(kind: Kind, q: URLSearchParams) {
    const params = parameters(kind, q);
    if (!params) return result("error");
    const scenario = this.fixtures ? q.get("scenario") : null;
    const key = JSON.stringify([kind, params.toString(), scenario]);
    const existing = this.pending.get(key);
    if (existing) return existing;
    const request = this.load(kind, params, key, scenario);
    this.pending.set(key, request);
    try {
      return await request;
    } finally {
      this.pending.delete(key);
    }
  }
  private async load(
    kind: Kind,
    params: URLSearchParams,
    key: string,
    scenario: string | null,
  ) {
    const [endpoint, file, , seconds] = sources[kind];
    const old = this.cache.get(key),
      now = this.clock();
    const fallback = (state: State, delay = 0) =>
      result(state, old, delay, this.clock());
    if (this.blocked) return fallback("captcha_blocked");
    const pause = this.budget.paused(now);
    if (pause) return fallback("rate_limited", pause);
    if (scenario !== "loading" && old && now - old.at < seconds * 1000)
      return fallback(old.state);
    let response: Response;
    if (this.fixtures) {
      if (scenario === "loading") await Bun.sleep(4000);
      if (
        scenario === "offline" ||
        scenario === "empty" ||
        scenario === "error"
      )
        return fallback(scenario);
      if (scenario === "rate_limited") return fallback("rate_limited", 90_000);
      const name =
        scenario === "captcha_blocked"
          ? "captcha-page.html"
          : (scenario === "closed" || (scenario === "closing" && old)) &&
              kind === "checkins"
            ? "checkins-closed.xml"
            : file + ".xml";
      response = new Response(
        Bun.file(`${import.meta.dir}/../fixtures/xml/${name}`),
        { headers: { "content-type": "application/xml" } },
      );
    } else {
      if (kind === "aim") {
        const id = old?.data.kind === "aim" ? old.data.aim.nextRequestId : null;
        params.set("id", id && /^\d+$/.test(id) ? id : "-100");
      }
      const url = new URL(endpoint, "https://www.netlogger.org/api/");
      url.search = params.toString().replaceAll("+", "%20");
      const wait = this.budget.reserve(kind, this.clock());
      if (wait) return fallback("rate_limited", wait);
      try {
        response = await this.send(url, {
          headers: {
            "User-Agent":
              "NetloggerClient/0.1 (K0EDL; +https://github.com/EdmundLimBoEn/netlogger-client)",
          },
          redirect: "manual",
          signal: AbortSignal.timeout(12000),
        });
      } catch {
        return fallback(old ? "stale" : "offline");
      }
      if (response.status === 429) {
        this.budget.pause(response.headers.get("retry-after"), this.clock());
        return fallback("rate_limited", this.budget.paused(this.clock()));
      }
    }
    try {
      const bytes = await response.bytes();
      const data = parse(
        kind,
        bytes,
        response.headers.get("content-type") ?? "",
      );
      for (const warning of data.warnings)
        console.warn(endpoint, JSON.stringify(warning));
      data.warnings.splice(0);
      if (
        (!response.ok && response.status !== 404) ||
        (data.responseCode !== null && ![200, 404].includes(data.responseCode))
      )
        throw Error();
      if (data.kind === "error") {
        if (
          data.responseCode !== 404 ||
          !["checkins", "aim", "monitors"].includes(kind)
        )
          throw Error();
        const entry: Entry = { at: this.clock(), data, state: "closed" };
        this.store(key, entry);
        return result("closed", entry, 0, this.clock());
      }
      if (data.kind === "aim" && old?.data.kind === "aim") {
        const previous = old.data.aim;
        data.aim.nextRequestId ??= previous.nextRequestId;
        data.aim.messages = [
          ...new Map(
            [...previous.messages, ...data.aim.messages].map((m) => [m.id, m]),
          ).values(),
        ].slice(-500);
      }
      const entry: Entry = {
        at: this.clock() - (scenario === "stale" ? 300000 : 0),
        data,
        state: count(data) ? "ok" : "empty",
      };
      this.store(key, entry);
      return result(
        scenario === "stale" ? "stale" : entry.state,
        entry,
        0,
        this.clock(),
      );
    } catch (e) {
      if (e instanceof Challenge) {
        this.blocked = !this.fixtures;
        return fallback("captcha_blocked");
      }
      if (kind === "aim" && response.status === 404) {
        if (old) {
          old.at = this.clock();
          return fallback(old.state);
        }
        return fallback("empty");
      }
      return fallback(old ? "stale" : "error");
    }
  }
  private store(key: string, entry: Entry) {
    this.cache.delete(key);
    this.cache.set(key, entry);
    if (this.cache.size > 128)
      this.cache.delete(this.cache.keys().next().value ?? "");
  }
}
