import { useEffect, useRef, useState } from "preact/hooks";
import {
  adif,
  centre,
  duplicate,
  mhz,
  type Contact,
  type Profile,
} from "./radio";
import type { Net, Station } from "./xml";
import { stamp } from "./feed";
import type { ComponentChildren } from "preact";

export function useLocal<T>(
  key: string,
  initial: T,
): [T, (value: T) => boolean] {
  const [value, set] = useState<T>(() => {
    try {
      return JSON.parse(localStorage.getItem(key) ?? "null") ?? initial;
    } catch {
      return initial;
    }
  });
  useEffect(() => {
    function sync(e: StorageEvent) {
      if (e.key === key) set(e.newValue ? JSON.parse(e.newValue) : initial);
    }
    window.addEventListener("storage", sync);
    return () => window.removeEventListener("storage", sync);
  }, [key]);
  return [
    value,
    (next) => {
      try {
        localStorage.setItem(key, JSON.stringify(next));
        set(next);
        return true;
      } catch {
        alert(
          "Could not save in this browser. Check storage permissions and free space.",
        );
        return false;
      }
    },
  ];
}
export function Modal({
  children,
  close,
}: {
  children: ComponentChildren;
  close: () => void;
}) {
  const ref = useRef<HTMLDialogElement>(null);
  useEffect(() => {
    ref.current?.showModal();
  }, []);
  return (
    <dialog ref={ref} onCancel={close}>
      <button class="close" aria-label="Close" onClick={close}>
        ×
      </button>
      {children}
    </dialog>
  );
}
export function Settings({
  profile,
  save,
}: {
  profile: Profile;
  save: (p: Profile) => boolean;
}) {
  const [message, set] = useState("");
  return (
    <section class="settings">
      <h1>Settings</h1>
      <p>Saved in this browser only.</p>
      <form
        onInput={() => set("")}
        onSubmit={(e) => {
          e.preventDefault();
          const fields = new FormData(e.currentTarget);
          const grid = read(fields, "grid").toUpperCase();
          if (grid && !centre(grid))
            return set("Enter a 4 or 6 character Maidenhead grid.");
          if (
            save({
              callsign: read(fields, "callsign").toUpperCase(),
              name: read(fields, "name"),
              grid,
              units: read(fields, "units"),
            })
          )
            set("Settings saved.");
        }}
      >
        <label>
          Call sign
          <input name="callsign" defaultValue={profile.callsign} />
        </label>
        <p>
          Save your call sign for turn alerts. Alerts appear only while the live
          net is open and this page is in the foreground.
        </p>
        <label>
          Name
          <input name="name" defaultValue={profile.name} />
        </label>
        <label>
          Grid
          <input name="grid" defaultValue={profile.grid} />
        </label>
        <label>
          Distance
          <select name="units" value={profile.units}>
            <option value="km">Kilometres</option>
            <option value="mi">Miles</option>
          </select>
        </label>
        <button class="primary">Save settings</button>
        <p role="status">{message}</p>
      </form>
    </section>
  );
}
const read = (form: FormData, key: string) =>
  String(form.get(key) ?? "").trim();
export function draft(net?: Net, station?: Station): Contact {
  const now = new Date().toISOString();
  return {
    id: crypto.getRandomValues(new Uint32Array(4)).join("-"),
    createdAt: now,
    updatedAt: now,
    startedAtUtc: now,
    callsign: station?.callsign ?? "",
    name: station?.preferredName || station?.firstName || "",
    grid: station?.grid ?? "",
    band: net?.band ?? "",
    mode: net?.mode ?? "",
    frequency: net?.frequency ?? "",
    frequencyMHz: net?.frequencyMHz ?? null,
    netName: net?.netName ?? "",
    rstSent: "",
    rstReceived: "",
    notes: "",
  };
}
const fields = {
  callsign: "Call sign",
  name: "Name",
  grid: "Grid",
  frequency: "Frequency",
  band: "Band",
  mode: "Mode",
  rstSent: "RST sent",
  rstReceived: "RST received",
  netName: "Net name",
};
export function Editor({
  contact,
  entries,
  save,
  close,
}: {
  contact: Contact;
  entries: Contact[];
  save: (entries: Contact[]) => boolean;
  close: () => void;
}) {
  const editing = entries.some((c) => c.id === contact.id);
  function store(items: Contact[]) {
    if (save(items)) close();
  }
  return (
    <Modal close={close}>
      <h2>{editing ? "Edit contact" : "Log contact"}</h2>
      <form
        class="editor"
        onSubmit={(e) => {
          e.preventDefault();
          const form = new FormData(e.currentTarget);
          const next = {
            ...contact,
            notes: read(form, "notes"),
            updatedAt: new Date().toISOString(),
            startedAtUtc: new Date(read(form, "utc") + "Z").toISOString(),
          };
          for (const key in fields)
            if (isField(key)) next[key] = read(form, key);
          next.callsign = next.callsign.toUpperCase();
          next.grid = next.grid.toUpperCase();
          next.frequencyMHz = mhz(next.frequency);
          if (
            entries.some((c) => duplicate(c, next)) &&
            !confirm("Possible duplicate contact. Save anyway?")
          )
            return;
          store(
            [next, ...entries.filter((c) => c.id !== next.id)].sort((a, b) =>
              b.startedAtUtc.localeCompare(a.startedAtUtc),
            ),
          );
        }}
      >
        <label class="wide">
          Time (UTC)
          <input
            required
            type="datetime-local"
            step="1"
            name="utc"
            defaultValue={contact.startedAtUtc.slice(0, 19)}
          />
        </label>
        {Object.keys(fields)
          .filter(isField)
          .map((key) => (
            <label class={key === "netName" ? "wide" : ""}>
              {fields[key]}
              <input
                name={key}
                defaultValue={contact[key]}
                required={key === "callsign"}
                pattern={key === "callsign" ? "[A-Za-z0-9/\\-]+" : undefined}
              />
            </label>
          ))}
        <label class="wide">
          Notes
          <textarea name="notes" rows={2} defaultValue={contact.notes} />
        </label>
        <div class="wide flex">
          <button class="primary">Save contact</button>
          {editing && (
            <button
              type="button"
              onClick={() => {
                if (confirm("Delete this contact?"))
                  store(entries.filter((c) => c.id !== contact.id));
              }}
            >
              Delete
            </button>
          )}
        </div>
      </form>
    </Modal>
  );
}
function isField(key: string): key is keyof typeof fields {
  return Object.hasOwn(fields, key);
}
export function Log({
  entries,
  profile,
  edit,
}: {
  entries: Contact[];
  profile: Profile;
  edit: (c: Contact) => void;
}) {
  function download() {
    const a = document.createElement("a");
    a.href = URL.createObjectURL(
      new Blob([adif(entries, profile)], { type: "application/octet-stream" }),
    );
    a.download = "contacts.adi";
    a.click();
    setTimeout(() => URL.revokeObjectURL(a.href), 10000);
  }
  return (
    <>
      <div class="flex">
        <div>
          <h1>Contact log</h1>
          <p>Saved in this browser only.</p>
        </div>
        <div class="actions">
          <button disabled={!entries.length} onClick={download}>
            Export ADIF
          </button>
          <button class="primary" onClick={() => edit(draft())}>
            Log contact
          </button>
        </div>
      </div>
      {!entries.length ? (
        <p>No contacts yet. Select a station in a net or log a contact here.</p>
      ) : (
        <div class="list">
          <div class="contact headings">
            <span>Station</span>
            <span>Time</span>
            <span>Frequency</span>
            <span>Band · Mode</span>
            <span>RST sent / received</span>
            <span>Notes</span>
          </div>
          {entries.map((c) => (
            <button class="contact row" onClick={() => edit(c)}>
              <span>
                <strong>{c.callsign}</strong>
                <small>{c.name}</small>
              </span>
              <span>{stamp(c.startedAtUtc)}</span>
              <span class="freq">{c.frequency}</span>
              <span>{[c.band, c.mode].filter(Boolean).join(" · ")}</span>
              <span>
                RST {c.rstSent || "–"} / {c.rstReceived || "–"}
              </span>
              <span>{c.notes}</span>
            </button>
          ))}
        </div>
      )}
    </>
  );
}
