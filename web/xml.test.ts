import { test, expect } from "bun:test";
import { parse, sources, Challenge, type Kind } from "./xml";
import { turn } from "./radio";
import turns from "../fixtures/expected/turns.json";

const fixture = (file: string) =>
  Bun.file(`${import.meta.dir}/../fixtures/xml/${file}.xml`).bytes();
const cases: [Kind, string][] = [
  ["aim", "aim-none"],
  ["checkins", "checkins-closed"],
];
for (const key in sources) if (isKind(key)) cases.push([key, sources[key][1]]);
function isKind(key: string): key is Kind {
  return Object.hasOwn(sources, key);
}
for (const [kind, file] of cases)
  test(file, async () => {
    const expected = await Bun.file(
      `${import.meta.dir}/../fixtures/expected/${file}.json`,
    ).json();
    expect(parse(kind, await fixture(file))).toEqual(expected);
  });
test("turns including portable, missing pointer and repeated station", async () => {
  const result = parse("checkins", await fixture("checkins"));
  if (result.kind !== "checkins") throw Error();
  const list = result.checkinList;
  for (const { userCall, ...expected } of turns.cases)
    expect(expected).toEqual(turn(list, userCall));
  expect(turn({ ...list, pointer: "99" }, "K0EDL").state).toBe("unknown");
  expect(
    turn(
      {
        ...list,
        checkins: list.checkins.map((c) => ({ ...c, callsign: "K0EDL-JOE" })),
      },
      "K0EDL",
    ).state,
  ).toBe("your_turn");
});
test("captcha", async () => {
  const bytes = await Bun.file("../fixtures/xml/captcha-page.html").bytes();
  expect(() => parse("activeNets", bytes)).toThrow(Challenge);
});
test("fuzz bytes, truncation, field order, nesting, private fields, missing optionals", async () => {
  const bytes = await fixture("checkins");
  const xml = Buffer.from(bytes).toString("latin1");
  const expected = parse("checkins", bytes);
  for (let i = 0; i < 250; i++) {
    const junk = crypto.getRandomValues(new Uint8Array(i * 4));
    for (const input of [
      junk,
      bytes.slice(0, Math.floor(Math.random() * (bytes.length - 30))),
    ]) {
      try {
        parse("checkins", input);
      } catch (e) {
        expect(String(e)).toBe("Error");
        continue;
      }
      throw Error("accepted invalid document");
    }
    const injected = [
      "Street",
      "zip",
      "IP_ADDR",
      "SrcIp",
      "postalCode",
      "homeAddress",
      "Unknown",
    ][i % 7];
    const secret = `<${injected}><Callsign>Private${i}</Callsign>Private${i}</${injected}>`;
    const shuffled = xml
      .replace(
        /<Checkin>\n([\s\S]*?)\n<\/Checkin>/g,
        (_, body: string) =>
          `<Checkin>${[...body.split("\n"), secret].sort(() => Math.random() - 0.5).join("")}</Checkin>`,
      )
      .replace("<Header>", `<Header><Warning>Safe${secret}</Warning>`)
      .replace("<FirstName>", `<FirstName>${secret}`)
      .replace("SerialNo", "SERIALNO")
      .replace("/SerialNo", "/SERIALNO");
    expect(parse("checkins", Buffer.from(shuffled, "latin1"))).toEqual({
      ...expected,
      warnings: ["Safe"],
    });
  }
});
