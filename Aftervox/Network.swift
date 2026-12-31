import AuthenticationServices
import CryptoKit
import Foundation
import Security
import UIKit

struct Credentials: Codable {
  let access, refresh, user: String
  let expires: Date
  init(_ json: JSON, previous: String? = nil) throws {
    access = json.text("access_token")
    refresh = json.text("refresh_token")
    let id = json.object("user").text("id")
    user = id.isEmpty ? (previous ?? "") : id
    expires = Date().addingTimeInterval(json.number("expires_in"))
    guard !user.isEmpty, !access.isEmpty, !refresh.isEmpty, previous == nil || previous == user
    else { throw Problem("Sign in again.") }
  }
}
enum Vault {
  static let key: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "app.aftervox.ios",
    kSecAttrAccount as String: "session",
  ]
  static func read() -> Credentials? {
    var q = key
    q[kSecReturnData as String] = true
    var value: CFTypeRef?
    guard SecItemCopyMatching(q as CFDictionary, &value) == errSecSuccess, let data = value as? Data
    else { return nil }
    return try? JSONDecoder().decode(Credentials.self, from: data)
  }
  static func store(_ token: Credentials) throws {
    let data = try JSONEncoder().encode(token)
    let attrs: [String: Any] = [
      kSecValueData as String: data,
      kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
    ]
    let result = SecItemUpdate(key as CFDictionary, attrs as CFDictionary)
    if result == errSecItemNotFound {
      guard SecItemAdd(key.merging(attrs) { _, v in v } as CFDictionary, nil) == errSecSuccess
      else { throw Problem("Could not save sign-in.") }
    } else if result != errSecSuccess {
      throw Problem("Could not update sign-in.")
    }
  }
  static func clear() { SecItemDelete(key as CFDictionary) }
}
extension Data {
  var urlEncoded: String {
    base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(
      of: "/", with: "_"
    ).replacingOccurrences(of: "=", with: "")
  }
}
@MainActor final class Login: NSObject, ASWebAuthenticationPresentationContextProviding {
  var session: ASWebAuthenticationSession?
  func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
    UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
      ?? UIWindow()
  }
  func begin(_ provider: String, complete: @escaping (Result<JSON, Error>) -> Void) {
    guard session == nil else { return }
    var bytes = [UInt8](repeating: 0, count: 48)
    guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
      complete(.failure(Problem("Cannot start sign-in.")))
      return
    }
    let verifier = Data(bytes).urlEncoded
    let nonce = UUID().uuidString
    let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).urlEncoded
    var parts = URLComponents(string: API.origin + "/api/mobile/auth/authorize")!
    parts.queryItems = [
      "provider": provider, "redirect_to": "aftervox://auth/callback?flow=" + nonce,
      "code_challenge": challenge, "code_challenge_method": "s256",
    ].map { URLQueryItem(name: $0.key, value: $0.value) }
    let flow = ASWebAuthenticationSession(url: parts.url!, callbackURLScheme: "aftervox") {
      [weak self] url, error in
      Task { @MainActor in
        self?.session = nil
        guard let url, url.scheme == "aftervox", url.host == "auth", url.path == "/callback",
          let args = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
          args.first(where: { $0.name == "flow" })?.value == nonce,
          let code = args.first(where: { $0.name == "code" })?.value
        else {
          complete(.failure(error ?? Problem("Could not verify sign-in.")))
          return
        }
        complete(.success(["auth_code": code, "code_verifier": verifier]))
      }
    }
    session = flow
    flow.presentationContextProvider = self
    if !flow.start() {
      session = nil
      complete(.failure(Problem("Unable to start sign-in.")))
    }
  }
}
actor API {
  static let origin = "https://aftervox.ja3.lol"
  private var token = Vault.read()
  private let session = URLSession(configuration: .ephemeral)
  private var refreshing: Task<Credentials, Error>?
  var user: String? { token?.user }
  private func request(_ path: String, _ body: JSON?, _ access: String?) throws -> URLRequest {
    guard path.hasPrefix("/api/"), let url = URL(string: Self.origin + path),
      url.host == "aftervox.ja3.lol"
    else { throw Problem("Invalid Aftervox URL.") }
    var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 35)
    if let access { r.setValue("Bearer " + access, forHTTPHeaderField: "Authorization") }
    if let body {
      r.httpMethod = "POST"
      r.httpBody = try JSONSerialization.data(withJSONObject: body)
      r.setValue("application/json", forHTTPHeaderField: "Content-Type")
    }
    return r
  }
  func login(_ body: JSON) async throws -> String {
    let data = try await send("/api/mobile/auth/token?grant_type=pkce", body, nil)
    let creds = try Credentials(data)
    try Vault.store(creds)
    token = creds
    return creds.user
  }
  func logout() async {
    let old = token
    token = nil
    refreshing?.cancel()
    refreshing = nil
    Vault.clear()
    if let old { _ = try? await send("/api/mobile/auth/logout", [:], old.access) }
  }
  private func valid(_ expired: String? = nil) async throws -> Credentials {
    guard let current = token else { throw Problem("Please sign in.") }
    if current.expires.timeIntervalSinceNow > 90 && current.access != expired { return current }
    if let refreshing { return try await refreshing.value }
    let work = Task<Credentials, Error> {
      let raw = try await send(
        "/api/mobile/auth/token?grant_type=refresh_token", ["refresh_token": current.refresh], nil)
      try Task.checkCancellation()
      let next = try Credentials(raw, previous: current.user)
      try Vault.store(next)
      token = next
      return next
    }
    refreshing = work
    defer { refreshing = nil }
    return try await work.value
  }
  private func send(_ path: String, _ body: JSON?, _ access: String?) async throws -> JSON {
    let (data, response) = try await session.data(for: request(path, body, access))
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    if status == 401, access != nil { throw URLError(.userAuthenticationRequired) }
    let json = (try? JSONSerialization.jsonObject(with: data)) as? JSON ?? [:]
    guard (200...299).contains(status) else {
      throw Problem(json["error"] as? String ?? "Aftervox is unavailable (\(status)).")
    }
    return json
  }
  func call(_ path: String, _ body: JSON? = nil) async throws -> JSON {
    let creds = try await valid()
    do { return try await send(path, body, creds.access) } catch let e as URLError
      where e.code == .userAuthenticationRequired
    {
      return try await send(path, body, try await valid(creds.access).access)
    }
  }
  func audio(_ song: Song) async throws -> URL {
    var creds = try await valid()
    for attempt in 0...1 {
      let (file, response) = try await session.download(
        for: request(song.stream, nil, creds.access))
      guard let http = response as? HTTPURLResponse else { break }
      if http.statusCode == 401 && attempt == 0 {
        creds = try await valid(creds.access)
        continue
      }
      guard (200...299).contains(http.statusCode) else {
        throw Problem("This track is unavailable. Try another song.")
      }
      let ext: String
      switch http.mimeType {
      case "audio/mp4", "audio/x-m4a", "audio/m4a": ext = "m4a"
      case "audio/mpeg", "audio/mp3": ext = "mp3"
      default: throw Problem("This stream needs an AAC or MP3 version on the music server.")
      }
      try Task.checkCancellation()
      let dest = FileManager.default.temporaryDirectory.appendingPathComponent(
        "av-" + UUID().uuidString + "." + ext)
      try FileManager.default.moveItem(at: file, to: dest)
      return dest
    }
    throw Problem("Unable to start audio.")
  }
}
