import { test, expect } from "bun:test";
import { Database } from "bun:sqlite";
import { Budget, Service } from "./service";
const start = Date.UTC(2026, 11, 25);
const query = new URLSearchParams({
  NetName: "Test & Radio",
  ServerName: "TEST",
});
const fixture = (name: string) =>
  new Response(Bun.file(`../fixtures/xml/${name}.xml`), {
    headers: { "content-type": "application/xml" },
  });
test("rolling window survives new clients, independent of net name and minute boundaries", () => {
  const db = new Database(":memory:"),
    b = new Budget(db);
  for (const offset of [0, 20000, 39000])
    expect(b.reserve("checkins", start + offset)).toBe(0);
  expect(new Budget(db).reserve("checkins", start + 59999)).toBe(1);
  expect(b.reserve("aim", start + 59999)).toBe(0);
  expect(b.reserve("checkins", start + 60000)).toBe(0);
  expect(b.reserve("checkins", start + 60001)).toBe(19999);
});
test("429 stops other endpoints and survives reopening, honours both formats and fallback", async () => {
  for (const [headers, delay] of [
    [new Headers(), 600],
    [new Headers({ "Retry-After": "123" }), 123],
    [new Headers({ "Retry-After": new Date(start + 90000).toUTCString() }), 90],
  ] as const) {
    let n = 0,
      now = start;
    const db = new Database(":memory:");
    const create = () =>
      new Service(
        new Budget(db),
        false,
        async () => {
          n++;
          return new Response(null, { status: 429, headers });
        },
        () => now,
      );
    expect((await create().read("activeNets", query)).retryAfterSeconds).toBe(
      delay,
    );
    now += delay * 1000 - 1;
    expect((await create().read("aim", query)).state).toBe("rate_limited");
    expect(n).toBe(1);
    now++;
    await create().read("aim", query);
    expect(n).toBe(2);
  }
});
test("coalesces callers, serves cache with age and pauses globally on a challenge", async () => {
  let n = 0,
    now = start;
  const service = new Service(
    new Budget(new Database(":memory:")),
    false,
    async () => {
      n++;
      if (n === 1) return fixture("checkins");
      if (n === 2) throw Error();
      return new Response("<html>challenge</html>");
    },
    () => now,
  );
  const results = await Promise.all(
    Array.from({ length: 100 }, () => service.read("checkins", query)),
  );
  expect(n).toBe(1);
  expect(results.every((r) => r.state === "ok")).toBe(true);
  now += 21000;
  expect(await service.read("checkins", query)).toMatchObject({
    state: "stale",
    ageSeconds: 21,
    data: results[0].data,
  });
  expect((await service.read("aim", query)).state).toBe("captcha_blocked");
  expect((await service.read("checkins", query)).data).toEqual(results[0].data);
  expect(n).toBe(3);
});
test("no upstream on invalid history, AIM follows server cursor and preserves messages on 404", async () => {
  const urls: URL[] = [];
  let now = start;
  const service = new Service(
    new Budget(new Database(":memory:")),
    false,
    async (url) => {
      urls.push(url);
      return fixture(urls.length === 1 ? "aim" : "aim-none");
    },
    () => now,
  );
  await service.read("pastNets", new URLSearchParams("Interval=8"));
  expect(urls).toHaveLength(0);
  await service.read("aim", query);
  now += 31000;
  const result = await service.read("aim", query);
  expect(urls.map((u) => u.searchParams.get("id"))).toEqual(["-100", "900003"]);
  expect(urls[0].searchParams.get("NetName")).toBe("Test & Radio");
  expect(result.state).toBe("ok");
  expect(result.data?.kind === "aim" && result.data.aim.messages.length).toBe(
    3,
  );
});
