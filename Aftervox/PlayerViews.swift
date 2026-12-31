import SwiftUI

struct PlayButton: View {
  @EnvironmentObject var s: Session
  var large = false
  var body: some View {
    Button {
      if s.playing || s.loading { s.pause() } else { s.resume() }
    } label: {
      ZStack {
        Circle().fill(.white)
        if s.loading {
          ProgressView().tint(.black)
        } else {
          Image(systemName: s.playing ? "pause.fill" : "play.fill").font(large ? .title : .body)
            .foregroundStyle(.black)
        }
      }.frame(width: large ? 70 : 44, height: large ? 70 : 44)
    }.accessibilityLabel(s.playing ? "Pause" : "Play")
  }
}
struct SleepButton: View {
  @EnvironmentObject var s: Session
  var body: some View {
    Menu {
      ForEach([15, 30, 45, 60, 90], id: \.self) { minutes in
        Button("\(minutes) minutes") {
          s.sleepUntil = Date().addingTimeInterval(Double(minutes * 60))
        }
      }
      Button("Off") { s.sleepUntil = nil }
    } label: {
      Label(
        s.sleepUntil?.formatted(date: .omitted, time: .shortened) ?? "Sleep", systemImage: "moon")
    }
  }
}
struct PlayerView: View {
  @EnvironmentObject var s: Session
  @State private var dragging = false
  @State private var seek = 0.0
  var body: some View {
    if let t = s.current {
      HStack {
        Text("NOW PLAYING").font(.caption.bold()).tracking(2)
        Spacer()
        Glyph("list.bullet", "Your queue") { s.go(.queue) }
      }
      Cover(song: t, radius: 28).shadow(color: .black.opacity(0.3), radius: 18, y: 12)
        .gesture(
          DragGesture(minimumDistance: 40).onEnded { g in
            if abs(g.translation.width) > abs(g.translation.height) {
              if g.translation.width < 0 { s.advance() } else { s.previous() }
            } else if g.translation.height > 80 {
              s.back()
            }
          })
      HStack {
        VStack(alignment: .leading, spacing: 5) {
          Text(t.title).font(.title.bold()).lineLimit(2)
          Text(t.artist).foregroundStyle(.secondary)
        }
        Spacer()
        Glyph(s.liked ? "heart.fill" : "heart", "Like") { s.like(t) }.symbolEffect(
          .bounce, value: s.liked)
      }
      VStack {
        Slider(
          value: Binding(
            get: { min(max(1, s.length), dragging ? seek : s.position) }, set: { seek = $0 }),
          in: 0...max(1, s.length),
          onEditingChanged: { active in
            if active { seek = s.position } else { s.seek(seek) }
            dragging = active
          }
        ).disabled(s.loading || s.length <= 0)
        HStack {
          Text(clock(dragging ? seek : s.position))
          Spacer()
          Text(clock(s.length))
        }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
      }
      HStack {
        Glyph("shuffle", "Shuffle") {
          s.state.shuffle.toggle()
          s.prepareNext()
        }.opacity(s.state.shuffle ? 1 : 0.5).disabled(!s.jamToken.isEmpty)
        Spacer()
        Glyph("backward.fill", "Previous") { s.previous() }
        Spacer()
        PlayButton(large: true)
        Spacer()
        Glyph("forward.fill", "Next") { s.advance() }
        Spacer()
        Glyph(s.state.repeatMode == "one" ? "repeat.1" : "repeat", "Repeat") {
          s.state.repeatMode =
            s.state.repeatMode == "off" ? "all" : s.state.repeatMode == "all" ? "one" : "off"
        }.opacity(s.state.repeatMode == "off" ? 0.5 : 1).disabled(!s.jamToken.isEmpty)
      }
      HStack {
        Button {
          s.go(.lyrics)
        } label: {
          Label("Lyrics", systemImage: "quote.bubble")
        }
        Spacer()
        SleepButton()
        Spacer()
        Menu {
          Button("Add to playlist") {
            s.toAdd = t
            s.go(.add)
          }
          Button("Sound controls") { s.go(.sound) }
          Button("Jam") { s.go(.jam) }
        } label: {
          Image(systemName: "ellipsis").frame(width: 40, height: 30)
        }
      }.font(.subheadline).glass()
      Toggle("Autoplay", isOn: $s.state.autoplay)
      Toggle("8D audio", isOn: $s.state.orbit).onChange(of: s.state.orbit) { _, _ in
        s.deck.settings(s.state)
      }
    }
  }
}
struct QueueView: View {
  @EnvironmentObject var s: Session
  var body: some View {
    Text("Your queue").heading()
    ForEach(Array(s.state.queue.enumerated()), id: \.offset) { i, t in
      HStack {
        Button {
          s.load(i)
        } label: {
          Cover(song: t).frame(width: 48)
          TrackText(song: t)
        }.disabled(!s.jamToken.isEmpty)
        Spacer()
        if i == s.state.index {
          Image(systemName: "waveform")
        } else if s.jamToken.isEmpty {
          Menu {
            Button("Move up") { move(i, -1) }.disabled(i == 0)
            Button("Move down") { move(i, 1) }.disabled(i == s.state.queue.count - 1)
            Button("Remove", role: .destructive) {
              s.state.remove(i)
              s.prepareNext()
            }
          } label: {
            Image(systemName: "ellipsis").padding(12)
          }
        }
      }
    }
    if !s.state.queue.isEmpty && s.jamToken.isEmpty {
      Button("Clear queue", role: .destructive) {
        s.pause()
        s.cancelWarm()
        s.deck.clear()
        s.state.queue = []
        s.state.index = 0
        s.position = 0
        s.path = []
        s.persist()
        s.metadata()
      }
    }
  }
  func move(_ i: Int, _ by: Int) {
    let n = i + by
    guard s.state.queue.indices.contains(n) else { return }
    s.state.queue.swapAt(i, n)
    if s.state.index == i { s.state.index = n } else if s.state.index == n { s.state.index = i }
    s.prepareNext()
  }
}
struct LibraryView: View {
  @EnvironmentObject var s: Session
  @State private var create = false
  var body: some View {
    HStack {
      Text("Library").heading()
      Glyph("plus", "New playlist") { create = true }
    }
    Button {
      s.selected = "liked"
      s.go(.playlist)
    } label: {
      Label("Liked songs  ·  \(s.state.shelf.favorites.count)", systemImage: "heart.fill").frame(
        maxWidth: .infinity, alignment: .leading
      ).glass()
    }
    HStack {
      Button {
        s.go(.queue)
      } label: {
        Label("Queue", systemImage: "list.bullet")
      }
      Spacer()
      Button {
        s.go(.jam)
      } label: {
        Label("Jam", systemImage: "waveform")
      }
      Spacer()
      Button {
        s.go(.social)
      } label: {
        Label("Shared", systemImage: "person.2")
      }
    }.glass()
    Text("Your playlists").heading()
    ForEach(s.state.shelf.playlists) { mix in
      Button {
        s.selected = mix.id
        s.go(.playlist)
      } label: {
        HStack {
          Cover(song: mix.tracks.first).frame(width: 56)
          Text(mix.name)
          Spacer()
          Text("\(mix.tracks.count)").foregroundStyle(.secondary)
          Image(systemName: "chevron.right")
        }
      }
    }
    Button("Create playlist") { create = true }.buttonStyle(Primary()).sheet(isPresented: $create) {
      MixForm()
    }
    Text("Recently played").heading()
    TrackList(songs: s.state.recent)
  }
}
struct MixForm: View {
  @EnvironmentObject var s: Session
  @Environment(\.dismiss) var dismiss
  var existing: Mix?
  var initial: Song?
  @State var name = ""
  @State var details = ""
  var body: some View {
    VStack(spacing: 18) {
      Text(existing == nil ? "Create playlist" : "Edit playlist").heading()
      TextField("Name", text: $name).field()
      TextField("Description", text: $details, axis: .vertical).field()
      Button("Save") {
        var mix = existing ?? Mix(name: name)
        mix.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        mix.description = details
        mix.updatedAt = ISO8601DateFormatter().string(from: Date())
        if let i = s.state.shelf.playlists.firstIndex(where: { $0.id == mix.id }) {
          s.state.shelf.playlists[i] = mix
        } else {
          if let initial { mix.tracks = [initial] }
          s.state.shelf.playlists.insert(mix, at: 0)
        }
        s.sync()
        dismiss()
      }.buttonStyle(Primary()).disabled(
        name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || name.count > 160
          || details.count > 500 || (existing == nil && s.state.shelf.playlists.count >= 25))
    }.padding(24).presentationDetents([.medium, .large]).presentationBackground(.ultraThinMaterial)
      .onAppear {
        name = existing?.name ?? ""
        details = existing?.description ?? ""
      }
  }
}
struct AddView: View {
  @EnvironmentObject var s: Session
  @State var create = false
  var body: some View {
    Text("Add to playlist").heading()
    if let t = s.toAdd {
      TrackText(song: t)
      Button("New playlist") { create = true }.buttonStyle(Primary()).sheet(isPresented: $create) {
        MixForm(initial: t)
      }
      ForEach(s.state.shelf.playlists) { list in
        Button(list.name) {
          s.add(t, to: list.id)
          s.back()
        }.field()
      }
    }
  }
}
struct PlaylistView: View {
  @EnvironmentObject var s: Session
  @State var edit = false
  @State var confirm = false
  var mix: Mix? { s.state.shelf.playlists.first { $0.id == s.selected } }
  var songs: [Song] { s.selected == "liked" ? s.state.shelf.favorites : mix?.tracks ?? [] }
  var body: some View {
    HStack {
      Cover(song: songs.first, radius: 20).frame(width: 100)
      VStack(alignment: .leading) {
        Text(mix?.name ?? "Liked songs").font(.title.bold())
        Text(mix?.description ?? "\(songs.count) songs").foregroundStyle(.secondary)
      }
    }
    HStack {
      Button("Play") { s.play(songs) }.buttonStyle(Primary()).disabled(songs.isEmpty)
      if let mix {
        Menu {
          Button("Edit details") { edit = true }
          Button("Create shared copy") {
            s.run {
              try await s.shareMix(mix, copy: true)
              s.go(.social)
            }
          }
          Button("Delete playlist", role: .destructive) { confirm = true }
        } label: {
          Image(systemName: "ellipsis").frame(width: 44, height: 44)
        }
        .sheet(isPresented: $edit) { MixForm(existing: mix) }
        .confirmationDialog("Delete this playlist?", isPresented: $confirm) {
          Button("Delete", role: .destructive) {
            s.state.shelf.playlists.removeAll { $0.id == mix.id }
            s.sync()
            s.back()
          }
        }
      }
    }
    TrackList(
      songs: songs,
      remove: { i in
        if s.selected == "liked" {
          s.like(songs[i])
        } else if let j = s.state.shelf.playlists.firstIndex(where: { $0.id == s.selected }) {
          s.state.shelf.playlists[j].tracks.remove(at: i)
          s.state.shelf.playlists[j].updatedAt = ISO8601DateFormatter().string(from: Date())
          s.sync()
        }
      })
  }
}
