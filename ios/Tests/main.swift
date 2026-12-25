import Foundation

let base = URL(filePath: "fixtures", directoryHint: .isDirectory)
func fixture(_ name: String) throws -> Data {
  try Data(contentsOf: base.appending(path: "xml/\(name).xml"))
}
func expected(_ name: String) throws -> NSDictionary {
  try JSONSerialization.jsonObject(
    with: Data(contentsOf: base.appending(path: "expected/\(name).json"))) as! NSDictionary
}
func normalized(_ value: Any) -> Any {
  if let dict = value as? [String: Any] {
    return dict.filter { !($0.value is NSNull) }.mapValues(normalized)
  }
  if let array = value as? [Any] { return array.map(normalized) }
  return value
}
let encoder = JSONEncoder()
encoder.dateEncodingStrategy = .iso8601
for (endpoint, name) in Endpoint.allCases.map({ ($0, $0.spec.fixture) }) + [
  (.checkins, "checkins-closed"), (.aim, "aim-none"),
] {
  let output = try FeedParser.parse(fixture(name), endpoint: endpoint)
  let actual = try JSONSerialization.jsonObject(with: encoder.encode(output)) as! NSDictionary
  let reference = try normalized(expected(name)) as! NSDictionary
  precondition(actual == reference, "Fixture mismatch: \(name)")
  print("Matched", name)
}
do {
  _ = try FeedParser.parse(
    Data(contentsOf: base.appending(path: "xml/captcha-page.html")), endpoint: .activeNets)
  fatalError()
} catch Failure.captcha {}

let roster = try FeedParser.parse(fixture("checkins"), endpoint: .checkins).checkinList!
for row in try expected("turns")["cases"] as! [[String: Any]] {
  let state: Turn =
    switch row["state"] as! String {
    case "your_turn": .up
    case "next": .next
    case "waiting": .waiting(row["stationsAhead"] as! Int)
    case "passed": .passed
    case "not_checked_in": .notCheckedIn
    case "unknown": .unknown
    default: fatalError()
    }
  precondition(roster.turn(row["userCall"] as! String) == state)
}
let sample = try fixture("checkins")
let repeated = String(data: sample, encoding: .isoLatin1)!.replacingOccurrences(
  of: "ZZ1AAA", with: "K0EDL-NAME")
let duplicateRoster = try FeedParser.parse(repeated.data(using: .isoLatin1)!, endpoint: .checkins)
  .checkinList!
precondition(duplicateRoster.turn("K0EDL") == .next)
let past = try FeedParser.parse(fixture("past-checkins"), endpoint: .pastCheckins)
precondition(past.checkinList?.turn("K0EDL") == .unknown)
for _ in 0..<300 {
  let bytes = Data((0..<Int.random(in: 0...500)).map { _ in UInt8.random(in: 0...255) })
  for input in [bytes, Data(sample.prefix(Int.random(in: 0..<(sample.count - 20))))] {
    if (try? FeedParser.parse(input, endpoint: .checkins)) != nil {
      fatalError("Accepted malformed input")
    }
  }
  let privateTag = ["street", "BillingADDRESS", "PostalCode", "ZIP", "srcIP", "ip_addr", "OtherIp"]
    .randomElement()!
  let secret = "<\(privateTag)><Callsign>LEAK</Callsign>LEAK</\(privateTag)>"
  let fields = [
    "<SerialNo>8</SerialNo>", "<CallSign>Å1X\(secret)</CallSign>",
    "<Unknown><Grid>LEAK</Grid></Unknown>", secret,
  ].shuffled().joined()
  let xml =
    "<NetLoggerXML><Header><Warning>\(secret)</Warning></Header><CheckinList><Checkin>\(fields)</Checkin><Pointer>8</Pointer></CheckinList></NetLoggerXML>"
  let p = try FeedParser.parse(xml.data(using: .isoLatin1)!, endpoint: .checkins)
  let encoded = try encoder.encode(p)
  precondition(!String(decoding: encoded, as: UTF8.self).contains("LEAK"))
  precondition(p.checkinList?.turn("Å1X") == .up)
}
print("Turn cases and 900 fuzz inputs passed")
let utf8 =
  "<NetLoggerXML><CheckinList><Checkin><FirstName>François</FirstName></Checkin></CheckinList></NetLoggerXML>"
let declared = try FeedParser.parse(
  Data(("<?xml version=\"1.0\" encoding=\"UTF-8\"?>" + utf8).utf8), endpoint: .checkins)
let viaHTTP = try FeedParser.parse(Data(utf8.utf8), endpoint: .checkins, charset: "UTF-8")
for value in [declared, viaHTTP] {
  let first = value.checkinList!.checkins[0]
  precondition(first.firstName == "François" && !first.isCurrent && first.callsign.isEmpty)
}
let now = Date(timeIntervalSince1970: 0)
let url = URL.temporaryDirectory.appending(path: UUID().uuidString)
defer { try? FileManager.default.removeItem(at: url) }
for (endpoint, count) in [
  (Endpoint.activeNets, 1), (.checkins, 3), (.pastNets, 1), (.pastCheckins, 10), (.aim, 3),
  (.monitors, 1), (.systemMessages, 1),
] {
  var b = Budget()
  for i in 0..<count { try b.reserve(endpoint, now: now.addingTimeInterval(Double(i))) }
  try b.save(url)
  var restored = try Budget.load(url)
  do {
    try restored.reserve(endpoint, now: now.addingTimeInterval(59))
    fatalError()
  } catch Failure.limited(let date) { precondition(date.timeIntervalSince1970 == 60) }
  try restored.reserve(endpoint, now: now.addingTimeInterval(60))
}
for (header, seconds) in [("120", 120.0), ("Thu, 01 Jan 1970 00:03:00 GMT", 180), (nil, 600)] {
  var b = Budget()
  _ = b.backoff(header, now: now)
  try b.save(url)
  var restored = try Budget.load(url)
  for e in Endpoint.allCases {
    do {
      try restored.reserve(e, now: now.addingTimeInterval(seconds - 1))
      fatalError()
    } catch Failure.limited(let date) { precondition(date.timeIntervalSince1970 == seconds) }
    try restored.reserve(e, now: now.addingTimeInterval(seconds))
  }
}
let net = try FeedParser.parse(fixture("active-nets"), endpoint: .activeNets).nets![2]
let chat = Query(endpoint: .aim, net: net)
let initial = try chat.request(cursor: nil)
precondition(
  initial.url!.absoluteString
    == "https://www.netlogger.org/api/GetAIM?ServerName=TESTSRV1&NetName=Synthetic%20CW%20Practice&id=-100"
)
precondition((try? chat.request(cursor: "-1")) == nil)
precondition((try? Query(endpoint: .pastNets, days: 8).request(cursor: nil)) == nil)
var transcript = try FeedParser.parse(fixture("aim"), endpoint: .aim).aim!
transcript.append(transcript)
transcript.append(try FeedParser.parse(fixture("aim-none"), endpoint: .aim).aim!)
precondition(transcript.messages.count == 3 && transcript.nextRequestId == "900003")
let path = Grid("jo22")!.path(to: Grid("JO62")!)
precondition(abs(path.km - 541.25318) < 0.001 && path.bearing == 87)
precondition(
  Grid("FN31")!.path(to: Grid("FN31")!).km == 0 && Grid("JN") == nil && Grid("JO22ZY") == nil)
precondition(abs(Grid("JO22aa")!.lon * 180 / .pi - 4.04166667) < 0.00001)
precondition("50241".mhz == nil && "3.964.20".mhz == nil && "7035 kHz".mhz == 7.035)
var q = Contact(
  startedAtUtc: now, callsign: "zz1aaa", frequency: "7035 kHz", mode: "CW", rstSent: "599",
  rstReceived: "579", name: "José", grid: "FN31", notes: "Hi ☀")
let export = Contact.export([q], Profile(call: "K0EDL", grid: "OJ11"))
precondition(
  export
    == "<ADIF_VER:5>3.1.4 <EOH>\n<CALL:6>ZZ1AAA <QSO_DATE:8>19700101 <TIME_ON:6>000000 <BAND:3>40m <FREQ:5>7.035 <MODE:2>CW <RST_SENT:3>599 <RST_RCVD:3>579 <NAME:4>José <GRIDSQUARE:4>FN31 <COMMENT:4>Hi ☀ <STATION_CALLSIGN:5>K0EDL <MY_GRIDSQUARE:4>OJ11 <EOR>\n",
  export)
q.frequency = "50241"
precondition(!Contact.export([q], Profile()).contains("<FREQ"))
var other = Contact(startedAtUtc: now.addingTimeInterval(1800), callsign: "ZZ1AAA")
precondition(q.duplicates(other) && !q.duplicates(q))
other.startedAtUtc.addTimeInterval(1)
precondition(!q.duplicates(other))
other.netName = "Morning"
q.netName = other.netName
precondition(q.duplicates(other))
other.startedAtUtc.addTimeInterval(86400)
precondition(!q.duplicates(other))
print("Limits, requests, chat, grids, ADIF and duplicates passed")

let pastNet = try FeedParser.parse(fixture("past-nets"), endpoint: .pastNets).nets![0]
let historical = try Query(endpoint: .pastCheckins, net: pastNet).request(cursor: nil)
precondition(
  historical.url?.absoluteString
    == "https://www.netlogger.org/api/GetPastNetCheckins?ServerName=TESTSRV1&NetName=Synthetic%20Morning%20Net&NetID=500001"
)
let extended = try Query(endpoint: .pastNets, days: 30, name: "A+B & C").request(cursor: nil)
precondition(
  extended.url?.absoluteString
    == "https://www.netlogger.org/api/GetPastNets?Interval=30&NetNameLike=A%2BB%20%26%20C")
let followup = try chat.request(cursor: transcript.nextRequestId)
precondition(followup.url!.absoluteString.hasSuffix("&id=900003"))
precondition(
  followup.value(forHTTPHeaderField: "User-Agent")
    == "NetloggerClient/0.1 (K0EDL; +https://github.com/EdmundLimBoEn/netlogger-client)")

let second = Contact(
  startedAtUtc: Date(timeIntervalSince1970: 86401), callsign: "ZZ1AAA/P",
  band: "6m", frequency: "50241", mode: "USB", notes: "東京 📻")
let records = Contact.export([q, second], Profile()).components(separatedBy: "<EOR>\n")
precondition(records.count == 3 && records[2].isEmpty)
precondition(
  records[1]
    == "<CALL:8>ZZ1AAA/P <QSO_DATE:8>19700102 <TIME_ON:6>000001 <BAND:2>6m <MODE:3>SSB <SUBMODE:3>USB <COMMENT:4>東京 📻 "
)

let malicious = """
  <NetLoggerXML><MessageList><Message><MessageText><b onclick="bad()">Visible</b>
  <script>LEAK</script><address>LEAK</address><a href="javascript:bad()">plain</a>
  <a href="https://example.org" onclick="bad()">safe</a></MessageText></Message></MessageList></NetLoggerXML>
  """
let notice = try FeedParser.parse(Data(malicious.utf8), endpoint: .systemMessages)
precondition(
  notice.systemMessages?.first?.text
    == "<b>Visible</b>\nplain\n<a href=\"https://example.org\">safe</a>")
print("Historical requests, cursor continuation, multiple records and notice sanitisation passed")
