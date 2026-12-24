import { test, expect } from "bun:test";
import { mhz, adifBand, adif, path, duplicate, type Contact } from "./radio";
test("free text, units and ambiguous bands", () => {
  expect(
    ["3.964.20", "50241", "14.1 USB", "14074 kHz", "146.68", "7.035 MHz"].map(
      mhz,
    ),
  ).toEqual([null, null, null, 14.074, 146.68, 7.035]);
  expect(adifBand("70 cm", null)).toBe("70cm");
  expect(adifBand("", 14.074)).toBe("20m");
  expect(adifBand("", 54)).toBeNull();
});
test("Maidenhead centres and spherical path", () => {
  expect(path("FN31", "FN31")?.distance).toBe(0);
  expect(path("JN", "JO22")).toBeNull();
  expect(path("jo22", "JO62")?.distance).toBeCloseTo(541.25318, 4);
  expect(path("JO22", "JO62")?.bearing).toBeCloseTo(86.82468, 4);
  expect(path("JO22aa", "JO22ab", true)?.distance).toBeCloseTo(
    ((6371.0088 * Math.PI) / 4320) * 0.621371,
    5,
  );
  expect(path("JO22ab", "JO22aa")?.bearing).toBeCloseTo(180);
});
const time = "2026-12-25T01:02:03Z";
const c: Contact = {
  id: "a",
  createdAt: time,
  updatedAt: time,
  startedAtUtc: time,
  callsign: "ZZ1AAA",
  name: "José",
  notes: "𝄞 & Å",
  rstSent: "59",
  rstReceived: "57",
  band: "",
  frequency: "14.074",
  frequencyMHz: 14.074,
  mode: "FT8",
  netName: "Test",
  grid: "FN31",
};
test("ADIF uses Unicode character counts, UTC, no invented frequency", () => {
  const output = adif(
    [c, { ...c, frequency: "3.964.20", frequencyMHz: null }],
    { callsign: "K0EDL", name: "", grid: "OJ11", units: "km" },
  );
  expect(output).toContain(
    "<EOH>\r\n<CALL:6>ZZ1AAA<QSO_DATE:8>20261225<TIME_ON:6>010203<BAND:3>20m<FREQ:6>14.074<MODE:3>FT8<RST_SENT:2>59<RST_RCVD:2>57<NAME:4>José<GRIDSQUARE:4>FN31<COMMENT:5>𝄞 & Å<STATION_CALLSIGN:5>K0EDL<MY_GRIDSQUARE:4>OJ11<EOR>",
  );
  expect(output.match(/<FREQ:/g)).toHaveLength(1);
  expect(output.match(/<EOR>/g)).toHaveLength(2);
});
test("duplicate boundaries, UTC date and same net", () => {
  const other = {
    ...c,
    id: "b",
    callsign: "zz1aaa",
    netName: "Other",
    startedAtUtc: "2026-12-25T01:32:03Z",
  };
  expect(duplicate(c, other)).toBe(true);
  expect(duplicate(c, c)).toBe(false);
  const later = { ...other, startedAtUtc: "2026-12-25T01:32:04Z" };
  expect(duplicate(c, later)).toBe(false);
  expect(duplicate(c, { ...later, netName: "Test" })).toBe(true);
  expect(
    duplicate(c, { ...c, id: "b", startedAtUtc: "2026-12-26T01:02:03Z" }),
  ).toBe(false);
});
