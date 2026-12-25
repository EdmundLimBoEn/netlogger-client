import Foundation
import os

enum Failure: Error, Equatable {
  case captcha
  case limited(Date)
  case offline, invalid, closed
}

struct Parsed: Codable {
  var kind: String
  var responseCode: Int?
  var error: String?
  var warnings: [String]
  var createdAtUtc: Date?
  var nets: [Net]?
  var checkinList: Roster?
  var aim: Chat?
  var monitors: Audience?
  var systemMessages: [Notice]?
}

private final class Node {
  let tag: String
  var children = [Node]()
  var text = ""
  var markup = ""
  var href: String?
  init(_ tag: String) { self.tag = tag }
  func all(_ name: String) -> [Node] { children.filter { $0.tag == name } }
  subscript(_ name: String) -> String { children.first { $0.tag == name }?.text.trimmed ?? "" }
  func date(_ key: String) -> Date? {
    let s = self[key]
    guard s.count == 19, !s.hasPrefix("0000") else { return nil }
    return try? Date(s.replacingOccurrences(of: " ", with: "T") + "Z", strategy: .iso8601)
  }
  func net(server: String, past: Bool) -> Net {
    let alt = self["altnetname"].nonempty
    return Net(
      serverName: server, netName: self["netname"], altNetName: alt,
      displayName: alt ?? self["netname"],
      frequency: self["frequency"], frequencyMHz: self["frequency"].mhz, band: self["band"],
      adifBand: adifBand(self["band"], self["frequency"]),
      mode: self["mode"], logger: self["logger"], netControl: self["netcontrol"],
      openedAt: date("date"), monitoringCount: Int(self["subscribercount"]),
      netId: past ? self["netid"].nonempty : nil, closedAt: date("closedat"),
      lastActivityAt: date("lastactivity"),
      aimEnabled: past ? self["aim"].nonempty.map { $0 == "Y" } : nil)
  }
  func roster() -> Roster {
    let pointer = self["pointer"].nonempty
    let stations = all("checkin").map { n in
      Station(
        serialNo: n["serialno"], callsign: n["callsign"], state: n["state"], remarks: n["remarks"],
        qslInfo: n["qslinfo"], cityCountry: n["citycountry"], firstName: n["firstname"],
        preferredName: n["preferredname"], status: n["status"], county: n["county"],
        grid: n["grid"], memberId: n["memberid"], country: n["country"], dxcc: n["dxcc"],
        isCurrent: pointer == n["serialno"])
    }.sorted { $0.serialNo.compare($1.serialNo, options: .numeric) == .orderedAscending }
    return Roster(
      serverName: self["servername"], netName: self["netname"],
      checkinCount: Int(self["checkincount"]), pointer: pointer, checkins: stations)
  }
  func notice() -> Notice {
    Notice(
      id: self["id"], postedBy: self["postedby"], postedAt: date("dateposted"),
      netControlOnly: self["isfornetcontrolonly"] == "1", expiresAt: date("expires"),
      target: self["target"], text: all("messagetext").first?.markup.trimmed ?? "")
  }
}

extension String {
  fileprivate var escaped: String {
    replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
      .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
  }
}

final class FeedParser: NSObject, XMLParserDelegate {
  private var stack = [Node("document")]
  private var dropping = 0
  private var failed = false
  func parser(
    _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
    qualifiedName: String?, attributes attributesDict: [String: String]
  ) {
    let key = elementName.lowercased().trimmed
    // The protocol's AIMTranscript wrapper itself contains "ip".
    if dropping > 0
      || (key != "aimtranscript"
        && ["street", "zip", "postal", "address", "ip"].contains(where: key.contains))
      || ["style", "iframe", "object", "script"].contains(key)
    {
      dropping += 1
      return
    }
    guard stack.count < 64 else {
      failed = true
      parser.abortParsing()
      return
    }
    let node = Node(key)
    if key == "a", let href = attributesDict["href"], let url = URL(string: href),
      ["http", "https"].contains(url.scheme?.lowercased()), url.host != nil
    {
      node.href = href
    }
    stack.last?.children.append(node)
    stack.append(node)
  }
  func parser(_ parser: XMLParser, foundCharacters string: String) {
    guard dropping == 0 else { return }
    stack.last?.text += string
    if stack.contains(where: { $0.tag == "messagetext" }) { stack.last?.markup += string.escaped }
  }
  func parser(_ parser: XMLParser, foundCDATA block: Data) {
    self.parser(parser, foundCharacters: String(decoding: block, as: UTF8.self))
  }
  func parser(
    _ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
    qualifiedName: String?
  ) {
    if dropping > 0 {
      dropping -= 1
      return
    }
    guard stack.count > 1, let node = stack.popLast(),
      stack.contains(where: { $0.tag == "messagetext" })
    else { return }
    switch node.tag {
    case "b", "i", "u", "p": stack.last?.markup += "<\(node.tag)>\(node.markup)</\(node.tag)>"
    case "br": stack.last?.markup += "<br>"
    case "a":
      if let href = node.href {
        stack.last?.markup += "<a href=\"\(href.escaped)\">\(node.markup)</a>"
      } else {
        stack.last?.markup += node.markup
      }
    default: stack.last?.markup += node.markup
    }
  }
  func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) { failed = true }

  static func parse(_ bytes: Data, endpoint: Endpoint, charset: String? = nil) throws -> Parsed {
    let prefix = String(decoding: bytes.prefix(1024), as: UTF8.self).lowercased()
    if prefix.contains("<html") || prefix.contains("<!doctype html") { throw Failure.captcha }
    let declaration = String(prefix.prefix { $0 != ">" })
    var encoding = String.Encoding.isoLatin1
    var declared: String?
    if declaration.contains("<?xml"),
      let match = declaration.firstMatch(of: /encoding\s*=\s*["']([a-z0-9._-]+)["']/)
    {
      declared = String(match.1)
    }
    if let name = declared ?? charset {
      let cf = CFStringConvertIANACharSetNameToEncoding(name as CFString)
      if cf != kCFStringEncodingInvalidId {
        encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
      }
    }
    guard var xml = String(data: bytes, encoding: encoding),
      !xml.localizedCaseInsensitiveContains("<!DOCTYPE"),
      !xml.localizedCaseInsensitiveContains("<!ENTITY")
    else { throw Failure.invalid }
    func replace(_ pattern: String, _ value: String) {
      xml = xml.replacingOccurrences(of: pattern, with: value, options: .regularExpression)
    }
    replace(#"^\uFEFF?\s*<\?xml[^>]*>"#, "")
    replace(#"<(/?)\s+([a-zA-Z_])"#, "<$1$2")
    replace(#"(?i)<img\b[^>]*>"#, "")
    replace(#"(?i)<br\s*>"#, "<br/>")
    let reader = FeedParser()
    let parser = XMLParser(data: Data(xml.utf8))
    parser.delegate = reader
    parser.shouldResolveExternalEntities = false
    guard parser.parse(), !reader.failed, reader.stack.count == 1,
      let root = reader.stack[0].all("netloggerxml").first
    else { throw Failure.invalid }
    let header = root.all("header").first ?? Node("header")
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = .gmt
    formatter.dateFormat = "EEE MM/dd/yyyy HH:mm:ss"
    let warnings = header.all("warning").compactMap { $0.text.trimmed.nonempty }
    for warning in warnings { Logger().warning("NetLogger: \(warning, privacy: .private)") }
    let body = root.all(endpoint.container).first
    let code = root["responsecode"].nonempty ?? body?["responsecode"] ?? ""
    let error = root["error"].nonempty ?? body?["error"].nonempty
    var result = Parsed(
      kind: endpoint.rawValue, responseCode: Int(code.prefix(3)), error: error,
      warnings: warnings, createdAtUtc: formatter.date(from: header["creationdateutc"]))
    if !root.all("error").isEmpty || body?.all("error").isEmpty == false {
      result.kind = "error"
      return result
    }
    guard let n = body else { throw Failure.invalid }
    switch endpoint {
    case .activeNets, .pastNets:
      result.nets = n.all("server").flatMap { server in
        server.all("net").map { $0.net(server: server["servername"], past: endpoint == .pastNets) }
      }
    case .checkins, .pastCheckins: result.checkinList = n.roster()
    case .aim:
      result.aim = Chat(
        serverName: n["servername"], netName: n["netname"],
        nextRequestId: n["aimnextrequestid"].nonempty,
        messages: n.all("aimentry").map {
          Chat.Line(
            id: $0["id"], callsign: $0["callsign"], message: $0["message"],
            sentAt: $0.date("aim_time"))
        })
    case .monitors:
      result.monitors = Audience(
        serverName: n["servername"], netName: n["netname"], monitorCount: Int(n["monitorcount"]),
        monitors: n.all("monitor").map {
          let raw = $0["callsign"]
          let call = String(raw.prefix { $0 != "-" }).trimmed
          let valid =
            call.range(of: #"(?i)^[a-z0-9/]*[0-9][a-z/]+$"#, options: .regularExpression) != nil
          return Audience.Listener(
            callsign: raw, stationCall: valid ? call : raw, lastUpdateAt: $0.date("lastupdate"))
        })
    case .systemMessages:
      result.systemMessages = n.all("message").map { $0.notice() }.sorted {
        $0.id.compare($1.id, options: .numeric) == .orderedAscending
      }
    }
    return result
  }
}
