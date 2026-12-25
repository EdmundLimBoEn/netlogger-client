import SwiftUI

@main struct Client: App {
  @State private var store = Store()
  var body: some Scene {
    WindowGroup {
      @Bindable var store = store
      TabView {
        Tab("Nets", systemImage: "antenna.radiowaves.left.and.right") { Nets(past: false) }
        Tab("History", systemImage: "clock") { Nets(past: true) }
        Tab("Log", systemImage: "book.closed") { Log() }
        Tab("Settings", systemImage: "gearshape") { Settings() }
      }
      .sheet(item: $store.editing) { entry in Editor(entry: entry) }
      .alert("Couldn’t access the contact log.", isPresented: $store.storageError) {
        Button("OK") {}
      }
      .environment(store).tint(.sea).preferredColorScheme(.dark)
    }
  }
}

struct Nets: View {
  @Environment(Store.self) var store
  let past: Bool
  @State private var search = ""
  @State private var band = ""
  @State private var name = ""
  @State private var days = 7
  @State private var history = Query(endpoint: .pastNets)
  @State private var filters = false
  @State private var path = [Net]()
  var query: Query { past ? history : Query(endpoint: .activeNets) }
  var body: some View {
    let snap = store[query]
    let nets = snap.value?.nets ?? []
    let bands = Set(nets.map(\.band)).filter { !$0.isEmpty }.sorted()
    let matches = nets.filter {
      (band.isEmpty || $0.band == band)
        && (search.isEmpty
          || joined($0.displayName, $0.netName, $0.frequency, $0.band, $0.mode, $0.netControl)
            .localizedCaseInsensitiveContains(search))
    }
    let rows =
      past
      ? matches
      : matches.sorted {
        store.profile.favourites.contains($0.netName)
          && !store.profile.favourites.contains($1.netName)
      }
    NavigationStack(path: $path) {
      List {
        HStack {
          Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
          TextField("Search nets", text: $search).autocorrectionDisabled()
          if !search.isEmpty {
            Button("Clear search", systemImage: "xmark.circle.fill") { search = "" }
              .labelStyle(.iconOnly).buttonStyle(.borderless)
          }
        }.listRowBackground(Color.clear)
        Freshness(query: query)
        if past {
          Button(joined("Last \(history.days) days", history.name), systemImage: "calendar") {
            filters = true
          }.listRowBackground(Color.clear)
        }
        if !band.isEmpty {
          Button("Clear band filter: \(band)", systemImage: "xmark.circle") { band = "" }
            .listRowBackground(Color.clear)
        }
        if rows.isEmpty && snap.value != nil {
          ContentUnavailableView(
            nets.isEmpty
              ? (past ? "No past nets in this range" : "No active nets") : "No matching nets",
            systemImage: "antenna.radiowaves.left.and.right.slash"
          ).listRowBackground(Color.clear)
        }
        ForEach(rows) { net in
          HStack {
            Button {
              path.append(net)
            } label: {
              NetRow(net: net, past: past)
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if !past {
              let pinned = store.profile.favourites.contains(net.netName)
              Button(
                pinned ? "Remove favourite" : "Add favourite",
                systemImage: pinned ? "star.fill" : "star"
              ) {
                withAnimation { store.profile.favourites.formSymmetricDifference([net.netName]) }
              }.labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(
                pinned ? Color.sea : .secondary
              ).frame(minWidth: 38, minHeight: 44)
            }
          }.listRowBackground(Color.clear)
        }
      }.paper()
        .navigationTitle(past ? "Past nets" : "Active nets")
        .navigationSubtitle("Netlogger Client · Unofficial")
        .navigationDestination(for: Net.self) { net in Live(net: net, past: past) }
        .scrollDismissesKeyboard(.immediately)
        .toolbar {
          Menu(
            "Band",
            systemImage: band.isEmpty
              ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill"
          ) {
            Picker("Band", selection: $band) {
              Text("All bands").tag("")
              ForEach(bands, id: \.self) { Text($0).tag($0) }
            }
          }
        }
        .modifier(Poll(query: path.isEmpty ? query : nil))
        .refreshable { await store.refresh(query, force: true) }
        .sheet(isPresented: $filters) {
          NavigationStack {
            Form {
              Stepper("Last \(days) days", value: $days, in: 1...365)
              TextField("Net name contains", text: $name)
              if days > 7 && name.trimmed.isEmpty { Text("Enter a name for more than 7 days.") }
            }.navigationTitle("History range").navigationBarTitleDisplayMode(.inline)
              .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { filters = false } }
                ToolbarItem(placement: .confirmationAction) {
                  Button("Apply") {
                    history = Query(endpoint: .pastNets, days: days, name: name.trimmed)
                    filters = false
                  }.disabled(days > 7 && name.trimmed.isEmpty)
                }
              }
          }.presentationDetents([.medium, .large])
            .onAppear {
              days = history.days
              name = history.name
            }
        }
    }
  }
}

struct NetRow: View {
  @Environment(Store.self) var store
  let net: Net
  let past: Bool
  var body: some View {
    VStack(alignment: .leading, spacing: 7) {
      Text(net.displayName.nonempty ?? "Unnamed net").font(.headline)
      Text(joined(net.frequency, net.band, net.mode)).foregroundStyle(Color.sea).monospacedDigit()
      Text(net.netControl.nonempty.map { "Control: \($0)" } ?? "No net control listed").font(
        .subheadline
      ).foregroundStyle(.secondary)
      if past {
        if let opened = net.openedAt {
          Text(opened.utc()).font(.caption).foregroundStyle(.secondary)
        }
      } else {
        HStack(spacing: 14) {
          if let count = net.monitoringCount {
            Label("\(count) monitoring", systemImage: "person.2")
          }
          if let opened = net.openedAt {
            TimelineView(.periodic(from: .now, by: 30)) { context in
              let now =
                store.scenario == nil
                ? context.date
                : (store[Query(endpoint: .activeNets)].value?.createdAtUtc ?? context.date)
              let minutes = max(0, Int(now.timeIntervalSince(opened) / 60))
              Label("\(minutes/60)h \(minutes%60)m", systemImage: "clock")
            }
          }
        }.font(.caption).foregroundStyle(.secondary).monospacedDigit()
      }
    }.padding(.vertical, 6)
  }
}

struct Live: View {
  @Environment(Store.self) var store
  let net: Net
  let past: Bool
  @State private var page: Endpoint = .checkins
  @State private var search = ""
  var roster: Query { Query(endpoint: past ? .pastCheckins : .checkins, net: net) }
  var query: Query { Query(endpoint: past ? .pastCheckins : page, net: net) }
  var body: some View {
    let data = store[query].value
    List {
      Text(joined(net.frequency, net.band, net.mode, net.netControl)).foregroundStyle(Color.sea)
        .monospacedDigit().listRowSeparator(.hidden).listRowBackground(Color.clear)
      if !past {
        Picker("Net view", selection: $page) {
          Text("Check-ins").tag(Endpoint.checkins)
          Text("Chat").tag(Endpoint.aim)
          Text("Monitors").tag(Endpoint.monitors)
        }.pickerStyle(.segmented).listRowSeparator(.hidden).listRowBackground(Color.clear)
        if !store.isClosed(roster) {
          if page != .checkins && store[roster].failure != nil { Freshness(query: roster) }
        }
      }
      Freshness(query: query)
      if let list = data?.checkinList {
        HStack {
          Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
          TextField("Search stations", text: $search).autocorrectionDisabled()
        }.listRowBackground(Color.clear)
        let stations = list.checkins.filter {
          search.isEmpty
            || joined(
              $0.callsign, $0.firstName, $0.preferredName, $0.grid, $0.cityCountry, $0.state,
              $0.remarks
            ).localizedCaseInsensitiveContains(search)
        }
        if stations.isEmpty {
          Text(search.isEmpty ? "No check-ins yet." : "No matching stations.").listRowBackground(
            Color.clear)
        }
        ForEach(Array(stations.enumerated()), id: \.offset) { _, station in
          let current = station.isCurrent && !past && !store.isClosed(roster)
          NavigationLink {
            Details(station: station, net: net)
          } label: {
            HStack(spacing: 12) {
              Text(station.serialNo).monospacedDigit().foregroundStyle(.secondary).frame(
                minWidth: 24)
              VStack(alignment: .leading, spacing: 4) {
                Text(station.callsign.nonempty ?? "Unknown station").font(.headline)
                let info = joined(station.name, station.grid, station.status)
                if !info.isEmpty { Text(info).font(.subheadline).foregroundStyle(.secondary) }
              }
              Spacer()
              if current {
                Label("Now", systemImage: "waveform").font(.subheadline.bold()).foregroundStyle(
                  Color.sea)
              }
            }.padding(.vertical, 7)
          }.listRowBackground(current ? Color.sea.opacity(0.11) : Color.clear)
        }
      }
      if let chat = data?.aim {
        Section("AIM · Read only") {
          if chat.messages.isEmpty { Text("No messages yet.") }
          ForEach(Array(chat.messages.enumerated()), id: \.offset) { _, line in
            VStack(alignment: .leading, spacing: 5) {
              HStack {
                Text(line.callsign).bold()
                Spacer()
                Text(line.sentAt?.utc("HH:mm") ?? "").font(.caption).foregroundStyle(.secondary)
              }
              Text(verbatim: line.message)
            }.padding(.vertical, 6)
          }
        }.listRowBackground(Color.clear)
      }
      if let audience = data?.monitors {
        if audience.monitors.isEmpty { Text("No monitors listed.").listRowBackground(Color.clear) }
        ForEach(Array(audience.monitors.enumerated()), id: \.offset) { _, listener in
          VStack(alignment: .leading, spacing: 5) {
            Text(listener.callsign)
            if let date = listener.lastUpdateAt {
              Text(date.utc()).font(.caption).foregroundStyle(.secondary)
            }
          }.padding(.vertical, 6).listRowBackground(Color.clear)
        }
      }
    }.paper()
      .navigationTitle(net.displayName).navigationBarTitleDisplayMode(.inline)
      .safeAreaInset(edge: .top, spacing: 0) {
        if !past && !store.isClosed(roster) {
          TurnBanner(snapshot: store[roster])
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal)
            .background(Color.ink)
        }
      }
      .modifier(Poll(query: roster))
      .modifier(Poll(query: query == roster ? nil : query))
      .refreshable { await store.refresh(query, force: true) }
  }
}

struct TurnBanner: View {
  @Environment(Store.self) var store
  let snapshot: Snapshot
  var body: some View {
    TimelineView(.periodic(from: .now, by: 5)) { time in
      let turn =
        snapshot.stale(time.date, .checkins)
        ? Turn.unknown : snapshot.value?.checkinList?.turn(store.profile.call) ?? .unknown
      if turn == .up || turn == .next {
        Label(turn == .up ? "You’re up" : "You’re next", systemImage: "bell.fill")
          .font(.title3.bold()).foregroundStyle(Color.sea).padding(.vertical, 6)
          .onChange(of: turn, initial: true) { _, _ in
            UIAccessibility.post(
              notification: .announcement, argument: turn == .up ? "You’re up" : "You’re next")
            UINotificationFeedbackGenerator().notificationOccurred(.success)
          }
      }
    }
  }
}

struct Details: View {
  @Environment(Store.self) var store
  let station: Station
  let net: Net
  var body: some View {
    let s = station
    let p = store.profile
    List {
      Section {
        if !s.name.isEmpty { LabeledContent("Name", value: s.name) }
        if !s.grid.isEmpty { LabeledContent("Grid", value: s.grid) }
        if let origin = Grid(p.grid), let dest = Grid(s.grid) {
          let path = origin.path(to: dest)
          let length = Int((p.miles ? path.km * 0.621371 : path.km).rounded())
          LabeledContent(
            "From \(p.grid.uppercased())",
            value: "\(length) \(p.miles ? "mi" : "km") · \(path.bearing)° true")
        }
        let location = joined(s.cityCountry, s.state, s.country)
        if !location.isEmpty { LabeledContent("Location", value: location) }
        if !s.county.isEmpty { LabeledContent("County", value: s.county) }
        if !s.dxcc.isEmpty { LabeledContent("DXCC", value: s.dxcc) }
        if !s.qslInfo.isEmpty { LabeledContent("QSL", value: s.qslInfo) }
      }
      Section(net.displayName) {
        LabeledContent("Check-in", value: s.serialNo)
        if !s.memberId.isEmpty { LabeledContent("Member ID", value: s.memberId) }
        if !s.status.isEmpty { LabeledContent("Status", value: s.status) }
        if !s.remarks.isEmpty { LabeledContent("Remarks", value: s.remarks) }
      }
      Button("Log contact", systemImage: "book.closed") {
        store.editing = Contact(
          callsign: s.callsign, band: net.band, frequency: net.frequency, mode: net.mode,
          name: s.name, grid: s.grid, netName: net.netName)
      }
    }.navigationTitle(s.callsign)
  }
}
