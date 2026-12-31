import AVFoundation
import Combine
import MediaPlayer
import SwiftUI

enum Page: String, Identifiable {
  case player, settings, profile, artists, playlist, queue, lyrics, stats, social, artwork, sound,
    jam, add, voice
  var id: String { rawValue }
}
@MainActor final class Session: ObservableObject {
  let api = API(), login = Login(), deck = Deck(), assistant = Assistant()
  @Published var state = CollectionState()
  @Published var user = ""
  @Published var name = ""
  @Published var age = 0
  @Published var starting = true
  @Published var authenticating = false
  @Published var tab = 0
  @Published var path = [Page]()
  @Published var notice = ""
  @Published var selected = ""
  @Published var query = ""
  @Published var lyric = ""
  @Published var sleepUntil: Date?
  @Published var results = [Song]()
  @Published var picks = [Song]()
  @Published var toAdd: Song?
  @Published var playing = false
  @Published var loading = false
  @Published var position = 0.0
  @Published var length = 0.0
  @Published var searching = false
  @Published var artworkChecked = false
  var artworkVersion = 0
  var placeholder: UIImage? {
    fallback ?? (artworkChecked || user.isEmpty ? UIImage(named: "Meadow") : nil)
  }
  @Published var fallback: UIImage?
  @Published var images = [String: UIImage]()
  @Published var friends = [JSON]()
  @Published var shared = [Mix]()
  @Published var invite = ""
  @Published var socialStatus = ""
  @Published var jamToken = ""
  @Published var host = false
  var jamVersion = 0, sequence = 0
  var jamPoll: Task<Void, Never>?, jamWrite: Task<Void, Never>?, syncTask: Task<Void, Never>?
  var savedQueue: ([Song], Int, Double)?
  var requested = Set<String>()
  var current: Song? { state.current }
  var library: [Song] {
    state.queue + state.recent + state.shelf.favorites + state.shelf.playlists.flatMap { $0.tracks }
  }
  var liked: Bool { state.shelf.favorites.contains { $0.id == current?.id } }
  var searchTask: Task<Void, Never>?, voiceTask: Task<Void, Never>?, playTask: Task<Void, Never>?,
    warm: Task<URL, Error>?
  var warmID = "", epoch = 0
  private var ticker: AnyCancellable?, observers = Set<AnyCancellable>(),
    messageTask: Task<Void, Never>?
  private var lastCheckpoint = Date(), lastTick = Date()
  var file: URL {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("Aftervox-" + user + ".json")
  }
  init() {
    for item
      in (try? FileManager.default.contentsOfDirectory(
        at: FileManager.default.temporaryDirectory, includingPropertiesForKeys: nil)) ?? []
    where item.lastPathComponent.hasPrefix("av-") { try? FileManager.default.removeItem(at: item) }
    try? AVAudioSession.sharedInstance().setCategory(.playback)
    assistant.handle = { [weak self] action in self?.command(action) }
    deck.ended = { [weak self] in if self?.loading == false { self?.advance(automatic: true) } }
    ticker = Timer.publish(every: 0.15, on: .main, in: .common).autoconnect().sink {
      [weak self] _ in self?.tick()
    }
    let bus = NotificationCenter.default
    bus.publisher(for: AVAudioSession.interruptionNotification).receive(on: RunLoop.main).sink {
      [weak self] note in
      if note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
        == AVAudioSession.InterruptionType.began.rawValue
      {
        self?.pause()
        self?.assistant.stop()
      }
    }.store(in: &observers)
    bus.publisher(for: AVAudioSession.routeChangeNotification).receive(on: RunLoop.main).sink {
      [weak self] note in
      if note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
        == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
      {
        self?.pause()
      }
    }.store(in: &observers)
    let commands = MPRemoteCommandCenter.shared()
    commands.playCommand.addTarget { [weak self] _ in
      Task { @MainActor in self?.resume() }
      return .success
    }
    commands.pauseCommand.addTarget { [weak self] _ in
      Task { @MainActor in self?.pause() }
      return .success
    }
    commands.nextTrackCommand.addTarget { [weak self] _ in
      Task { @MainActor in self?.advance() }
      return .success
    }
    commands.previousTrackCommand.addTarget { [weak self] _ in
      Task { @MainActor in self?.previous() }
      return .success
    }
    commands.changePlaybackPositionCommand.addTarget { [weak self] event in
      guard let event = event as? MPChangePlaybackPositionCommandEvent else {
        return .commandFailed
      }
      Task { @MainActor in self?.seek(event.positionTime) }
      return .success
    }
  }
  func message(_ text: String) {
    notice = text
    messageTask?.cancel()
    messageTask = Task {
      try? await Task.sleep(nanoseconds: 4_000_000_000)
      if !Task.isCancelled { notice = "" }
    }
  }
  func go(_ page: Page) { if path.last != page { path.append(page) } }
  func back() { if !path.isEmpty { path.removeLast() } }
  func run(_ job: @escaping @MainActor () async throws -> Void) {
    let ticket = epoch
    Task {
      do { try await job() } catch {
        if ticket == epoch && !Task.isCancelled { message(error.localizedDescription) }
      }
    }
  }
  func signIn(_ provider: String) {
    authenticating = true
    login.begin(provider) { [weak self] result in
      guard let self else { return }
      Task { @MainActor in
        defer { self.authenticating = false }
        do {
          _ = try await self.api.login(result.get())
          await self.start()
        } catch { self.message(error.localizedDescription) }
      }
    }
  }
  func start() async {
    defer { starting = false }
    guard let owner = await api.user else { return }
    do {
      let account = try await api.call("/api/account")
      guard account.object("user").text("id") == owner else {
        throw Problem("Please sign in again.")
      }
      user = owner
      if let data = try? Data(contentsOf: file),
        let local = try? JSONDecoder().decode(CollectionState.self, from: data)
      {
        state = local
      }
      name = account.object("profile").text("display_name")
      age = Int(account.object("profile").number("age_at_signup"))
      position = state.seconds
      length = current?.duration ?? 0
      fallback = UIImage(contentsOfFile: file.appendingPathExtension("jpg").path)
      if name.isEmpty { path = [.profile] } else if !state.onboarded { path = [.artists] }
      refresh()
      sync()
      listen()
      if let current { Task { await resolve(current) } }
    } catch { message(error.localizedDescription) }
  }
  func refresh() {
    let version = artworkVersion
    let ticket = epoch
    Task {
      if let row = try? await api.call("/api/music/covers?scope=default"), ticket == epoch,
        version == artworkVersion
      {
        applyDefault(row)
      }
    }
    Task {
      let artists = state.artists
      do {
        let response = try await api.call(
          "/api/music/home",
          [
            "artists": artists, "query": artists.first ?? "",
            "heard": state.recent.prefix(30).map(\.row),
          ])
        if ticket == epoch && state.artists == artists { picks = response.songs }
      } catch { if ticket == epoch && picks.isEmpty { message(error.localizedDescription) } }
    }
  }
  func persist() {
    guard !user.isEmpty else { return }
    var copy = state
    if let savedQueue {
      copy.queue = savedQueue.0
      copy.index = savedQueue.1
      copy.seconds = savedQueue.2
    } else {
      copy.seconds = position
    }
    do {
      try FileManager.default.createDirectory(
        at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      try JSONEncoder().encode(copy).write(
        to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    } catch { message("Could not save changes on this device.") }
  }
  func logout() {
    persist()
    epoch += 1
    assistant.stop()
    deck.clear()
    [playTask, voiceTask, searchTask, jamPoll, jamWrite, syncTask].forEach { $0?.cancel() }
    cancelWarm()
    starting = true
    user = ""
    name = ""
    age = 0
    state = CollectionState()
    artworkChecked = false
    fallback = nil
    images = [:]
    requested = []
    results = []
    picks = []
    shared = []
    friends = []
    query = ""
    invite = ""
    jamToken = ""
    savedQueue = nil
    host = false
    path = []
    tab = 0
    position = 0
    length = 0
    loading = false
    playing = false
    sleepUntil = nil
    toAdd = nil
    lyric = ""
    socialStatus = ""
    searching = false
    MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    Task {
      await api.logout()
      starting = false
    }
  }
  func listen() {
    if state.voice && !user.isEmpty {
      Task { await assistant.start(state.speechLocale) }
    } else {
      assistant.stop()
    }
  }
  func command(_ action: Voice) {
    voiceTask?.cancel()
    switch action {
    case .wake, .ignore: break
    case .unclear: message("Please repeat the command after Aftervox.")
    case .resume:
      if current == nil {
        message("Which song? Say Aftervox play followed by its title.")
      } else {
        resume()
      }
    case .stop: pause()
    case .skip: advance()
    case .previous: previous()
    case .title(let title):
      guard jamToken.isEmpty else {
        message("Leave the Jam to play a different song.")
        return
      }
      voiceTask = Task {
        do {
          var hits = Voice.matches(title, in: library)
          if hits.isEmpty {
            let row = try await api.call("/api/music/load", ["query": title])
            hits = Voice.matches(title, in: row.songs)
          }
          try Task.checkCancellation()
          guard hits.count == 1 else {
            message("Heard “" + title + "”. Say the exact title and artist.")
            return
          }
          play(hits)
        } catch { if !Task.isCancelled { message(error.localizedDescription) } }
      }
    }
  }
  func search(_ raw: String) {
    searchTask?.cancel()
    let term = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    var seen = Set<String>()
    results = library.filter {
      ($0.title + " " + $0.artist).localizedCaseInsensitiveContains(term)
        && seen.insert($0.id).inserted
    }
    searching = !term.isEmpty
    guard !term.isEmpty else {
      results = []
      return
    }
    searchTask = Task {
      defer { if !Task.isCancelled { searching = false } }
      do {
        try await Task.sleep(nanoseconds: 350_000_000)
        let data = try await api.call("/api/music/load", ["query": term])
        try Task.checkCancellation()
        results += data.songs.filter { seen.insert($0.id).inserted }
      } catch { if !Task.isCancelled { message(error.localizedDescription) } }
    }
  }
  func metadata() {
    guard let song = current else {
      MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
      return
    }
    var now: [String: Any] = [
      MPMediaItemPropertyTitle: song.title, MPMediaItemPropertyArtist: song.artist,
      MPMediaItemPropertyPlaybackDuration: length,
      MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
      MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0,
    ]
    if let image = images[song.id] ?? placeholder {
      now[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }
    MPNowPlayingInfoCenter.default().nowPlayingInfo = now
  }
  func tick() {
    let now = Date()
    let delta = now.timeIntervalSince(lastTick)
    lastTick = now
    if let until = sleepUntil, until <= now {
      sleepUntil = nil
      pause()
    }
    guard playing, deck.loaded, !loading else { return }
    state.listened += max(0, min(delta, 1))
    position = deck.position
    deck.settings(state)
    if now.timeIntervalSince(lastCheckpoint) > 8 {
      persist()
      lastCheckpoint = now
    }
    let left = length - position
    if left > 0 && left <= state.crossfade && state.repeatMode != "one"
      && state.queue.indices.contains(state.index + 1) && jamToken.isEmpty && !state.shuffle
      && warmID == state.queue[state.index + 1].id
    {
      load(state.index + 1, fade: left)
    }
  }
  func play(_ songs: [Song], _ index: Int = 0, at: Double = 0) {
    guard songs.indices.contains(index) else { return }
    guard jamToken.isEmpty else {
      message("Leave your Jam to replace playback.")
      return
    }
    let start = max(0, index - 99)
    state.queue = Array(songs.dropFirst(start).prefix(100))
    load(index - start, at: at)
  }
  func pause() {
    if !jamToken.isEmpty && host && playing { jam("pause") }
    pauseLocal()
  }
  func pauseLocal() {
    playTask?.cancel()
    if loading { deck.clear() }
    loading = false
    deck.pause()
    playing = false
    metadata()
    persist()
  }
  func resume() {
    if !jamToken.isEmpty {
      jam("play")
      return
    }
    guard current != nil else {
      message("Choose a song first.")
      return
    }
    if !deck.loaded {
      load(state.index, at: position)
      return
    }
    do {
      try deck.resume()
      playing = true
      metadata()
    } catch { message(error.localizedDescription) }
  }
  func previous() {
    if !jamToken.isEmpty {
      jam("previous")
      return
    }
    guard current != nil else {
      message("No previous song.")
      return
    }
    if state.index > 0 { load(state.index - 1) } else { seek(0) }
  }
  func advance(automatic: Bool = false) {
    if !jamToken.isEmpty {
      if !automatic || host { jam(automatic ? "ended" : "next", ["sequence": sequence]) }
      return
    }
    guard let song = current else {
      message("No queue yet.")
      return
    }
    if automatic && state.repeatMode == "one" {
      load(state.index)
      return
    }
    if state.shuffle && state.queue.count > 1 {
      load((state.index + Int.random(in: 1..<state.queue.count)) % state.queue.count)
      return
    }
    if state.index + 1 < state.queue.count {
      load(state.index + 1)
      return
    }
    if state.repeatMode == "all" {
      load(0)
      return
    }
    if automatic {
      deck.clear()
      position = 0
      playing = false
      metadata()
    }
    guard state.autoplay else {
      message("End of queue.")
      return
    }
    playTask?.cancel()
    playTask = Task {
      do {
        let response = try await api.call(
          "/api/music/recommend",
          [
            "seed": song.row, "exclude": state.queue.map(\.id),
            "heard": state.recent.prefix(30).map(\.row), "query": "",
          ])
        try Task.checkCancellation()
        let more = response.songs.filter { $0.id != song.id }
        guard !more.isEmpty else {
          message("No more recommendations.")
          return
        }
        let previous = Array(state.queue.suffix(50))
        play(previous + more, previous.count)
      } catch { if !Task.isCancelled { message(error.localizedDescription) } }
    }
  }
  func seek(_ seconds: Double) {
    if !jamToken.isEmpty {
      jam("seek", ["positionMs": Int(seconds * 1000)])
      return
    }
    guard !loading else { return }
    do {
      try deck.seek(seconds)
      position = seconds
      metadata()
      persist()
    } catch { message(error.localizedDescription) }
  }
  func cancelWarm() {
    if let warm {
      warm.cancel()
      Task { if let url = try? await warm.value { try? FileManager.default.removeItem(at: url) } }
    }
    warm = nil
    warmID = ""
  }
  func prepareNext() {
    cancelWarm()
    let i = state.index + 1
    guard state.queue.indices.contains(i), !state.shuffle, jamToken.isEmpty else { return }
    let next = state.queue[i]
    warmID = next.id
    warm = Task { try await api.audio(next) }
    Task { await resolve(next) }
  }
  func load(_ i: Int, at: Double = 0, fade: Double = 0, autostart: Bool = true) {
    guard state.queue.indices.contains(i) else { return }
    playTask?.cancel()
    if fade == 0 { deck.clear() }
    state.index = i
    let song = state.queue[i]
    let primed = warmID == song.id ? warm : nil
    if primed != nil {
      warm = nil
      warmID = ""
    } else {
      cancelWarm()
    }
    position = at
    length = song.duration
    loading = true
    playing = false
    metadata()
    Task { await resolve(song) }
    playTask = Task {
      defer { if !Task.isCancelled { loading = false } }
      do {
        let url: URL
        if let primed, let ready = try? await primed.value {
          url = ready
        } else {
          url = try await api.audio(song)
        }
        if Task.isCancelled {
          try? FileManager.default.removeItem(at: url)
          return
        }
        try deck.load(url, at: at, fade: fade, play: autostart)
        length = deck.duration
        playing = autostart
        state.recent.removeAll { $0.id == song.id }
        state.recent.insert(song, at: 0)
        state.recent = Array(state.recent.prefix(100))
        state.counts[song.artist, default: 0] += 1
        deck.settings(state)
        metadata()
        persist()
        prepareNext()
        if host && !jamToken.isEmpty { jam("ready", ["sequence": sequence, "duration": length]) }
      } catch {
        if !Task.isCancelled {
          deck.clear()
          playing = false
          message(error.localizedDescription)
        }
      }
    }
  }
}
