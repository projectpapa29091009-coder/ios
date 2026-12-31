import Foundation

typealias JSON = [String: Any]
struct Problem: LocalizedError {
  let message: String
  init(_ message: String) { self.message = message }
  var errorDescription: String? { message }
}
extension Dictionary where Key == String, Value == Any {
  func text(_ key: String) -> String { self[key] as? String ?? "" }
  func number(_ key: String) -> Double { (self[key] as? NSNumber)?.doubleValue ?? 0 }
  func object(_ key: String) -> JSON { self[key] as? JSON ?? [:] }
  func rows(_ key: String) -> [JSON] { self[key] as? [JSON] ?? [] }
  var songs: [Song] { rows("tracks").compactMap(Song.init) }
}
struct Song: Identifiable, Codable, Hashable {
  let id, title, artist: String
  let duration: Double
  let artwork, album: String
  init?(_ row: JSON) {
    id = row.text("id")
    title = row.text("title")
    artist = row.text("artist")
    duration = row.number("duration")
    artwork = row.text("artwork")
    album = row.text("album")
    guard id.range(of: "^([a-zA-Z0-9_-]{11}|[a-zA-Z0-9]{22})$", options: .regularExpression) != nil,
      !title.isEmpty, !artist.isEmpty, (0...1200).contains(duration)
    else { return nil }
  }
  var row: JSON {
    var item: JSON = [
      "id": id, "title": title, "artist": artist, "duration": duration, "album": album,
    ]
    if !artwork.isEmpty { item["artwork"] = artwork }
    if id.count == 22 { item["source"] = "spotify" }
    return item
  }
  var stream: String {
    var path = URLComponents()
    path.path = "/api/music/stream/" + id
    path.queryItems = [
      URLQueryItem(name: "audio", value: "aac"), URLQueryItem(name: "title", value: title),
      URLQueryItem(name: "artist", value: artist),
      URLQueryItem(name: "duration", value: String(Int(duration))),
    ]
    return path.string!.replacingOccurrences(of: "+", with: "%2B")
  }
}
struct Mix: Identifiable, Codable, Equatable {
  var id = UUID().uuidString
  var name: String
  var description = ""
  var tracks = [Song]()
  var updatedAt = ISO8601DateFormatter().string(from: Date())
  var version: Int?
  var owner: String?
  var row: JSON {
    [
      "id": id, "name": name, "description": description, "tracks": tracks.map(\.row),
      "updatedAt": updatedAt,
    ]
  }
  static func parse(_ x: JSON) -> Mix {
    Mix(
      id: x.text("id"), name: x.text("name"), description: x.text("description"), tracks: x.songs,
      updatedAt: x.text("updatedAt"), version: x["version"] as? Int, owner: x["owner_id"] as? String
    )
  }
}
struct Shelf: Codable, Equatable {
  var favorites = [Song]()
  var playlists = [Mix]()
  var row: JSON { ["favorites": favorites.map(\.row), "playlists": playlists.map(\.row)] }
  static func parse(_ j: JSON) -> Shelf {
    Shelf(
      favorites: j.rows("favorites").compactMap(Song.init),
      playlists: j.rows("playlists").map(Mix.parse))
  }
}
struct CollectionState: Codable {
  var shelf = Shelf(), base = Shelf()
  var recent = [Song](), queue = [Song](), artists = [String]()
  var index = 0, seconds = 0.0, listened = 0.0
  var counts = [String: Int]()
  var autoplay = true, shuffle = false, orbit = false, sync = false, voice = false,
    onboarded = false
  var repeatMode = "off", speechLocale = "en-IN"
  var bass = 0.0, middle = 0.0, treble = 0.0, crossfade = 0.0, depth = 0.72, period = 25.0
  var current: Song? { queue.indices.contains(index) ? queue[index] : nil }
  mutating func remove(_ offset: Int) {
    guard queue.indices.contains(offset), offset != index else { return }
    queue.remove(at: offset)
    if offset < index { index -= 1 }
  }
}
func clock(_ seconds: Double) -> String {
  let t = seconds.isFinite ? Int(max(0, seconds)) : 0
  return String(format: "%d:%02d", t / 60, t % 60)
}
enum Voice: Equatable {
  case wake, resume, stop, skip, previous
  case title(String)
  case unclear, ignore
  static func clean(_ text: String) -> String {
    text.folding(
      options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_IN")
    )
    .replacingOccurrences(of: "[^\\p{L}\\p{M}\\p{N}]+", with: " ", options: .regularExpression)
    .trimmingCharacters(in: .whitespaces)
  }
  static func verified(_ text: String, confidence: [Float], armed: Bool = false) -> Voice {
    let action = parse(text, armed: armed)
    guard action != .ignore else { return .ignore }
    guard !confidence.isEmpty, confidence.allSatisfy({ (0.75...1).contains($0) }) else {
      return .ignore
    }
    return action
  }
  static func parse(_ raw: String, armed: Bool = false) -> Voice {
    var t = clean(raw)
    let wake = ["hey aftervox", "hey after vox", "aftervox", "after vox", "आफ्टरवॉक्स", "आफ्टर वॉक्स"]
    if let prefix = wake.first(where: { t == $0 || t.hasPrefix($0 + " ") }) {
      t = String(t.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
      if t.isEmpty { return .wake }
    } else if !armed {
      return .ignore
    }
    if t.hasPrefix("please ") { t = String(t.dropFirst(7)) }
    switch t {
    case "play", "play song", "play a song", "play the song", "play music", "resume",
      "continue", "continue playing", "कंटिन्यू", "प्ले सॉन्ग", "प्ले":
      return .resume
    case "stop", "pause", "stop music", "pause music", "stop song", "stop playing", "स्टॉप", "पॉज":
      return .stop
    case "next", "skip", "next song", "skip song", "skip track", "skip this song", "स्किप", "नेक्स्ट":
      return .skip
    case "previous", "previous song", "previous track", "go back", "प्रिवियस": return .previous
    default:
      let prefix = ["play ", "प्ले "].first(where: t.hasPrefix)
      guard let prefix else { return .unclear }
      let name = String(t.dropFirst(prefix.count))
      return name.isEmpty || name.count > 120 ? .unclear : .title(name)
    }
  }
  static func matches(_ query: String, in tracks: [Song]) -> [Song] {
    let q = clean(query)
    var ids = Set<String>()
    return tracks.filter { s in
      let title = clean(s.title)
      let artist = clean(s.artist)
      return !title.isEmpty && [title, title + " by " + artist, title + " " + artist].contains(q)
        && ids.insert(s.id).inserted
    }
  }
}
