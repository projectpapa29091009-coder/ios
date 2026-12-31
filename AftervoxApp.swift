import AVFoundation
import SwiftUI

extension Color {
  static let mintIce = Color(red: 0.80, green: 0.94, blue: 0.87)
}
extension View {
  func glass(_ radius: CGFloat = 22) -> some View {
    self.padding(16).background(
      .ultraThinMaterial, in: RoundedRectangle(cornerRadius: radius, style: .continuous)
    )
    .overlay(RoundedRectangle(cornerRadius: radius).stroke(.white.opacity(0.12)))
  }
  func field() -> some View {
    self.padding(14).background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 15))
  }
  func heading() -> some View {
    self.font(.title2.bold()).frame(maxWidth: .infinity, alignment: .leading)
  }
}
struct Glyph: View {
  let icon: String, label: String, action: () -> Void
  init(_ icon: String, _ label: String, _ action: @escaping () -> Void) {
    self.icon = icon
    self.label = label
    self.action = action
  }
  var body: some View {
    Button(action: action) {
      Image(systemName: icon).font(.system(size: 19, weight: .medium)).frame(width: 44, height: 44)
        .contentShape(Rectangle())
    }.accessibilityLabel(label)
  }
}
struct Primary: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.font(.headline).frame(maxWidth: .infinity).padding(.vertical, 15)
      .background(Color.white, in: Capsule()).foregroundStyle(.black).opacity(
        configuration.isPressed ? 0.7 : 1)
  }
}
struct Cover: View {
  @EnvironmentObject var s: Session
  let song: Song?
  var radius: CGFloat = 14
  var body: some View {
    Color.clear.aspectRatio(1, contentMode: .fit).overlay {
      Group {
        if let id = song?.id, let pic = s.images[id] {
          Image(uiImage: pic).resizable()
        } else if let pic = s.placeholder {
          Image(uiImage: pic).resizable()
        } else {
          Color.black.opacity(0.3)
        }
      }.scaledToFill().allowsHitTesting(false)
    }.clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
      .task(id: song?.id) { if let song { await s.resolve(song) } }
  }
}
struct Backdrop: View {
  @EnvironmentObject var s: Session
  var body: some View {
    GeometryReader { proxy in
      Cover(song: s.current, radius: 0).frame(width: max(proxy.size.width, proxy.size.height) * 1.2)
        .blur(radius: 62).frame(width: proxy.size.width, height: proxy.size.height)
        .overlay(
          LinearGradient(
            colors: [.black.opacity(0.51), .black.opacity(0.67), .black.opacity(0.90)],
            startPoint: .top, endPoint: .bottom))
    }.ignoresSafeArea().allowsHitTesting(false)
  }
}
@main struct AftervoxApp: App {
  @StateObject private var s = Session()
  @Environment(\.scenePhase) var phase
  var body: some Scene {
    WindowGroup {
      ZStack {
        Color.black.ignoresSafeArea()
        if s.starting {
          Image("Mark").resizable().scaledToFit().frame(width: 110)
        } else if s.user.isEmpty {
          LoginView()
        } else {
          NavigationStack(path: $s.path) {
            Dashboard().navigationDestination(for: Page.self) { page in Destination(page: page) }
          }
        }
        if !s.notice.isEmpty {
          VStack {
            Text(s.notice).font(.subheadline.weight(.medium)).glass().onTapGesture { s.notice = "" }
            Spacer()
          }.padding(.horizontal).transition(.opacity)
        }
      }.animation(.easeInOut(duration: 0.25), value: s.starting)
        .environmentObject(s).environmentObject(s.assistant).preferredColorScheme(.dark).tint(
          .white
        )
        .task { await s.start() }
        .onChange(of: phase) { _, newPhase in
          if newPhase == .active {
            if s.state.voice && !s.starting && !s.assistant.listening { s.listen() }
          } else {
            s.persist()
            if newPhase == .background || s.assistant.listening { s.assistant.stop() }
          }
        }
    }
  }
}
struct LoginView: View {
  @EnvironmentObject var s: Session
  var body: some View {
    ZStack {
      Backdrop()
      VStack(alignment: .leading, spacing: 18) {
        Image("Mark").resizable().scaledToFit().frame(width: 78, height: 78)
        Spacer()
        Text("Aftervox").font(.system(size: 48, weight: .bold)).tracking(-2)
        Text("Find your frequency.").font(.title3).foregroundStyle(.secondary)
        Spacer()
        ForEach(["Google", "Discord", "GitHub"], id: \.self) { provider in
          Button {
            s.signIn(provider.lowercased())
          } label: {
            Text("Continue with " + provider).font(.headline).frame(maxWidth: .infinity).padding()
              .foregroundStyle(provider == "Google" ? Color.black : Color.white)
              .background(
                provider == "Google" ? Color.white : Color.white.opacity(0.12), in: Capsule())
          }.disabled(s.authenticating)
        }
        if s.authenticating { ProgressView().frame(maxWidth: .infinity) }
      }.padding(28).frame(maxWidth: 540)
    }
  }
}
struct Destination: View {
  @EnvironmentObject var s: Session
  let page: Page
  @ViewBuilder var content: some View {
    switch page {
    case .player: PlayerView()
    case .queue: QueueView()
    case .settings: SettingsView()
    case .artists: ArtistsView()
    case .profile: ProfileView()
    case .artwork: ArtworkView()
    case .social: SocialView()
    case .jam: JamView()
    case .sound: SoundView()
    case .stats: StatsView()
    case .voice: VoiceView()
    case .playlist: PlaylistView()
    case .add: AddView()
    case .lyrics:
      Text("Lyrics").heading()
      Text(s.lyric).font(.title2.weight(.medium)).lineSpacing(10).textSelection(.enabled).frame(
        maxWidth: .infinity, alignment: .leading
      )
      .task(id: s.current?.id) {
        guard let id = s.current?.id else { return }
        s.lyric = "Loading…"
        do {
          let row = try await s.api.call("/api/music/lyrics/" + id)
          if !Task.isCancelled {
            s.lyric =
              row.text("lyrics").isEmpty
              ? "Lyrics unavailable" : row.text("lyrics") + "\n\n" + row.text("credit")
          }
        } catch { if !Task.isCancelled { s.lyric = "Lyrics unavailable" } }
      }
    }
  }
  var body: some View {
    ZStack {
      Backdrop()
      ScrollView {
        VStack(alignment: .leading, spacing: 18) { content }.frame(maxWidth: 600).padding(
          .horizontal, 20
        ).padding(.bottom, 36).frame(maxWidth: .infinity)
      }
    }.navigationBarTitleDisplayMode(.inline).toolbarBackground(.hidden, for: .navigationBar)
      .navigationBarBackButtonHidden(
        page == .profile && s.name.isEmpty || page == .artists && !s.state.onboarded
      )
      .onDisappear { s.persist() }
  }
}
struct Dashboard: View {
  @EnvironmentObject var s: Session
  @EnvironmentObject var voice: Assistant
  var body: some View {
    ZStack {
      Backdrop()
      VStack(spacing: 0) {
        HStack(spacing: 0) {
          Image("Mark").resizable().scaledToFit().frame(width: 35, height: 35)
          Text("Aftervox").font(.title2.bold()).tracking(-0.8).padding(.leading, 7)
          Spacer()
          Glyph(
            voice.listening ? "waveform" : "mic",
            voice.listening ? "Voice controls" : "Speak a command"
          ) {
            if s.state.voice {
              s.go(.voice)
            } else if voice.listening {
              voice.stop()
            } else {
              Task {
                await voice.start(s.state.speechLocale, once: true)
                if !voice.listening && !voice.status.isEmpty { s.message(voice.status) }
              }
            }
          }
          Glyph("chart.bar", "Listening stats") { s.go(.stats) }
          Glyph("person.crop.circle", "Profile and settings") { s.go(.settings) }
        }.padding(.horizontal, 15)
        if voice.listening {
          HStack {
            Image(systemName: "waveform").symbolEffect(.variableColor.iterative)
            Text(voice.status).font(.subheadline).lineLimit(2)
            Spacer()
            Glyph("xmark", "Stop listening") {
              s.state.voice = false
              voice.stop()
              s.persist()
            }
          }.padding(.horizontal, 16).background(.thinMaterial, in: Capsule()).padding(
            .horizontal, 16)
        }
        ScrollView {
          VStack(alignment: .leading, spacing: 20) {
            if s.tab == 0 { HomeView() } else if s.tab == 1 { SearchView() } else { LibraryView() }
          }.padding(20).frame(maxWidth: 740).frame(maxWidth: .infinity)
        }.scrollDismissesKeyboard(.immediately).id(s.tab)
        if let track = s.current {
          HStack(spacing: 6) {
            Button {
              s.go(.player)
            } label: {
              HStack {
                Cover(song: track, radius: 11).frame(width: 44)
                TrackText(song: track)
                Spacer()
              }.contentShape(Rectangle())
            }
            PlayButton()
            Glyph("forward.fill", "Next") { s.advance() }
          }.padding(10).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20))
            .overlay(alignment: .bottom) {
              ProgressView(value: min(s.position, max(1, s.length)), total: max(1, s.length))
                .padding(.horizontal, 16).scaleEffect(x: 1, y: 0.5)
            }
            .padding(.horizontal, 12)
        }
        HStack {
          ForEach(0..<3, id: \.self) { i in
            Button {
              withAnimation(.easeInOut(duration: 0.16)) { s.tab = i }
            } label: {
              VStack(spacing: 4) {
                Image(systemName: ["house.fill", "magnifyingglass", "books.vertical.fill"][i]).font(
                  .title3)
                Text(["Home", "Search", "Library"][i]).font(.caption2)
              }.frame(maxWidth: .infinity).opacity(s.tab == i ? 1 : 0.56)
            }
          }
        }.padding(.vertical, 12)
      }
    }.toolbar(.hidden, for: .navigationBar).buttonStyle(.plain)
  }
}
struct HomeView: View {
  @EnvironmentObject var s: Session
  var body: some View {
    Text("YOUR MUSIC, YOUR MOMENT").font(.caption2.weight(.semibold)).tracking(2).foregroundStyle(
      .secondary)
    HStack {
      Text("Made for you").heading()
      Glyph("arrow.clockwise", "Refresh mix") { s.refresh() }
    }
    if s.picks.isEmpty {
      Button {
        s.tab = 1
      } label: {
        HStack {
          Cover(song: s.current).frame(width: 82)
          VStack(alignment: .leading) {
            Text("Find your next song").font(.headline)
            Text("Search Aftervox").foregroundStyle(.secondary)
          }
          Spacer()
          Image(systemName: "arrow.up.right")
        }.glass()
      }
    } else {
      ScrollView(.horizontal, showsIndicators: false) {
        LazyHStack(alignment: .top, spacing: 14) {
          ForEach(Array(s.picks.enumerated()), id: \.offset) { i, t in
            Button {
              s.play(s.picks, i)
            } label: {
              VStack(alignment: .leading) {
                Cover(song: t, radius: 22)
                TrackText(song: t)
              }.frame(width: 158)
            }
          }
        }
      }
    }
    HStack {
      Text("Your artists").heading()
      Button("Edit") { s.go(.artists) }
    }
    ScrollView(.horizontal, showsIndicators: false) {
      HStack {
        ForEach(s.state.artists, id: \.self) { artist in
          Button {
            s.tab = 1
            s.query = artist
            s.search(artist)
          } label: {
            Text(artist).font(.subheadline.bold()).padding(14).background(
              .white.opacity(0.12), in: Capsule())
          }
        }
        Glyph("plus", "Choose artists") { s.go(.artists) }
      }
    }
    Text("Recently played").heading()
    if s.state.recent.isEmpty {
      Text("Your listening history will appear here.").foregroundStyle(.secondary)
    }
    TrackList(songs: Array(s.state.recent.prefix(15)))
  }
}
struct SearchView: View {
  @EnvironmentObject var s: Session
  var body: some View {
    Text("Search").heading()
    HStack {
      Image(systemName: "magnifyingglass")
      TextField("Song, artist or music link", text: $s.query).textInputAutocapitalization(.never)
        .autocorrectionDisabled().onChange(of: s.query) { _, q in s.search(q) }
      if !s.query.isEmpty {
        Button {
          s.query = ""
        } label: {
          Image(systemName: "xmark.circle.fill")
        }
      }
    }.field()
    if s.searching { ProgressView() }
    if s.results.isEmpty && !s.searching && !s.query.isEmpty { Text("No matching songs.") }
    TrackList(songs: s.query.isEmpty ? s.state.recent : s.results)
  }
}
struct TrackText: View {
  let song: Song
  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(song.title).font(.subheadline.bold())
      Text(song.artist).font(.caption).foregroundStyle(.secondary)
    }.lineLimit(1).multilineTextAlignment(.leading)
  }
}
struct TrackList: View {
  @EnvironmentObject var s: Session
  let songs: [Song]
  var remove: ((Int) -> Void)?
  var body: some View {
    LazyVStack(spacing: 10) {
      ForEach(Array(songs.enumerated()), id: \.offset) { i, t in
        HStack(spacing: 8) {
          Button {
            s.play(songs, i)
          } label: {
            HStack(spacing: 12) {
              Cover(song: t, radius: 12).frame(width: 56)
              TrackText(song: t)
              Spacer()
            }.contentShape(Rectangle())
          }.buttonStyle(.plain)
          if s.current?.id == t.id { Image(systemName: "waveform").foregroundStyle(Color.mintIce) }
          Menu {
            Button("Play next") { s.enqueue(t) }
            Button(s.state.shelf.favorites.contains(where: { $0.id == t.id }) ? "Unlike" : "Like") {
              s.like(t)
            }
            Button("Add to playlist") {
              s.toAdd = t
              s.go(.add)
            }
            if let remove { Button("Remove", role: .destructive) { remove(i) } }
          } label: {
            Image(systemName: "ellipsis").frame(width: 40, height: 44)
          }
        }
      }
    }
  }
}
