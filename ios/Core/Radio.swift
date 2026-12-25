import Foundation

extension String {
  var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
  var nonempty: String? { isEmpty ? nil : self }
  var mhz: Double? {
    let s = trimmed.lowercased()
    guard s.range(of: #"^[0-9]+(?:\.[0-9]+)?\s*(?:[mk]hz)?$"#, options: .regularExpression) != nil,
      let number = Double(s.prefix { $0.isNumber || $0 == "." })
    else { return nil }
    let value = s.hasSuffix("khz") ? number / 1000 : number
    return (0.1...1300).contains(value) ? value : nil
  }
}

func adifBand(_ band: String, _ frequency: String) -> String? {
  let bands: [(String, ClosedRange<Double>)] = [
    ("2190m", 0.1357...0.1378), ("630m", 0.472...0.479), ("560m", 0.501...0.504),
    ("160m", 1.8...2), ("80m", 3.5...4), ("60m", 5.06...5.45), ("40m", 7...7.3),
    ("30m", 10.1...10.15), ("20m", 14...14.35), ("17m", 18.068...18.168),
    ("15m", 21...21.45), ("12m", 24.89...24.99), ("10m", 28...29.7),
    ("8m", 40...45), ("6m", 50...54), ("5m", 54...69.9), ("4m", 70...71),
    ("2m", 144...148), ("1.25m", 222...225), ("70cm", 420...450), ("33cm", 902...928),
    ("23cm", 1240...1300),
  ]
  let name = band.lowercased().filter { !$0.isWhitespace }
  if bands.contains(where: { $0.0 == name })
    || ["13cm", "9cm", "6cm", "3cm", "1.25cm", "6mm", "4mm", "2.5mm", "2mm", "1mm", "submm"]
      .contains(name)
  {
    return name
  }
  guard let f = frequency.mhz else { return nil }
  let matches = bands.filter { $0.1.contains(f) }
  return matches.count == 1 ? matches.first?.0 : nil
}

struct Grid {
  let lat, lon: Double
  init?(_ raw: String) {
    let s = raw.trimmed.uppercased()
    guard s.range(of: #"^[A-R]{2}[0-9]{2}([A-X]{2})?$"#, options: .regularExpression) != nil else {
      return nil
    }
    let a = s.utf8.map(Double.init)
    func offset(_ i: Int) -> Double { a.count == 4 ? 0.5 : (a[i] - 65 + 0.5) / 24 }
    lon = ((a[0] - 65) * 20 + (a[2] - 48 + offset(4)) * 2 - 180) * .pi / 180
    lat = ((a[1] - 65) * 10 + a[3] - 48 + offset(5) - 90) * .pi / 180
  }
  func path(to dest: Grid) -> (km: Double, bearing: Int) {
    let d = dest.lon - lon
    let h = pow(sin((dest.lat - lat) / 2), 2) + cos(lat) * cos(dest.lat) * pow(sin(d / 2), 2)
    let angle = atan2(
      sin(d) * cos(dest.lat), cos(lat) * sin(dest.lat) - sin(lat) * cos(dest.lat) * cos(d))
    return (12742.0176 * asin(min(1, sqrt(h))), (Int((angle * 180 / .pi).rounded()) + 360) % 360)
  }
}

struct Net: Codable, Hashable, Identifiable {
  let serverName, netName: String
  let altNetName: String?
  let displayName, frequency: String
  let frequencyMHz: Double?
  let band: String
  let adifBand: String?
  let mode, logger, netControl: String
  let openedAt: Date?
  let monitoringCount: Int?
  let netId: String?
  let closedAt, lastActivityAt: Date?
  let aimEnabled: Bool?
  var id: String { "\(serverName)|\(netName)|\(netId ?? "")|\(openedAt?.ISO8601Format() ?? "")" }
}

struct Station: Codable {
  let serialNo, callsign, state, remarks, qslInfo, cityCountry, firstName, preferredName, status,
    county, grid, memberId, country, dxcc: String
  let isCurrent: Bool
  var name: String { preferredName.nonempty ?? firstName }
}

enum Turn: Equatable {
  case unknown, passed, notCheckedIn, next, up
  case waiting(Int)
}
struct Roster: Codable {
  let serverName, netName: String
  let checkinCount: Int?
  let pointer: String?
  let checkins: [Station]
  func turn(_ call: String) -> Turn {
    guard let current = checkins.firstIndex(where: \.isCurrent),
      let user = call.trimmed.uppercased().nonempty
    else { return .unknown }
    var passed = false
    for (index, s) in checkins.enumerated() {
      let c = s.callsign.uppercased()
      guard c == user || c.hasPrefix(user + "-") || c.hasPrefix(user + "/") else { continue }
      switch index - current {
      case ..<0: passed = true
      case 0: return .up
      case 1: return .next
      default: return .waiting(index - current - 1)
      }
    }
    return passed ? .passed : .notCheckedIn
  }
}

struct Chat: Codable {
  struct Line: Codable {
    let id, callsign, message: String
    let sentAt: Date?
  }
  let serverName, netName: String
  var nextRequestId: String?
  var messages: [Line]
  mutating func append(_ update: Chat) {
    var known = Set(messages.map(\.id))
    messages += update.messages.filter { $0.id.isEmpty || known.insert($0.id).inserted }
    nextRequestId = update.nextRequestId ?? nextRequestId
  }
}
struct Audience: Codable {
  struct Listener: Codable {
    let callsign, stationCall: String
    let lastUpdateAt: Date?
  }
  let serverName, netName: String
  let monitorCount: Int?
  let monitors: [Listener]
}
struct Notice: Codable {
  let id, postedBy: String
  let postedAt: Date?
  let netControlOnly: Bool
  let expiresAt: Date?
  let target, text: String
}

struct Profile: Codable {
  var call = "", name = "", grid = ""
  var miles = false
  var favourites = Set<String>(), seen = Set<String>()
}
struct Contact: Identifiable, Codable {
  var id = UUID(), startedAtUtc = Date(), createdAt = Date(), updatedAt = Date()
  var callsign = "", band = "", frequency = "", mode = "", rstSent = "", rstReceived = "",
    name = "", grid = "", notes = "", netName = ""
  var frequencyMHz: Double? { frequency.mhz }
  func duplicates(_ other: Contact) -> Bool {
    id != other.id && !callsign.trimmed.isEmpty
      && callsign.trimmed.uppercased() == other.callsign.uppercased()
      && startedAtUtc.ISO8601Format().prefix(10) == other.startedAtUtc.ISO8601Format().prefix(10)
      && (abs(startedAtUtc.timeIntervalSince(other.startedAtUtc)) <= 1800
        || (!netName.isEmpty && netName == other.netName))
  }
  static func export(_ log: [Contact], _ profile: Profile) -> String {
    var text = "<ADIF_VER:5>3.1.4 <EOH>\n"
    func field(_ key: String, _ value: String?) {
      guard let s = value?.trimmed.nonempty else { return }
      text += "<\(key):\(s.unicodeScalars.count)>\(s) "
    }
    for q in log {
      let stamp = q.startedAtUtc.ISO8601Format().filter(\.isNumber)
      field("CALL", q.callsign.uppercased())
      field("QSO_DATE", String(stamp.prefix(8)))
      field("TIME_ON", String(stamp.dropFirst(8).prefix(6)))
      field("BAND", adifBand(q.band, q.frequency))
      field("FREQ", q.frequencyMHz.map { NSDecimalNumber(value: $0).stringValue })
      let mode = q.mode.trimmed.uppercased()
      if ["USB", "LSB"].contains(mode) {
        field("MODE", "SSB")
        field("SUBMODE", mode)
      } else {
        field("MODE", mode)
      }
      field("RST_SENT", q.rstSent)
      field("RST_RCVD", q.rstReceived)
      field("NAME", q.name)
      if Grid(q.grid) != nil { field("GRIDSQUARE", q.grid.uppercased()) }
      field("COMMENT", q.notes)
      field("STATION_CALLSIGN", profile.call.uppercased())
      if Grid(profile.grid) != nil { field("MY_GRIDSQUARE", profile.grid.uppercased()) }
      text += "<EOR>\n"
    }
    return text
  }
}
