import SwiftUI
import UIKit

extension Session {
  func updateProfile(_ newName: String, _ years: Int) async throws {
    let ticket = epoch
    let row = try await api.call(
      "/api/account/profile", ["name": newName, "age": years, "referral": "prefer_not_to_say"])
    guard ticket == epoch else { return }
    name = row.object("profile").text("display_name")
    age = years
    back()
    if !state.onboarded { go(.artists) }
  }
  func resolve(_ t: Song) async {
    guard images[t.id] == nil, requested.insert(t.id).inserted else { return }
    let ticket = epoch
    defer { requested.remove(t.id) }
    var source = t.artwork
    if source.isEmpty
      || !["lh3.googleusercontent.com", "i.scdn.co", "image-cdn-ak.spotifycdn.com"].contains(
        URL(string: source)?.host ?? "")
    {
      guard let row = try? await api.call("/api/music/artwork/" + t.id, t.row) else { return }
      source = row.text("artwork")
    }
    guard !source.isEmpty else { return }
    var path = URLComponents(string: API.origin + "/api/mobile/image")!
    path.queryItems = [URLQueryItem(name: "src", value: source)]
    guard let url = path.url, let (bytes, _) = try? await URLSession.shared.data(from: url),
      let image = UIImage(data: bytes), abs(image.size.width - image.size.height) < 3,
      let thumb = await image.byPreparingThumbnail(ofSize: CGSize(width: 600, height: 600)),
      ticket == epoch
    else { return }
    if images.count >= 48, let first = images.keys.first(where: { $0 != current?.id }) {
      images.removeValue(forKey: first)
    }
    images[t.id] = thumb
    if current?.id == t.id { metadata() }
  }
  func applyDefault(_ row: JSON) {
    artworkVersion += 1
    artworkChecked = true
    let url = file.appendingPathExtension("jpg")
    if let data = Data(base64Encoded: row.text("image")), let image = UIImage(data: data) {
      fallback = image
      try? FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try? data.write(
        to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    } else {
      fallback = nil
      try? FileManager.default.removeItem(at: url)
    }
    metadata()
  }
  func setDefault(_ data: Data?) async throws {
    let ticket = epoch
    var payload: JSON = ["owner": user, "action": data == nil ? "reset" : "save"]
    if let data { payload["image"] = data.base64EncodedString() }
    let response = try await api.call("/api/music/covers?scope=default", payload)
    guard ticket == epoch else { return }
    applyDefault(response)
    back()
  }
  func like(_ song: Song) {
    if state.shelf.favorites.contains(where: { $0.id == song.id }) {
      state.shelf.favorites.removeAll { $0.id == song.id }
    } else if state.shelf.favorites.count < 100 {
      state.shelf.favorites.insert(song, at: 0)
    } else {
      message("Your synced likes list is full.")
      return
    }
    sync()
  }
  func sync() {
    persist()
    syncTask?.cancel()
    guard state.sync else { return }
    let owner = user
    let local = state.shelf
    let base = state.base
    syncTask = Task {
      do {
        try await Task.sleep(nanoseconds: 500_000_000)
        let row = try await api.call(
          "/api/music/library", ["owner": owner, "local": local.row, "base": base.row])
        try Task.checkCancellation()
        guard user == owner, row.text("owner") == owner, state.shelf == local, state.sync else {
          return
        }
        let merged = Shelf.parse(row.object("library"))
        state.shelf = merged
        state.base = merged
        persist()
      } catch { if !Task.isCancelled { message("Sync pending. " + error.localizedDescription) } }
    }
  }
  func add(_ song: Song, to id: String) {
    guard let i = state.shelf.playlists.firstIndex(where: { $0.id == id }) else { return }
    guard !state.shelf.playlists[i].tracks.contains(where: { $0.id == song.id }) else {
      message("Already in this playlist.")
      return
    }
    guard state.shelf.playlists[i].tracks.count < 100 else {
      message("This playlist is full.")
      return
    }
    state.shelf.playlists[i].tracks.append(song)
    state.shelf.playlists[i].updatedAt = ISO8601DateFormatter().string(from: Date())
    sync()
    message("Added to playlist")
  }
  func enqueue(_ song: Song) {
    if !jamToken.isEmpty {
      jam("queue", ["track": song.row])
      return
    }
    if current == nil {
      play([song])
      return
    }
    guard state.queue.count < 100 else {
      message("Queue full.")
      return
    }
    state.queue.insert(song, at: state.index + 1)
    persist()
    prepareNext()
    message("Playing next")
  }
  func social(_ action: String, _ extra: JSON = [:]) async throws {
    let ticket = epoch
    let item = current?.id
    var body = extra
    body["action"] = action
    let data = try await api.call("/api/music/social", body)
    guard ticket == epoch else { return }
    switch action {
    case "invite":
      invite = data.text("code")
      socialStatus = "Share privately. Expires in 15 minutes."
    case "send":
      if current?.id == item && jamToken.isEmpty { pause() }
      socialStatus = "Ready on your other device for 15 minutes."
    case "receive":
      let songs = data.songs
      guard let i = songs.firstIndex(where: { $0.id == data.text("current") }) else {
        throw Problem("Transfer could not be read.")
      }
      play(songs, i, at: data.number("position"))
      socialStatus = "Playback transferred"
    default:
      friends = data.rows("friends")
      let lists = try await api.call("/api/music/playlists")
      if ticket == epoch {
        shared = lists.rows("playlists").map(Mix.parse)
        socialStatus = action == "list" ? "" : "Updated"
      }
    }
  }
  func shareMix(_ mix: Mix, copy: Bool) async throws {
    var body: JSON = [
      "action": "save", "name": mix.name, "description": mix.description,
      "tracks": mix.tracks.map(\.row),
    ]
    if !copy {
      body["id"] = mix.id
      body["version"] = mix.version
    }
    _ = try await api.call("/api/music/playlists", body)
    try await social("list")
  }
  func enterJam(_ input: String?) async throws {
    let ticket = epoch
    var request: JSON
    var token = ""
    if let input {
      let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
      token =
        URLComponents(string: value)?.queryItems?.first(where: { $0.name == "jam" })?.value ?? value
      guard token.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil else {
        throw Problem("Paste the Jam link or code.")
      }
      request = ["action": "join", "token": token]
    } else {
      guard current != nil else { throw Problem("Choose a song first.") }
      let context: JSON = [
        "type": "playlist", "name": "Aftervox", "tracks": state.queue.map(\.row),
        "currentIndex": state.index, "id": NSNull(), "ownerId": user,
      ]
      request = [
        "action": "create",
        "args": [
          "context": context, "isPlaying": playing, "positionMs": Int(position * 1000),
          "duration": length, "ready": deck.loaded,
        ] as JSON,
      ]
    }
    let row = try await api.call("/api/music/jam", request)
    guard epoch == ticket, jamToken.isEmpty else { return }
    if token.isEmpty { token = row.text("token") }
    guard !token.isEmpty else { throw Problem("Could not join Jam.") }
    savedQueue = (state.queue, state.index, position)
    jamToken = token
    jamVersion = -1
    sequence = -1
    applyJam(row)
    let activeToken = token
    jamPoll = Task {
      while !Task.isCancelled && activeToken == jamToken {
        do {
          try await Task.sleep(nanoseconds: 2_200_000_000)
          let latest = try await api.call("/api/music/jam?token=" + activeToken)
          if !Task.isCancelled && activeToken == jamToken { applyJam(latest) }
        } catch { if !Task.isCancelled { socialStatus = error.localizedDescription } }
      }
    }
  }
  func jam(_ action: String, _ args: JSON = [:]) {
    let token = jamToken
    let previous = jamWrite
    guard !token.isEmpty else { return }
    jamWrite = Task {
      await previous?.value
      guard !Task.isCancelled && token == jamToken else { return }
      do {
        let row = try await api.call(
          "/api/music/jam", ["action": action, "token": token, "args": args, "version": jamVersion])
        if token == jamToken { applyJam(row) }
      } catch { if token == jamToken { message(error.localizedDescription) } }
    }
  }
  func applyJam(_ row: JSON) {
    if row["ended"] as? Bool == true {
      leaveJam()
      return
    }
    guard Int(row.number("version")) >= jamVersion else { return }
    let s = row.object("state")
    guard let now = Song(s.object("current")) else { return }
    host = row.text("ownerId") == user
    jamVersion = Int(row.number("version"))
    let playingNow = s["isPlaying"] as? Bool == true
    let elapsed =
      playingNow && (s["ready"] as? Bool == true)
      ? max(0, row.number("serverTime") - s.number("startedAt")) : 0
    let at = (s.number("positionMs") + elapsed) / 1000
    let context = s.object("context")
    let changed = sequence != Int(s.number("sequence")) || current?.id != now.id
    sequence = Int(s.number("sequence"))
    let manual = s.rows("manualQueue").compactMap { Song($0.object("track")) }
    state.queue =
      [now] + manual + Array(context.songs.dropFirst(Int(context.number("currentIndex")) + 1))
    state.index = 0
    if changed || (!deck.loaded && !loading) {
      load(0, at: at, autostart: playingNow)
    } else if !loading {
      if abs(position - at) > 1.6 {
        try? deck.seek(at)
        position = at
      }
      if playingNow && !playing {
        try? deck.resume()
        playing = deck.playing
      }
      if !playingNow && playing { pauseLocal() }
    }
  }
  func leaveJam() {
    let token = jamToken
    jamPoll?.cancel()
    jamWrite?.cancel()
    jamToken = ""
    host = false
    playTask?.cancel()
    deck.clear()
    loading = false
    playing = false
    if let saved = savedQueue {
      state.queue = saved.0
      state.index = saved.1
      position = saved.2
      length = current?.duration ?? 0
    }
    savedQueue = nil
    persist()
    metadata()
    Task { _ = try? await api.call("/api/music/jam", ["action": "leave", "token": token]) }
  }
}
