import { parseDocument, DomUtils } from "htmlparser2";
import type { Element, ChildNode } from "domhandler";
import { adifBand, mhz } from "./radio";

export const sources = {
  activeNets: ["GetActiveNets", "active-nets", 1, 60],
  pastNets: ["GetPastNets", "past-nets", 1, 60],
  checkins: ["GetCheckins", "checkins", 3, 20],
  pastCheckins: ["GetPastNetCheckins", "past-checkins", 10, 600],
  aim: ["GetAIM", "aim", 3, 30],
  monitors: ["GetMonitors", "monitors", 1, 60],
  systemMessages: ["GetSystemMessages", "system-messages", 1, 60],
} as const;
export type Kind = keyof typeof sources;
export class Challenge extends Error {}
const sensitive = /street|zip|postal|address|ip/i;
function children(node: Element | undefined, key: string) {
  return (
    node?.children.filter(
      (n): n is Element => DomUtils.isTag(n) && n.name === key.toLowerCase(),
    ) ?? []
  );
}
function plain(n: ChildNode): string {
  if (DomUtils.isText(n)) return n.data;
  if (n.type === "cdata") return DomUtils.textContent(n);
  return "";
}
const text = (n?: Element) => n?.children.map(plain).join("").trim() ?? "";
const get = (n: Element | undefined, key: string) => text(children(n, key)[0]);
const number = (s: string) => (/^\d+$/.test(s) ? Number(s) : null);
function utc(s: string) {
  const value =
    s.replace(/^\w+ (\d\d)\/(\d\d)\/(\d{4}) /, "$3-$1-$2 ").replace(" ", "T") +
    "Z";
  return /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$/.test(value) &&
    Number.isFinite(Date.parse(value))
    ? value
    : null;
}
function escape(s: string) {
  return s
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;");
}
function safe(n: ChildNode): string {
  if (!DomUtils.isTag(n)) return escape(plain(n));
  if (sensitive.test(n.name) || ["style", "iframe"].includes(n.name)) return "";
  const body = n.children.map(safe).join("");
  if (n.name === "br") return "<br>";
  if (["p", "b", "i", "u"].includes(n.name))
    return `<${n.name}>${body}</${n.name}>`;
  const href = n.attribs.href;
  if (n.name === "a" && /^https?:\/\//i.test(href) && URL.canParse(href))
    return `<a href="${escape(href)}">${body}</a>`;
  return body;
}
function identity(n: Element) {
  return { serverName: get(n, "ServerName"), netName: get(n, "NetName") };
}
function net(n: Element, serverName: string, past: boolean) {
  const netName = get(n, "NetName"),
    altNetName = get(n, "AltNetName") || null,
    frequency = get(n, "Frequency"),
    frequencyMHz = mhz(frequency),
    band = get(n, "Band");
  return {
    serverName,
    netName,
    altNetName,
    displayName: altNetName || netName,
    frequency,
    frequencyMHz,
    band,
    adifBand: adifBand(band, frequencyMHz),
    mode: get(n, "Mode"),
    logger: get(n, "Logger"),
    netControl: get(n, "NetControl"),
    openedAt: utc(get(n, "Date")),
    monitoringCount: number(get(n, "SubscriberCount")),
    ...(past
      ? {
          netId: get(n, "NetID"),
          closedAt: utc(get(n, "ClosedAt")),
          lastActivityAt: utc(get(n, "LastActivity")),
          aimEnabled: get(n, "AIM") === "Y",
        }
      : {}),
  };
}
function station(n: Element, pointer: string | null) {
  const serialNo = get(n, "SerialNo");
  return {
    serialNo,
    isCurrent: serialNo === pointer,
    callsign: get(n, "Callsign"),
    state: get(n, "State"),
    remarks: get(n, "Remarks"),
    qslInfo: get(n, "QSLInfo"),
    cityCountry: get(n, "CityCountry"),
    firstName: get(n, "FirstName"),
    preferredName: get(n, "PreferredName"),
    status: get(n, "Status"),
    county: get(n, "County"),
    grid: get(n, "Grid"),
    memberId: get(n, "MemberID"),
    country: get(n, "Country"),
    dxcc: get(n, "DXCC"),
  };
}
const containers = {
  activeNets: "ServerList",
  pastNets: "ServerList",
  checkins: "CheckinList",
  pastCheckins: "CheckinList",
  aim: "AIMTranscript",
  monitors: "MonitorList",
  systemMessages: "MessageList",
};
export function parse(kind: Kind, bytes: Uint8Array, contentType = "") {
  const encoding =
    /charset=["']?([\w-]+)/i.exec(contentType)?.[1] ??
    /^\s*<\?xml[^>]*encoding=["']([\w-]+)/i.exec(
      Buffer.from(bytes.subarray(0, 256)).toString("latin1"),
    )?.[1] ??
    "latin1";
  let xml: string;
  try {
    xml = /^(latin1|iso-8859-1)$/i.test(encoding)
      ? Buffer.from(bytes).toString("latin1")
      : new TextDecoder(encoding).decode(bytes);
  } catch {
    throw Error();
  }
  if (
    /^\s*(?:<!doctype\s+html|<html\b)/i.test(xml) ||
    (/h-captcha/i.test(xml) && !/<NetLoggerXML/i.test(xml))
  )
    throw new Challenge();
  if (!/<\/\s*NetLoggerXML\s*>\s*$/i.test(xml) || /<!DOCTYPE/i.test(xml))
    throw Error();
  const doc = parseDocument(xml.replace(/<(\/?)\s+([\w:.-]+)/g, "<$1$2"), {
    xmlMode: true,
    lowerCaseTags: true,
    lowerCaseAttributeNames: true,
  });
  const root = doc.children.find(DomUtils.isTag);
  if (root?.name !== "netloggerxml") throw Error();
  const header = children(root, "Header")[0],
    list = children(root, containers[kind])[0];
  const responseCode = number(
    (get(root, "ResponseCode") || get(list, "ResponseCode")).split(/\s/)[0],
  );
  const warnings = children(header, "Warning").map(text);
  const meta = {
    responseCode,
    warnings,
    error: get(root, "Error") || get(list, "Error") || null,
    createdAtUtc: utc(get(header, "CreationDateUTC")),
  };
  if (meta.error) return { ...meta, kind: "error" } as const;
  if (!list) throw Error();
  switch (kind) {
    case "activeNets":
    case "pastNets":
      return {
        ...meta,
        kind,
        nets: children(list, "Server").flatMap((s) =>
          children(s, "Net").map((n) =>
            net(n, get(s, "ServerName"), kind === "pastNets"),
          ),
        ),
      };
    case "checkins":
    case "pastCheckins": {
      const pointer = kind === "checkins" ? get(list, "Pointer") || null : null;
      const checkins = children(list, "Checkin")
        .map((n) => station(n, pointer))
        .sort((a, b) => Number(a.serialNo) - Number(b.serialNo));
      return {
        ...meta,
        kind,
        checkinList: {
          ...identity(list),
          checkinCount: number(get(list, "CheckinCount")),
          pointer,
          checkins,
        },
      };
    }
    case "aim":
      return {
        ...meta,
        kind,
        aim: {
          ...identity(list),
          nextRequestId: get(list, "AIMNextRequestID") || null,
          messages: children(list, "AIMEntry").map((n) => ({
            id: get(n, "id"),
            callsign: get(n, "Callsign"),
            message: get(n, "Message"),
            sentAt: utc(get(n, "aim_time")),
          })),
        },
      };
    case "monitors":
      return {
        ...meta,
        kind,
        monitors: {
          ...identity(list),
          monitorCount: number(get(list, "MonitorCount")),
          monitors: children(list, "Monitor").map((n) => {
            const callsign = get(n, "Callsign"),
              first = callsign.split("-")[0].trim();
            return {
              callsign,
              stationCall: /^[A-Z0-9/]*\d[A-Z]+(?:\/\w+)?$/i.test(first)
                ? first
                : "",
              lastUpdateAt: utc(get(n, "lastupdate")),
            };
          }),
        },
      };
    case "systemMessages":
      return {
        ...meta,
        kind,
        systemMessages: children(list, "Message")
          .map((n) => ({
            id: get(n, "id"),
            postedBy: get(n, "PostedBy"),
            postedAt: utc(get(n, "DatePosted")),
            netControlOnly: get(n, "IsForNetControlOnly") === "1",
            expiresAt: utc(get(n, "Expires")),
            target: get(n, "Target"),
            text: children(n, "MessageText").map(safe).join("").trim(),
          }))
          .sort((a, b) => Number(a.id) - Number(b.id)),
      };
  }
}
export type Parsed = ReturnType<typeof parse>;
export type Net = ReturnType<typeof net>;
export type Station = ReturnType<typeof station>;
