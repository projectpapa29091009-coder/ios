import SwiftUI

struct SocialView: View {
  @EnvironmentObject var s: Session
  @State private var nickname = ""
  @State private var code = ""
  @State private var busy = false
  private func request(_ action: String, _ args: JSON = [:]) {
    busy = true
    s.run {
      defer { busy = false }
      try await s.social(action, args)
      if action == "accept" { code = "" }
    }
  }
  var body: some View {
    Text("Friends & Connect").heading()
    if !s.socialStatus.isEmpty { Text(s.socialStatus).font(.footnote) }
    VStack(alignment: .leading, spacing: 16) {
      VStack(alignment: .leading, spacing: 15) {
        Text("Aftervox Connect").font(.headline)
        Text("Send your queue to another device using this account. Continue within 15 minutes.")
          .font(.footnote).foregroundStyle(.secondary)
        Button("Send playback") {
          if let track = s.current {
            request(
              "send",
              ["tracks": s.state.queue.map(\.row), "current": track.id, "position": s.position])
          }
        }.disabled(s.current == nil)
        Button("Continue here") { request("receive") }
      }.glass().disabled(!s.jamToken.isEmpty)
      Text("Friends").heading()
      TextField("Nickname", text: $nickname).field()
      Button("Create private code") { request("invite", ["name": nickname]) }.buttonStyle(Primary())
        .disabled(nickname.isEmpty || nickname.count > 32)
      if !s.invite.isEmpty {
        Text(s.invite).textSelection(.enabled).font(.footnote.monospaced())
        ShareLink(item: s.invite) { Label("Share code", systemImage: "square.and.arrow.up") }
      }
      TextField("Paste a friend code", text: $code).autocorrectionDisabled()
        .textInputAutocapitalization(.never).field()
      HStack {
        Button("Add friend") {
          request(
            "accept",
            ["name": nickname, "code": code.trimmingCharacters(in: .whitespacesAndNewlines)])
        }.disabled(code.isEmpty || nickname.isEmpty)
        Spacer()
        Button("Refresh") { request("list") }
      }
      ForEach(s.friends.indices, id: \.self) { i in
        let person = s.friends[i]
        HStack {
          Text(person.text("name"))
          Spacer()
          Menu {
            Button("Remove friend and shared access", role: .destructive) {
              request("remove", ["peer": person.text("id")])
            }
          } label: {
            Image(systemName: "ellipsis").padding(10)
          }
        }.field()
      }
      Text("Shared playlists").heading()
      Menu("Create a shared copy") {
        ForEach(s.state.shelf.playlists) { mix in
          Button(mix.name) { s.run { try await s.shareMix(mix, copy: true) } }
        }
      }.disabled(s.state.shelf.playlists.isEmpty)
      ForEach(s.shared) { mix in
        DisclosureGroup(mix.name) {
          VStack(alignment: .leading, spacing: 12) {
            Button("Play shared mix") { s.play(mix.tracks) }.disabled(mix.tracks.isEmpty)
            if mix.owner == s.user {
              Menu("Share with a friend") {
                ForEach(s.friends.indices, id: \.self) { i in
                  let f = s.friends[i]
                  Button(f.text("name")) { request("share", ["id": mix.id, "peer": f.text("id")]) }
                }
              }
            }
            if let song = s.current, !mix.tracks.contains(where: { $0.id == song.id }) {
              Button("Add current song") {
                var next = mix
                next.tracks.append(song)
                s.run { try await s.shareMix(next, copy: false) }
              }
            }
            TrackList(
              songs: mix.tracks,
              remove: { i in
                var next = mix
                next.tracks.remove(at: i)
                s.run { try await s.shareMix(next, copy: false) }
              })
          }.padding(.top, 14)
        }.glass()
      }
    }.disabled(busy)
      .task {
        nickname = s.name
        request("list")
      }
  }
}
struct JamView: View {
  @EnvironmentObject var s: Session
  @State private var link = ""
  @State private var busy = false
  var body: some View {
    Text("Listening Jam").heading()
    if s.jamToken.isEmpty {
      Button("Start a Jam") {
        busy = true
        s.run {
          defer { busy = false }
          try await s.enterJam(nil)
        }
      }.buttonStyle(Primary()).disabled(busy || s.current == nil)
      TextField("Jam link or code", text: $link).textInputAutocapitalization(.never)
        .autocorrectionDisabled().field()
      Button("Join Jam") {
        busy = true
        s.run {
          defer { busy = false }
          try await s.enterJam(link)
        }
      }.disabled(busy || link.isEmpty)
    } else {
      Text(s.host ? "You’re hosting" : "Connected to Jam")
      ShareLink(item: URL(string: API.origin + "/?jam=" + s.jamToken)!) {
        Label("Share Jam", systemImage: "link")
      }
      if let track = s.current {
        Cover(song: track).frame(width: 150)
        TrackText(song: track)
        Button("Open player") { s.go(.player) }
      }
      Button("Leave Jam", role: .destructive) { s.leaveJam() }
    }
  }
}
