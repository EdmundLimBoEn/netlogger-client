import SwiftUI

struct Snapshot {
  var value: Parsed?
  var fetched: Date?
  var failure: Failure?
  var busy = false
  func stale(_ now: Date, _ endpoint: Endpoint) -> Bool {
    guard let fetched else { return false }
    return failure != nil || now.timeIntervalSince(fetched) > Double(2 * endpoint.spec.interval)
  }
}

@MainActor @Observable final class Store {
  let scenario: String?
  let service: Service
  private let defaults: UserDefaults
  private let file: URL
  private var snapshots = [Query: Snapshot]()
  private var closed = Set<String>()
  var profile: Profile {
    didSet { defaults.set(try? JSONEncoder().encode(profile), forKey: "profile") }
  }
  private(set) var contacts: [Contact]
  var storageError = false
  private var readable = true
  var editing: Contact?
  init() {
    let args = ProcessInfo.processInfo.arguments
    let demo = args.contains("-fixtures")
    let reset = demo && args.contains("-cleanSamples")
    let scenario =
      demo
      ? (["loading", "offline", "empty", "limited", "captcha", "closed", "stale", "up"].first {
        args.contains("-" + $0)
      } ?? "sample") : nil
    self.scenario = scenario
    service = Service(scenario: scenario)
    let defaults = demo ? UserDefaults(suiteName: "fixtureProfile")! : .standard
    self.defaults = defaults
    let seed =
      demo
      ? Profile(call: scenario == "up" ? "ZZ2BBB" : "K0EDL", name: "Edmund", grid: "OJ11")
      : Profile()
    var initialProfile =
      defaults.data(forKey: "profile").flatMap { try? JSONDecoder().decode(Profile.self, from: $0) }
      ?? seed
    if reset { initialProfile = seed }
    if scenario == "up" { initialProfile.call = "ZZ2BBB" }
    profile = initialProfile
    file = URL.applicationSupportDirectory.appending(path: demo ? "demo.json" : "contacts.json")
    contacts = []
    if !reset && FileManager.default.fileExists(atPath: file.path) {
      do { contacts = try JSONDecoder().decode([Contact].self, from: Data(contentsOf: file)) } catch
      {
        readable = false
        storageError = true
      }
    } else if demo && scenario != "empty" {
      contacts = [
        Contact(
          callsign: "ZZ2BBB", band: "80m", frequency: "3.964.20", mode: "SSB", rstSent: "59",
          rstReceived: "57", name: "Björn", grid: "JO22", netName: "Synthetic Evening Net"),
        Contact(
          startedAtUtc: Date().addingTimeInterval(-4200), callsign: "ZZ3CCC", band: "40m",
          frequency: "7.035 MHz", mode: "CW", rstSent: "599", rstReceived: "569",
          netName: "Synthetic CW Practice"),
      ]
    }
  }
  func save(_ entry: Contact, delete: Bool = false) {
    guard readable else {
      storageError = true
      return
    }
    var updated = contacts.filter { $0.id != entry.id }
    if !delete {
      var q = entry
      q.callsign = q.callsign.trimmed.uppercased()
      q.updatedAt = Date()
      updated.append(q)
      updated.sort { $0.startedAtUtc > $1.startedAtUtc }
    }
    do {
      try FileManager.default.createDirectory(
        at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      try JSONEncoder().encode(updated).write(
        to: file, options: [.atomic, .completeFileProtection])
      contacts = updated
      editing = nil
    } catch { storageError = true }
  }
  subscript(_ query: Query) -> Snapshot {
    var snap = snapshots[query] ?? Snapshot()
    if isClosed(query) { snap.failure = .closed }
    return snap
  }
  func isClosed(_ query: Query) -> Bool { query.net.map { closed.contains($0.id) } ?? false }
  func refresh(_ query: Query, force: Bool = false) async {
    var snap = self[query]
    guard !snap.busy, !isClosed(query), !Task.isCancelled else { return }
    if case .limited(let until) = snap.failure, until > Date() { return }
    if snap.failure == .captcha { return }
    if !force, let fetched = snap.fetched,
      Date().timeIntervalSince(fetched) < Double(query.endpoint.spec.interval)
    {
      return
    }
    snap.busy = true
    snapshots[query] = snap
    do {
      // Leaving a screen must not discard a 429 response already in flight.
      let service = service
      let cursor = snap.value?.aim?.nextRequestId
      var parsed = try await Task { try await service.fetch(query, cursor: cursor) }.value
      if var previous = snap.value?.aim, let update = parsed.aim {
        previous.append(update)
        parsed.aim = previous
      }
      snap = Snapshot(
        value: parsed, fetched: Date().addingTimeInterval(scenario == "stale" ? -480 : 0))
    } catch let issue as Failure {
      snap.failure = issue
      if issue == .closed, let net = query.net { closed.insert(net.id) }
    } catch let error as URLError {
      if error.code != .cancelled { snap.failure = .offline }
    } catch is CancellationError {
    } catch { snap.failure = .invalid }
    snap.busy = false
    snapshots[query] = snap
  }
  func follow(_ query: Query) async {
    repeat {
      await refresh(query)
      let snap = self[query]
      if isClosed(query) || snap.failure == .captcha { return }
      let interval = Double(query.endpoint.spec.interval)
      let wait: Double
      if case .limited(let date) = snap.failure {
        wait = date.timeIntervalSinceNow
      } else if snap.failure != nil || scenario == "stale" {
        wait = interval
      } else {
        wait = interval + (snap.fetched?.timeIntervalSinceNow ?? 0)
      }
      if ProcessInfo.processInfo.arguments.contains("-once") { return }
      do { try await Task.sleep(for: .seconds(max(1, wait))) } catch { return }
    } while !Task.isCancelled
  }
}

struct Poll: ViewModifier {
  @Environment(Store.self) var store
  @Environment(\.scenePhase) var phase
  let query: Query?
  func body(content: Content) -> some View {
    let active = phase == .active ? query : nil
    content.task(id: active) {
      if let active { await store.follow(active) }
    }
  }
}

extension Color {
  static let sea = Color(red: 0.54, green: 0.75, blue: 0.81)
  static let ink = Color(red: 0.046, green: 0.05, blue: 0.06)
}
extension View {
  func paper() -> some View {
    listStyle(.plain).scrollContentBackground(.hidden).background(Color.ink)
  }
}
extension Date {
  func utc(_ pattern: String = "d MMM yyyy · HH:mm") -> String {
    let f = DateFormatter()
    f.timeZone = .gmt
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = pattern
    return f.string(from: self) + " UTC"
  }
}
func joined(_ parts: String...) -> String { parts.filter { !$0.isEmpty }.joined(separator: " · ") }

struct Freshness: View {
  @Environment(Store.self) var store
  let query: Query
  var body: some View {
    let snap = store[query]
    TimelineView(.periodic(from: .now, by: 1)) { context in
      VStack(alignment: .leading, spacing: 5) {
        switch snap.failure {
        case .closed: Label("This net has closed.", systemImage: "checkmark.circle")
        case .captcha:
          Label(
            "NetLogger requires human verification. Requests have stopped.", systemImage: "lock")
        case .offline: Label("Offline. Check your connection.", systemImage: "wifi.slash")
        case .invalid:
          Label("Couldn’t read NetLogger’s response.", systemImage: "exclamationmark.circle")
        case .limited(let date):
          Label(
            "Rate limit reached. Retry in \(max(0,Int(ceil(date.timeIntervalSince(context.date)))))s.",
            systemImage: "clock")
        case nil:
          if snap.fetched == nil {
            HStack {
              ProgressView().controlSize(.small)
              Text("Loading…")
            }
          }
        }
        if let fetched = snap.fetched {
          let seconds = max(0, Int(context.date.timeIntervalSince(fetched)))
          let age = seconds < 60 ? "\(seconds)s" : "\(seconds/60)m"
          Text(
            joined(
              snap.stale(context.date, query.endpoint) && snap.failure != .closed
                ? "Stale data" : "", "Updated \(age) ago",
              store.scenario == nil ? "" : "Sample data")
          )
          .foregroundStyle(.secondary).monospacedDigit()
        }
      }.font(.subheadline)
    }.listRowSeparator(.hidden).listRowBackground(Color.clear)
  }
}
