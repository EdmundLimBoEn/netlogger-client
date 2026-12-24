import { useEffect, useState } from "preact/hooks";
import type { Envelope } from "./service";
import type { Kind, Net } from "./xml";

const loading: Envelope = {
  state: "loading",
  ageSeconds: null,
  fetchedAt: null,
  data: null,
  retryAfterSeconds: null,
};
const labels = {
  loading: "Loading…",
  offline: "Offline. Reconnecting when available.",
  stale: "Refresh failed. Showing earlier data.",
  rate_limited: "Request limit reached.",
  captcha_blocked: "NetLogger requires verification. Updates have stopped.",
  error: "Could not read NetLogger data.",
  closed: "This net has closed.",
  ok: "",
  empty: "",
};
export function useFeed(kind: Kind, seconds: number, net?: Net, query = "") {
  const params = new URLSearchParams(query);
  if (net) {
    params.set("ServerName", net.serverName);
    params.set("NetName", net.netName);
    if (net.netId) params.set("NetID", net.netId);
  }
  const scenario = new URLSearchParams(location.search).get("scenario");
  if (scenario) params.set("scenario", scenario);
  const url = `/api/${kind}?${params}`;
  const [value, set] = useState({ ...loading, received: Date.now() });
  useEffect(() => {
    let timer: number,
      stopped = false,
      inflight = false,
      done = false;
    async function load() {
      clearTimeout(timer);
      if (document.hidden || inflight || done || stopped) return;
      inflight = true;
      let delay = seconds;
      try {
        const response = await fetch(url, {
          signal: AbortSignal.timeout(18000),
        });
        if (!response.ok) throw Error();
        const next: Envelope = await response.json();
        if (stopped) return;
        done = ["closed", "captcha_blocked"].includes(next.state);
        delay = next.retryAfterSeconds || seconds;
        set((prev) =>
          !next.data &&
          ["offline", "error", "rate_limited", "captcha_blocked"].includes(
            next.state,
          )
            ? {
                ...prev,
                state: next.state,
                retryAfterSeconds: next.retryAfterSeconds,
              }
            : { ...next, received: Date.now() },
        );
      } catch {
        if (!stopped) set((prev) => ({ ...prev, state: "offline" }));
      } finally {
        inflight = false;
        if (!stopped && !done) timer = window.setTimeout(load, delay * 1000);
      }
    }
    set({ ...loading, received: Date.now() });
    load();
    document.addEventListener("visibilitychange", load);
    window.addEventListener("online", load);
    return () => {
      stopped = true;
      clearTimeout(timer);
      document.removeEventListener("visibilitychange", load);
      window.removeEventListener("online", load);
    };
  }, [url, seconds]);
  const now = useClock();
  const elapsed = Math.max(0, Math.floor((now - value.received) / 1000));
  const age = value.ageSeconds === null ? null : value.ageSeconds + elapsed;
  const state =
    value.state === "ok" && age !== null && age > seconds * 2
      ? "stale"
      : value.state;
  const wait = value.retryAfterSeconds
    ? Math.max(0, value.retryAfterSeconds - elapsed)
    : 0;
  const status = (
    <div class="status">
      <span role="status">
        {labels[state]}
        {wait > 0 && ` Retrying in ${wait}s.`}
      </span>
      {age !== null && <span>Updated {age}s ago</span>}
    </div>
  );
  return { state, data: value.data, status, now };
}
export function useClock() {
  const [now, set] = useState(Date.now());
  useEffect(() => {
    const t = setInterval(() => set(Date.now()), 1000);
    return () => clearInterval(t);
  }, []);
  return now;
}
export function stamp(iso?: string | null) {
  return iso ? iso.slice(0, 16).replace("T", " ") + " UTC" : "Unknown time";
}
