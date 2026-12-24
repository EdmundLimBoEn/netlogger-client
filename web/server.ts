import { Database } from "bun:sqlite";
import { Budget, Service } from "./service";
import { sources, type Kind } from "./xml";
import { mkdirSync } from "node:fs";
import { homedir } from "node:os";
import { isIPv4 } from "node:net";

const fixtures = process.env.NETLOGGER_FIXTURES === "1";
const directory = `${homedir()}/.local/state/netlogger-client`;
if (!fixtures) mkdirSync(directory, { recursive: true, mode: 0o700 });
const service = new Service(
  new Budget(
    new Database(fixtures ? ":memory:" : `${directory}/budget.sqlite`),
  ),
  fixtures,
);
const assets = new Map([
  ["/", "index.html"],
  ["/app.js", "dist/app.js"],
  ["/style.css", "style.css"],
]);
const headers = {
  "Cache-Control": "no-store",
  "Content-Security-Policy":
    "default-src 'self'; object-src 'none'; base-uri 'none'; frame-ancestors 'none'; form-action 'none'",
  "Referrer-Policy": "no-referrer",
};
function valid(s: string): s is Kind {
  return Object.hasOwn(sources, s);
}
function listenAddress() {
  if (process.env.TAILNET !== "1") return "127.0.0.1";
  const { success, stdout } = Bun.spawnSync(["/usr/bin/tailscale", "ip", "-4"]);
  const address = stdout.toString().trim();
  const [first, second] = address.split(".").map(Number);
  if (
    !success ||
    !isIPv4(address) ||
    first !== 100 ||
    second < 64 ||
    second > 127
  )
    throw Error("No Tailscale IPv4 address available");
  return address;
}
const server = Bun.serve({
  hostname: listenAddress(),
  port: Number(process.env.PORT ?? 8787),
  async fetch(req) {
    const { pathname, searchParams } = new URL(req.url);
    if (
      req.method !== "GET" ||
      req.headers.get("sec-fetch-site") === "cross-site"
    )
      return new Response(null, { status: 403 });
    const file = assets.get(pathname);
    if (file)
      return new Response(Bun.file(`${import.meta.dir}/${file}`), { headers });
    const kind = pathname.slice(5);
    if (pathname.startsWith("/api/") && valid(kind))
      return Response.json(await service.read(kind, searchParams), { headers });
    return new Response(null, { status: 404 });
  },
  error() {
    return new Response(null, { status: 500 });
  },
});
console.info("Listening on port", server.port, fixtures ? "fixtures" : "live");
