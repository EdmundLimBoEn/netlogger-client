import Foundation

enum Endpoint: String, CaseIterable {
  case activeNets, pastNets, checkins, pastCheckins, aim, monitors, systemMessages
  var spec: (path: String, fixture: String, limit: Int, interval: Int, container: String) {
    switch self {
    case .activeNets: ("GetActiveNets", "active-nets", 1, 60, "serverlist")
    case .pastNets: ("GetPastNets", "past-nets", 1, 60, "serverlist")
    case .checkins: ("GetCheckins", "checkins", 3, 20, "checkinlist")
    case .pastCheckins: ("GetPastNetCheckins", "past-checkins", 10, 60, "checkinlist")
    case .aim: ("GetAIM", "aim", 3, 30, "aimtranscript")
    case .monitors: ("GetMonitors", "monitors", 1, 60, "monitorlist")
    case .systemMessages: ("GetSystemMessages", "system-messages", 1, 60, "messagelist")
    }
  }
  var container: String { spec.container }
}

struct Query: Hashable {
  let endpoint: Endpoint
  var net: Net?
  var days = 7
  var name = ""
  static func == (lhs: Query, rhs: Query) -> Bool {
    lhs.endpoint == rhs.endpoint && lhs.net?.id == rhs.net?.id && lhs.days == rhs.days
      && lhs.name == rhs.name
  }
  func hash(into hasher: inout Hasher) {
    hasher.combine(endpoint)
    hasher.combine(net?.id)
    hasher.combine(days)
    hasher.combine(name)
  }
  func request(cursor: String?) throws -> URLRequest {
    var parts = URLComponents()
    parts.scheme = "https"
    parts.host = "www.netlogger.org"
    parts.path = "/api/" + endpoint.spec.path
    var items = [URLQueryItem]()
    func add(_ key: String, _ value: String) { items.append(URLQueryItem(name: key, value: value)) }
    switch endpoint {
    case .pastNets:
      guard days > 0 && (days <= 7 || !name.trimmed.isEmpty) else { throw Failure.invalid }
      add("Interval", String(days))
      if !name.trimmed.isEmpty { add("NetNameLike", name.trimmed) }
    case .activeNets, .systemMessages: break
    default:
      guard let net, !net.netName.isEmpty, !net.serverName.isEmpty else { throw Failure.invalid }
      add("ServerName", net.serverName)
      add("NetName", net.netName)
      if endpoint == .pastCheckins {
        guard let id = net.netId else { throw Failure.invalid }
        add("NetID", id)
      }
      if endpoint == .aim {
        let id = cursor ?? "-100"
        guard cursor == nil || (Int(id) ?? -1) >= 0 else { throw Failure.invalid }
        add("id", id)
      }
    }
    if !items.isEmpty {
      parts.queryItems = items
      parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(
        of: "+", with: "%2B")
    }
    guard let url = parts.url else { throw Failure.invalid }
    var request = URLRequest(
      url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
    request.setValue(
      "NetloggerClient/0.1 (K0EDL; +https://github.com/EdmundLimBoEn/netlogger-client)",
      forHTTPHeaderField: "User-Agent")
    return request
  }
}

struct Budget: Codable {
  private var sent = [String: [Date]]()
  private var until: Date?
  static func load(_ url: URL) throws -> Self {
    guard FileManager.default.fileExists(atPath: url.path) else { return Self() }
    return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
  }
  func save(_ url: URL) throws { try JSONEncoder().encode(self).write(to: url, options: .atomic) }
  mutating func reserve(_ endpoint: Endpoint, now: Date) throws {
    if let until, now < until { throw Failure.limited(until) }
    let key = endpoint.rawValue
    let recent = sent[key, default: []].filter { now.timeIntervalSince($0) < 60 }
    if recent.count >= endpoint.spec.limit, let first = recent.min() {
      throw Failure.limited(first.addingTimeInterval(60))
    }
    sent[key] = recent + [now]
  }
  mutating func backoff(_ header: String?, now: Date) -> Failure {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = .gmt
    f.dateFormat = "EEE',' dd MMM yyyy HH':'mm':'ss z"
    let raw = header?.trimmed ?? ""
    let seconds = Int(raw).flatMap { $0 >= 0 ? Double($0) : nil }
    let deadline =
      seconds.map { now.addingTimeInterval($0) } ?? f.date(from: raw) ?? now.addingTimeInterval(600)
    let stop = max(deadline, until ?? now)
    until = stop
    return .limited(stop)
  }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) { completionHandler(nil) }
}

actor Service {
  let scenario: String?
  private let file: URL
  private let session = URLSession(
    configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
  private var blocked = false
  private var unsaved: Budget?
  init(
    scenario: String?, file: URL = URL.applicationSupportDirectory.appending(path: "budget.json")
  ) {
    self.scenario = scenario
    self.file = file
  }

  func fetch(_ query: Query, cursor: String?) async throws -> Parsed {
    let endpoint = query.endpoint
    let request = try query.request(cursor: cursor)
    let data: Data
    var charset: String?
    var status = 200
    if let scenario {
      try await Task.sleep(for: .milliseconds(scenario == "loading" ? 20000 : 180))
      if scenario == "offline" { throw Failure.offline }
      if scenario == "limited" { throw Failure.limited(Date().addingTimeInterval(60)) }
      if scenario == "captcha" { throw Failure.captcha }
      let closed = scenario == "closed" && endpoint == .checkins
      let filename =
        closed
        ? "checkins-closed"
        : (endpoint == .aim && cursor != nil ? "aim-none" : endpoint.spec.fixture)
      guard
        let url = Bundle.main.url(forResource: filename, withExtension: "xml", subdirectory: "xml")
      else { throw Failure.invalid }
      data = try Data(contentsOf: url)
    } else {
      guard !blocked else { throw Failure.captcha }
      try FileManager.default.createDirectory(
        at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      var budget = try unsaved ?? Budget.load(file)
      try budget.reserve(endpoint, now: Date())
      try budget.save(file)
      unsaved = nil
      let (bytes, response) = try await session.data(for: request)
      guard let http = response as? HTTPURLResponse else { throw Failure.invalid }
      status = http.statusCode
      if status == 429 {
        // Another endpoint may have reserved a slot during the await.
        var latest = try unsaved ?? Budget.load(file)
        let reason = latest.backoff(http.value(forHTTPHeaderField: "Retry-After"), now: Date())
        unsaved = latest
        try latest.save(file)
        unsaved = nil
        throw reason
      }
      data = bytes
      charset = http.textEncodingName
      if http.mimeType == "text/html"
        && !String(decoding: bytes.prefix(256), as: UTF8.self).lowercased().contains(
          "<netloggerxml")
      {
        blocked = true
        throw Failure.captcha
      }
    }
    var result: Parsed
    do { result = try FeedParser.parse(data, endpoint: endpoint, charset: charset) } catch Failure
      .captcha
    {
      blocked = true
      throw Failure.captcha
    } catch {
      if endpoint == .aim && status == 404 {
        return Parsed(
          kind: "aim", responseCode: 404, warnings: [],
          aim: Chat(
            serverName: query.net?.serverName ?? "", netName: query.net?.netName ?? "",
            nextRequestId: cursor, messages: []))
      }
      throw error
    }
    let code = status == 200 ? result.responseCode ?? 200 : status
    if result.kind == "error" {
      if code == 404 && [.aim, .monitors, .checkins].contains(endpoint) { throw Failure.closed }
      throw Failure.invalid
    }
    guard
      code == 200
        || (code == 404 && [.aim, .monitors, .checkins, .pastCheckins].contains(endpoint))
    else { throw Failure.invalid }
    if scenario == "empty" || code == 404 {
      if result.nets != nil { result.nets = [] }
      result.checkinList = result.checkinList.map {
        Roster(
          serverName: $0.serverName, netName: $0.netName, checkinCount: 0, pointer: nil,
          checkins: [])
      }
      result.aim?.messages = []
      result.monitors = result.monitors.map {
        Audience(serverName: $0.serverName, netName: $0.netName, monitorCount: 0, monitors: [])
      }
      if result.systemMessages != nil { result.systemMessages = [] }
    }
    return result
  }
}
