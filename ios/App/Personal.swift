import SwiftUI
import UniformTypeIdentifiers

struct ADIF: Transferable {
  let text: String
  static var transferRepresentation: some TransferRepresentation {
    DataRepresentation(exportedContentType: .data) { value in Data(value.text.utf8) }
      .suggestedFileName("Contacts.adi")
  }
}
struct Log: View {
  @Environment(Store.self) var store
  var body: some View {
    NavigationStack {
      List {
        ForEach(store.contacts) { q in
          Button {
            store.editing = q
          } label: {
            VStack(alignment: .leading, spacing: 7) {
              HStack(alignment: .firstTextBaseline) {
                Text(q.callsign).font(.title3.bold())
                Spacer()
                Text(joined(q.band, q.mode)).foregroundStyle(Color.sea)
              }
              Text(q.startedAtUtc.utc()).font(.subheadline).monospacedDigit()
              let details = joined(q.name, q.frequency, q.netName)
              if !details.isEmpty { Text(details).font(.subheadline).foregroundStyle(.secondary) }
            }.padding(.vertical, 9).contentShape(Rectangle())
          }.buttonStyle(.plain).listRowBackground(Color.clear)
        }
      }.paper().navigationTitle("Contact log")
        .overlay {
          if store.contacts.isEmpty {
            ContentUnavailableView(
              "No contacts yet", systemImage: "book.closed",
              description: Text("Add a contact here or from a station’s details."))
          }
        }
        .toolbar {
          if !store.contacts.isEmpty {
            ShareLink(
              item: ADIF(text: Contact.export(store.contacts, store.profile)),
              preview: SharePreview("Contacts.adi")
            ) { Label("Export ADIF", systemImage: "square.and.arrow.up") }
          }
          Button("Add contact", systemImage: "plus") { store.editing = Contact() }
        }
    }
  }
}
struct Editor: View {
  @Environment(Store.self) var store
  @State var entry: Contact
  @State private var deleting = false
  @State private var duplicate = false
  var body: some View {
    @Bindable var store = store
    let existing = store.contacts.contains { $0.id == entry.id }
    let match = store.contacts.contains(where: entry.duplicates)
    NavigationStack {
      Form {
        Section("Station") {
          field("Call sign", $entry.callsign).textInputAutocapitalization(.characters)
          field("Name", $entry.name)
          field("Grid", $entry.grid).textInputAutocapitalization(.characters)
          DatePicker("Time (UTC)", selection: $entry.startedAtUtc).environment(\.timeZone, .gmt)
          field("Net name", $entry.netName)
          if match { Label("Possible duplicate contact.", systemImage: "doc.on.doc") }
        }
        Section("Signal") {
          field("Band", $entry.band)
          field("Frequency", $entry.frequency)
          field("Mode", $entry.mode).textInputAutocapitalization(.characters)
          field("RST sent", $entry.rstSent)
          field("RST received", $entry.rstReceived)
        }
        Section("Notes") {
          TextField("Notes", text: $entry.notes, axis: .vertical).lineLimit(2...8)
        }
        if existing { Button("Delete contact", systemImage: "trash") { deleting = true } }
      }.autocorrectionDisabled().navigationTitle(existing ? "Edit contact" : "New contact")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) { Button("Cancel") { store.editing = nil } }
          ToolbarItem(placement: .confirmationAction) {
            Button("Save") {
              if match { duplicate = true } else { store.save(entry) }
            }.disabled(entry.callsign.trimmed.isEmpty)
          }
        }
        .confirmationDialog(
          "Delete this contact?", isPresented: $deleting, titleVisibility: .visible
        ) {
          Button("Delete") { store.save(entry, delete: true) }
        }
        .confirmationDialog(
          "Possible duplicate contact.", isPresented: $duplicate, titleVisibility: .visible
        ) {
          Button("Save anyway") { store.save(entry) }
        }
        .alert("Couldn’t access the contact log.", isPresented: $store.storageError) {
          Button("OK") {}
        }
    }
  }
}

private func field(_ title: String, _ binding: Binding<String>) -> some View {
  LabeledContent(title) {
    TextField(title, text: binding, prompt: Text("Enter value")).multilineTextAlignment(.trailing)
  }
}

struct Settings: View {
  @Environment(Store.self) var store
  var body: some View {
    @Bindable var store = store
    NavigationStack {
      Form {
        Section {
          field("Call sign", $store.profile.call).textInputAutocapitalization(.characters)
          field("Name", $store.profile.name)
          field("Grid", $store.profile.grid).textInputAutocapitalization(.characters)
          if !store.profile.grid.isEmpty && Grid(store.profile.grid) == nil {
            Text("Use a 4 or 6 character Maidenhead grid.")
          }
          Picker("Distance", selection: $store.profile.miles) {
            Text("Kilometres").tag(false)
            Text("Miles").tag(true)
          }
        } header: {
          Text("My station")
        } footer: {
          Text(
            "Save your call sign to see when you’re next or up. Keep the net open in the foreground. Updates run about every 20 seconds and can miss short turns. No background alerts."
          )
        }.autocorrectionDisabled()
        Section {
          NavigationLink("System messages") { Notices() }
        } footer: {
          Text(
            "Netlogger Client · Unofficial\nRead-only access. Not affiliated with NetLogger. Your log and settings stay on this device."
          )
        }
      }.navigationTitle("Settings")
    }
  }
}

struct Notices: View {
  @Environment(Store.self) var store
  let query = Query(endpoint: .systemMessages)
  @State private var seen = Set<String>()
  var body: some View {
    let items = store[query].value?.systemMessages
    List {
      Freshness(query: query)
      if items?.isEmpty == true { Text("No system messages.").listRowBackground(Color.clear) }
      ForEach(items ?? [], id: \.id) { item in
        VStack(alignment: .leading, spacing: 7) {
          Text(
            joined(seen.contains(item.id) ? "" : "New", item.postedBy, item.postedAt?.utc() ?? "")
          ).font(.caption).foregroundStyle(.secondary)
          if item.netControlOnly { Text("For net control").font(.subheadline.bold()) }
          Text(
            verbatim: item.text.replacingOccurrences(of: "<br>", with: "\n").replacingOccurrences(
              of: "</p>", with: "\n"
            )
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(
              of: "&amp;", with: "&"))
        }.padding(.vertical, 6).listRowBackground(Color.clear)
          .onAppear { store.profile.seen.insert(item.id) }
      }
    }.paper().navigationTitle("System messages").navigationBarTitleDisplayMode(.inline)
      .onAppear { seen = store.profile.seen }
      .modifier(Poll(query: query))
  }
}
