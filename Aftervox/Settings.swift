import ImageIO
import PhotosUI
import SwiftUI

struct SettingsView: View {
  @EnvironmentObject var s: Session
  @State var logout = false
  @State var clear = false
  func row(_ text: String, _ icon: String, _ page: Page) -> some View {
    Button {
      s.go(page)
    } label: {
      HStack(spacing: 14) {
        Image(systemName: icon).frame(width: 24)
        Text(text)
        Spacer()
        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
      }.frame(minHeight: 38).contentShape(Rectangle())
    }
  }
  var body: some View {
    HStack {
      Text(String(s.name.prefix(1)).uppercased()).font(.title.bold()).frame(width: 56, height: 56)
        .background(.purple.gradient, in: Circle())
      VStack(alignment: .leading) {
        Text("PROFILE").font(.caption2).tracking(2)
        Text(s.name).font(.title2.bold())
      }
    }
    VStack(spacing: 12) {
      row("Hands-free playback", "waveform", .voice)
      row("Friends & Connect", "person.2", .social)
      row("Listening stats", "chart.bar", .stats)
      row("Edit profile", "pencil", .profile)
      row("Favourite artists", "star", .artists)
      Toggle("Cloud sync", isOn: $s.state.sync).onChange(of: s.state.sync) { _, _ in s.sync() }
    }.glass()
    Text("Playback").heading()
    VStack(spacing: 16) {
      Toggle("Autoplay similar music", isOn: $s.state.autoplay)
      Toggle("8D audio", isOn: $s.state.orbit)
      row("Sound controls", "slider.horizontal.3", .sound)
      SleepButton().frame(maxWidth: .infinity, alignment: .leading)
    }.glass()
    VStack {
      row("Default artwork", "photo", .artwork)
      Button("Clear recently played") { clear = true }.frame(
        maxWidth: .infinity, alignment: .leading
      ).padding(.vertical, 10)
        .confirmationDialog("Clear listening history?", isPresented: $clear) {
          Button("Clear history", role: .destructive) {
            s.state.recent = []
            s.persist()
          }
        }
    }.glass()
    Button("Sign out") { logout = true }.padding()
      .confirmationDialog("Sign out of Aftervox?", isPresented: $logout) {
        Button("Sign out", role: .destructive) { s.logout() }
      }
  }
}
struct VoiceView: View {
  @EnvironmentObject var s: Session
  @EnvironmentObject var voice: Assistant
  var body: some View {
    Text("Hands-free playback").heading()
    VStack(alignment: .leading, spacing: 18) {
      Toggle("Listen for Aftervox", isOn: $s.state.voice).onChange(of: s.state.voice) { _, _ in
        s.listen()
      }
      Picker("Language", selection: $s.state.speechLocale) {
        Text("English · India").tag("en-IN")
        Text("English · US").tag("en-US")
        Text("Hindi · India").tag("hi-IN")
      }.onChange(of: s.state.speechLocale) { _, _ in s.listen() }
      if s.state.voice {
        Label(
          voice.status.isEmpty ? "Requesting access…" : voice.status,
          systemImage: voice.listening ? "waveform" : "mic.slash")
        if !voice.listening { Button("Try again") { s.listen() } }
      }
    }.glass()
    Text(
      "Only listens while Aftervox is open. Speech recognition runs on this iPhone. Song searches send the title to Aftervox."
    ).font(.footnote).foregroundStyle(.secondary)
    ForEach(
      [
        "Aftervox play song", "Aftervox continue", "Aftervox stop", "Aftervox skip",
        "Aftervox previous",
        "Aftervox play [title] by [artist]",
      ], id: \.self
    ) { Text($0).font(.headline) }
    Text("Play song resumes the selected track. Stop pauses it. For a new song, say its full name.")
      .foregroundStyle(.secondary)
  }
}
struct ProfileView: View {
  @EnvironmentObject var s: Session
  @State var name = ""
  @State var age = ""
  @State var busy = false
  var body: some View {
    Text(s.name.isEmpty ? "Your profile" : "Edit profile").heading()
    Text("Display name").font(.caption)
    TextField("Name", text: $name).field()
    Text("Age at signup · Private").font(.caption)
    TextField("Age", text: $age).keyboardType(.numberPad).field()
    Button("Save") {
      busy = true
      s.run {
        defer { busy = false }
        try await s.updateProfile(name, Int(age) ?? 0)
      }
    }.buttonStyle(Primary()).disabled(
      busy || !(2...20).contains(name.trimmingCharacters(in: .whitespacesAndNewlines).count)
        || !(1...120).contains(Int(age) ?? 0)
    )
    .onAppear {
      name = s.name
      age = s.age == 0 ? "" : String(s.age)
    }
    if s.name.isEmpty { Button("Sign out") { s.logout() } }
  }
}
struct ArtistsView: View {
  @EnvironmentObject var s: Session
  @State private var query = ""
  @State private var options = [String]()
  @State private var chosen = [String]()
  var body: some View {
    Text("Choose artists").heading()
    Text("Pick up to 12 for your home mix.").foregroundStyle(.secondary)
    TextField("Search artists", text: $query).field().task(id: query) {
      options = []
      guard query.count > 1 else { return }
      do {
        try await Task.sleep(nanoseconds: 350_000_000)
        let row = try await s.api.call("/api/music/artists", ["query": query])
        if !Task.isCancelled { options = row.rows("artists").map { $0.text("name") } }
      } catch { if !Task.isCancelled { s.message(error.localizedDescription) } }
    }
    Button(chosen.isEmpty ? "Skip" : "Save \(chosen.count) artists") {
      s.state.artists = chosen
      s.state.onboarded = true
      s.persist()
      s.refresh()
      s.back()
    }.buttonStyle(Primary()).onAppear { chosen = s.state.artists }
    ForEach(chosen + options.filter { !chosen.contains($0) }, id: \.self) { name in
      Button {
        if chosen.contains(name) {
          chosen.removeAll { $0 == name }
        } else if chosen.count < 12 {
          chosen.append(name)
        }
      } label: {
        HStack {
          Text(name)
          Spacer()
          Image(systemName: chosen.contains(name) ? "checkmark.circle.fill" : "plus.circle")
        }.field()
      }
    }
  }
}
struct StatsView: View {
  @EnvironmentObject var s: Session
  var body: some View {
    Text("Listening stats").heading()
    Text("\(Int(s.state.listened/60)) min").font(.system(size: 50, weight: .bold))
    Text("Listening time on this device").foregroundStyle(.secondary)
    Text("Top artists").heading()
    ForEach(
      s.state.counts.keys.sorted { (s.state.counts[$0] ?? 0) > (s.state.counts[$1] ?? 0) }.prefix(
        15), id: \.self
    ) { key in
      HStack {
        Text(key)
        Spacer()
        Text("\(s.state.counts[key] ?? 0) plays")
      }.field()
    }
  }
}
struct SoundView: View {
  @EnvironmentObject var s: Session
  func knob(
    _ title: String, _ binding: Binding<Double>, _ range: ClosedRange<Double>, _ unit: String
  ) -> some View {
    VStack {
      HStack {
        Text(title)
        Spacer()
        Text(String(format: "%.1f %@", binding.wrappedValue, unit)).monospacedDigit()
      }
      Slider(value: binding, in: range)
    }
  }
  var body: some View {
    Text("Sound controls").heading()
    VStack(spacing: 16) {
      knob("Bass", $s.state.bass, -10...10, "dB")
      knob("Mids", $s.state.middle, -10...10, "dB")
      knob("Treble", $s.state.treble, -10...10, "dB")
      knob("Crossfade", $s.state.crossfade, 0...10, "s")
    }.glass()
    Toggle("8D audio", isOn: $s.state.orbit)
    if s.state.orbit {
      knob("Orbit time", $s.state.period, 5...50, "s")
      knob("Depth", $s.state.depth, 0...1, "")
    }
    Button("Reset sound") {
      s.state.bass = 0
      s.state.middle = 0
      s.state.treble = 0
      s.state.crossfade = 0
      s.state.depth = 0.72
      s.state.period = 25
      s.state.orbit = false
    }
  }
}
struct ArtworkView: View {
  @EnvironmentObject var s: Session
  @State private var item: PhotosPickerItem?
  @State private var source: UIImage?
  @State private var url = ""
  @State private var busy = false
  @State private var zoom = 1.0
  @State private var horizontal = 0.5
  @State private var vertical = 0.5
  func render(_ image: UIImage) -> UIImage {
    let size = CGFloat(512)
    let scale = size / min(image.size.width, image.size.height) * CGFloat(zoom)
    let w = image.size.width * scale
    let h = image.size.height * scale
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    return UIGraphicsImageRenderer(size: CGSize(width: size, height: size), format: format).image {
      ctx in
      UIColor.black.setFill()
      ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
      image.draw(
        in: CGRect(
          x: (size - w) * CGFloat(horizontal), y: (size - h) * CGFloat(vertical), width: w,
          height: h))
    }
  }
  func decode(_ data: Data?) throws {
    guard let data, data.count <= 10_485_760,
      let input = CGImageSourceCreateWithData(data as CFData, nil),
      let cg = CGImageSourceCreateThumbnailAtIndex(
        input, 0,
        [
          kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceCreateThumbnailWithTransform: true,
          kCGImageSourceThumbnailMaxPixelSize: 2048,
        ] as CFDictionary)
    else { throw Problem("Choose an image smaller than 10 MB.") }
    source = UIImage(cgImage: cg)
    zoom = 1
    horizontal = 0.5
    vertical = 0.5
  }
  var body: some View {
    Text("Default artwork").heading()
    Text("One image for every missing cover, including loading screens.").foregroundStyle(
      .secondary)
    Image(uiImage: source.map(render) ?? s.placeholder ?? UIImage()).resizable().scaledToFill()
      .frame(width: 212, height: 212).clipShape(RoundedRectangle(cornerRadius: 24)).frame(
        maxWidth: .infinity)
    if let source {
      Text("Zoom")
      Slider(value: $zoom, in: 1...3.5)
      Text("Horizontal")
      Slider(value: $horizontal)
      Text("Vertical")
      Slider(value: $vertical)
      Button("Save default") {
        guard let jpeg = render(source).jpegData(compressionQuality: 0.86) else { return }
        busy = true
        s.run {
          defer { busy = false }
          try await s.setDefault(jpeg)
        }
      }.buttonStyle(Primary()).disabled(busy)
      Button("Cancel") {
        self.source = nil
        item = nil
      }
    } else {
      PhotosPicker(selection: $item, matching: .images) {
        Label("Upload image", systemImage: "photo")
      }.buttonStyle(Primary())
        .onChange(of: item) { _, chosen in
          if let chosen { s.run { try decode(try await chosen.loadTransferable(type: Data.self)) } }
        }
      TextField("Paste HTTPS image URL", text: $url).textInputAutocapitalization(.never)
        .keyboardType(.URL).field()
      Button("Preview link") {
        s.run {
          guard let address = URL(string: url), address.scheme == "https", address.user == nil,
            address.password == nil
          else { throw Problem("Use a direct HTTPS link.") }
          let (stream, response) = try await URLSession(configuration: .ephemeral).bytes(
            from: address)
          guard response.mimeType?.hasPrefix("image/") == true else {
            throw Problem("Use a direct image link.")
          }
          var data = Data()
          for try await byte in stream {
            if data.count >= 10_485_760 { throw Problem("Image too large.") }
            data.append(byte)
          }
          try decode(data)
        }
      }.disabled(url.isEmpty)
      if s.fallback != nil {
        Button("Reset to Aftervox default") { s.run { try await s.setDefault(nil) } }
      }
    }
  }
}
