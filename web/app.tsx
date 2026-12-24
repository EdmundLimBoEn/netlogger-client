import { render } from "preact";
import { useEffect, useState } from "preact/hooks";
import { stamp, useClock, useFeed } from "./feed";
import { draft, Editor, Log, Modal, Settings, useLocal } from "./local";
import { path, turn, type Contact, type Profile } from "./radio";
import type { Net, Station } from "./xml";

const pages = [
  "Active nets",
  "Past nets",
  "Log",
  "Messages",
  "Settings",
] as const;
type Page = (typeof pages)[number];
function Clock() {
  return <time>{new Date(useClock()).toISOString().slice(11, 19)} UTC</time>;
}
function App() {
  const [page, change] = useState<Page>("Active nets");
  const [net, select] = useState<Net>();
  const [profile, save] = useLocal<Profile>("profile", {
    callsign: "",
    name: "",
    grid: "",
    units: "km",
  });
  const [entries, store] = useLocal<Contact[]>("contacts", []);
  const [contact, edit] = useState<Contact>();
  function go(next: Page) {
    change(next);
    select(undefined);
    window.scrollTo(0, 0);
  }
  return (
    <>
      <header>
        <div class="bar">
          <div class="brand">
            <svg viewBox="0 0 42 32" aria-hidden="true">
              <path d="M2 14v4m6-9v14m6-20v26m6-17v8m6-14v20m6-16v12m6-8v4" />
            </svg>
            Netlogger Client<small>Unofficial</small>
          </div>
          <nav>
            {pages.map((p) => (
              <button
                aria-current={page === p ? "page" : undefined}
                onClick={() => go(p)}
              >
                {p}
              </button>
            ))}
          </nav>
          <Clock />
        </div>
      </header>
      <main>
        {net ? (
          <Detail
            net={net}
            profile={profile}
            back={() => go(page)}
            edit={edit}
          />
        ) : page === "Settings" ? (
          <Settings profile={profile} save={save} />
        ) : page === "Log" ? (
          <Log entries={entries} profile={profile} edit={edit} />
        ) : page === "Messages" ? (
          <Messages />
        ) : (
          <Directory
            key={page}
            past={page === "Past nets"}
            open={(n) => {
              window.scrollTo(0, 0);
              select(n);
            }}
          />
        )}
      </main>
      {contact && (
        <Editor
          contact={contact}
          entries={entries}
          save={store}
          close={() => edit(undefined)}
        />
      )}
    </>
  );
}
function elapsed(opened: string | null, now: number) {
  if (!opened) return "Unknown time";
  const minutes = Math.max(0, Math.floor((now - Date.parse(opened)) / 60000));
  return `${Math.floor(minutes / 60)}h ${minutes % 60}m`;
}
function Search({
  value,
  set,
  hint,
}: {
  value: string;
  set: (s: string) => void;
  hint: string;
}) {
  return (
    <label class="search">
      <svg aria-hidden="true" viewBox="0 0 24 24">
        <circle cx="10" cy="10" r="7" />
        <path d="M15 15l6 6" />
      </svg>
      <input
        type="search"
        placeholder={hint}
        aria-label={hint}
        value={value}
        onInput={(e) => set(e.currentTarget.value)}
      />
    </label>
  );
}
function matches(query: string, ...values: string[]) {
  return values.join(" ").toLowerCase().includes(query.trim().toLowerCase());
}
function Directory({ past, open }: { past: boolean; open: (n: Net) => void }) {
  const [search, setSearch] = useState(""),
    [band, filter] = useState(""),
    [query, submit] = useState("");
  const [favs, pin] = useLocal<string[]>("favourites", []);
  const { data, status, state, now } = useFeed(
    past ? "pastNets" : "activeNets",
    60,
    undefined,
    query,
  );
  const nets = data && "nets" in data ? data.nets : [];
  const bands = [...new Set(nets.map((n) => n.band).filter(Boolean))];
  const visible = nets.filter(
    (n) =>
      (!band || n.band === band) &&
      matches(
        search,
        n.displayName,
        n.netName,
        n.netControl,
        n.frequency,
        n.mode,
        n.band,
      ),
  );
  if (!past)
    visible.sort(
      (a, b) =>
        Number(favs.includes(b.netName)) - Number(favs.includes(a.netName)),
    );
  return (
    <>
      <div class="flex">
        <h1>{past ? "Past nets" : "Active nets"}</h1>
        {status}
      </div>
      {past && (
        <form
          class="actions archive"
          onSubmit={(e) => {
            e.preventDefault();
            const fields = new FormData(e.currentTarget);
            submit(
              new URLSearchParams({
                Interval: String(fields.get("days")),
                NetNameLike: String(fields.get("name")),
              }).toString(),
            );
          }}
        >
          <input name="name" placeholder="Net name" aria-label="Net name" />
          <select
            name="days"
            aria-label="Interval"
            onChange={(e) => {
              const input = e.currentTarget.form?.querySelector("input");
              if (input) input.required = Number(e.currentTarget.value) > 7;
            }}
          >
            <option value="7">Last 7 days</option>
            <option value="30">Last 30 days</option>
            <option value="90">Last 90 days</option>
          </select>
          <button>Find nets</button>
          <small>Beyond 7 days, enter a net name.</small>
        </form>
      )}
      <div class="actions filters">
        <Search hint="Search nets" value={search} set={setSearch} />
        <select
          aria-label="Band"
          value={band}
          onChange={(e) => filter(e.currentTarget.value)}
        >
          <option value="">All bands</option>
          {bands.map((b) => (
            <option>{b}</option>
          ))}
        </select>
      </div>
      {!visible.length ? (
        nets.length ? (
          <p>No matching nets.</p>
        ) : state === "empty" ? (
          <p>{past ? "No past nets found." : "No active nets right now."}</p>
        ) : null
      ) : (
        <div class={past ? "list past" : "list"}>
          <div class="headings net">
            <span>Net</span>
            <span>Frequency</span>
            <span>Band · Mode</span>
            <span>Net control</span>
            <span>{past ? "Opened" : "Monitoring"}</span>
            <span>{past ? "Closed" : "Elapsed"}</span>
          </div>
          {visible.map((n) => {
            const pinned = favs.includes(n.netName);
            return (
              <div class="netline">
                {!past && (
                  <button
                    class="star"
                    aria-label={`Favourite ${n.displayName}`}
                    aria-pressed={pinned}
                    onClick={() =>
                      pin(
                        pinned
                          ? favs.filter((f) => f !== n.netName)
                          : [...favs, n.netName],
                      )
                    }
                  >
                    <svg viewBox="0 0 24 24">
                      <path d="m12 2 3 6.4 7 1-5 5 1.2 7L12 18l-6.2 3.4L7 14.4l-5-5 7-1Z" />
                    </svg>
                  </button>
                )}
                <button class="row net" onClick={() => open(n)}>
                  <strong>{n.displayName || "Unnamed net"}</strong>
                  <span class="freq">{n.frequency || "–"}</span>
                  <span>{[n.band, n.mode].filter(Boolean).join(" · ")}</span>
                  <span>{n.netControl || "No net control listed"}</span>
                  <span>
                    {past ? (
                      stamp(n.openedAt)
                    ) : (
                      <>
                        {n.monitoringCount ?? "–"}
                        <i> monitoring</i>
                      </>
                    )}
                  </span>
                  <span>
                    {past ? stamp(n.closedAt) : elapsed(n.openedAt, now)}
                  </span>
                </button>
              </div>
            );
          })}
        </div>
      )}
    </>
  );
}
function Detail({
  net,
  profile,
  back,
  edit,
}: {
  net: Net;
  profile: Profile;
  back: () => void;
  edit: (c: Contact) => void;
}) {
  const past = net.netId !== undefined;
  const { data, state, status } = useFeed(
    past ? "pastCheckins" : "checkins",
    past ? 600 : 20,
    net,
  );
  const [tab, setTab] = useState("Check-ins"),
    [search, set] = useState(""),
    [station, show] = useState<Station>();
  const list = data && "checkinList" in data ? data.checkinList : null;
  const visible = list?.checkins.filter((c) =>
    matches(
      search,
      c.callsign,
      c.firstName,
      c.preferredName,
      c.grid,
      c.cityCountry,
      c.state,
      c.remarks,
    ),
  );
  const position =
    list && !past && state === "ok" ? turn(list, profile.callsign) : null;
  const alert = position
    ? {
        your_turn: "You're up now.",
        next: "You're next.",
        waiting: `Stations ahead: ${position.stationsAhead}`,
        passed: "Your turn has passed.",
        not_checked_in: "Your call is not on the list.",
        unknown: "",
      }[position.state]
    : "";
  const current = list?.checkins.find((c) => c.isCurrent);
  return (
    <>
      <button class="back" onClick={back}>
        {past ? "Past nets" : "Active nets"}
      </button>
      <div class="flex">
        <h1>{net.displayName}</h1>
        {status}
      </div>
      <p class="tune">
        <span class="freq">{net.frequency}</span>{" "}
        {[
          net.band,
          net.mode,
          net.netControl || "No net control listed",
          past ? stamp(net.openedAt) : "",
        ]
          .filter(Boolean)
          .join(" · ")}
      </p>
      {!past && state !== "closed" && (
        <>
          <div class="flex turn">
            <span>
              {current
                ? `Now: ${current.callsign}`
                : "No current station listed."}
            </span>
            <strong role="alert">
              {alert && `${profile.callsign} · ${alert}`}
            </strong>
          </div>
          <small>
            {profile.callsign
              ? "Turn alerts work only with this net open in the foreground."
              : "Save your call sign in Settings for turn alerts."}
          </small>
          <div class="tabs">
            {["Check-ins", "Chat", "Monitors"].map((t) => (
              <button aria-pressed={t === tab} onClick={() => setTab(t)}>
                {t}
                {t === "Check-ins" && list ? ` · ${list.checkins.length}` : ""}
              </button>
            ))}
          </div>
        </>
      )}
      {state !== "closed" &&
        (tab !== "Check-ins" ? (
          <Extra net={net} chat={tab === "Chat"} />
        ) : (
          <>
            <Search hint="Search stations" value={search} set={set} />
            {visible?.length ? (
              <div class="list">
                <div class="headings station">
                  <span>No.</span>
                  <span>Call sign</span>
                  <span>Name</span>
                  <span>Grid</span>
                  <span>Location</span>
                  <span>Remarks</span>
                </div>
                {visible.map((c) => (
                  <button
                    class={"row station" + (c.isCurrent ? " current" : "")}
                    onClick={() => show(c)}
                  >
                    <span>{c.serialNo}</span>
                    <strong>
                      {c.callsign}
                      {c.isCurrent && <em>Now</em>}
                    </strong>
                    <span>{c.preferredName || c.firstName}</span>
                    <span>{c.grid}</span>
                    <span>
                      {[c.cityCountry, c.state].filter(Boolean).join(", ")}
                    </span>
                    <span>
                      {[c.status, c.remarks].filter(Boolean).join(" · ")}
                    </span>
                  </button>
                ))}
              </div>
            ) : state === "empty" ? (
              <p>No check-ins yet.</p>
            ) : list ? (
              <p>No matching stations.</p>
            ) : null}
          </>
        ))}
      {station && (
        <StationInfo
          station={station}
          profile={profile}
          close={() => show(undefined)}
          log={() => {
            show(undefined);
            edit(draft(net, station));
          }}
        />
      )}
    </>
  );
}
function StationInfo({
  station: c,
  profile,
  close,
  log,
}: {
  station: Station;
  profile: Profile;
  close: () => void;
  log: () => void;
}) {
  const route = path(profile.grid, c.grid, profile.units === "mi");
  const details = {
    Name: [c.firstName, c.preferredName].filter(Boolean).join(" · "),
    Location: [c.cityCountry, c.county, c.state, c.country]
      .filter(Boolean)
      .join(", "),
    Grid: c.grid,
    Distance: route ? `${Math.round(route.distance)} ${profile.units}` : "",
    Bearing: route?.distance ? `${Math.round(route.bearing) % 360}° true` : "",
    Status: c.status,
    Remarks: c.remarks,
    QSL: c.qslInfo,
    DXCC: c.dxcc,
    "Member ID": c.memberId,
  };
  return (
    <Modal close={close}>
      <h2>{c.callsign}</h2>
      <dl>
        {Object.entries(details)
          .filter(([, v]) => v)
          .map(([k, v]) => (
            <>
              <dt>{k}</dt>
              <dd>{v}</dd>
            </>
          ))}
      </dl>
      <button class="primary" onClick={log}>
        Log contact
      </button>
    </Modal>
  );
}
function Extra({ net, chat }: { net: Net; chat: boolean }) {
  const { data, status, state } = useFeed(
    chat ? "aim" : "monitors",
    chat ? 30 : 60,
    net,
  );
  return (
    <>
      <div class="flex">
        <p>{chat ? "AIM · Read only" : "Monitors"}</p>
        {status}
      </div>
      {state === "empty" && (
        <p>{chat ? "No chat messages yet." : "No monitors listed."}</p>
      )}
      {chat &&
        data?.kind === "aim" &&
        data.aim.messages.map((m) => (
          <article>
            <strong>{m.callsign}</strong> <small>{stamp(m.sentAt)}</small>
            <p>{m.message}</p>
          </article>
        ))}
      {!chat &&
        data?.kind === "monitors" &&
        data.monitors.monitors.map((m) => (
          <article class="flex">
            <strong>{m.callsign}</strong>
            <small>{stamp(m.lastUpdateAt)}</small>
          </article>
        ))}
    </>
  );
}
function Messages() {
  const { data, status, state } = useFeed("systemMessages", 60);
  const [seen, mark] = useLocal<string[]>("seen", []);
  const [before] = useState(seen);
  const messages = data?.kind === "systemMessages" ? data.systemMessages : [];
  useEffect(() => {
    if (messages.some((m) => !seen.includes(m.id)))
      mark([...new Set([...seen, ...messages.map((m) => m.id)])]);
  }, [data]);
  return (
    <>
      <div class="flex">
        <h1>System messages</h1>
        {status}
      </div>
      {state === "empty" && <p>No system messages.</p>}
      {messages.map((m) => (
        <article>
          <strong>{m.postedBy}</strong>{" "}
          <small>
            {stamp(m.postedAt)}
            {m.netControlOnly && " · Net control only"}
            {!before.includes(m.id) && " · New"}
          </small>
          <div class="notice" dangerouslySetInnerHTML={{ __html: m.text }} />
        </article>
      ))}
    </>
  );
}
render(<App />, document.getElementById("app")!);
