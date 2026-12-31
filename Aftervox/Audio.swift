import AVFoundation
import MediaPlayer

@MainActor final class Deck {
  private let engine = AVAudioEngine(), tone = AVAudioUnitEQ(numberOfBands: 3)
  private var front = AVAudioPlayerNode(), back = AVAudioPlayerNode()
  private var file: AVAudioFile?, previous: AVAudioFile?
  private var offset = 0.0, fade = 0.0
  private var generation = 0
  var ended: (() -> Void)?
  var playing: Bool { front.isPlaying }
  var loaded: Bool { file != nil }
  var duration: Double {
    guard let file else { return 0 }
    return Double(file.length) / file.processingFormat.sampleRate
  }
  var position: Double {
    guard let time = front.lastRenderTime, let stamp = front.playerTime(forNodeTime: time) else {
      return offset
    }
    return min(duration, offset + Double(stamp.sampleTime) / stamp.sampleRate)
  }
  init() {
    for node in [front, back] { engine.attach(node) }
    engine.attach(tone)
    let modes: [AVAudioUnitEQFilterType] = [.lowShelf, .parametric, .highShelf]
    for (i, b) in tone.bands.enumerated() {
      b.filterType = modes[i]
      b.frequency = Float([120, 1000, 8000][i])
      b.bandwidth = 1
      b.bypass = false
    }
    let bus = AVAudioMixerNode()
    engine.attach(bus)
    engine.connect(bus, to: tone, format: nil)
    engine.connect(tone, to: engine.mainMixerNode, format: nil)
    mixer = bus
  }
  private var mixer: AVAudioMixerNode!
  func settings(_ s: CollectionState) {
    for (b, gain) in zip(tone.bands, [s.bass, s.middle, s.treble]) { b.gain = Float(gain) }
    mixer.pan = s.orbit ? Float(s.depth * sin(2 * Double.pi * position / max(1, s.period))) : 0
    if fade > 0 {
      let x = min(1, max(0, (position - offset) / fade))
      front.volume = Float(x)
      back.volume = Float(1 - x)
      if x >= 1 {
        back.stop()
        discard(previous)
        previous = nil
        fade = 0
      }
    }
  }
  private func discard(_ f: AVAudioFile?) {
    if let f { try? FileManager.default.removeItem(at: f.url) }
  }
  func load(_ url: URL, at start: Double, fade seconds: Double, play: Bool) throws {
    let next = try AVAudioFile(forReading: url)
    guard next.length > 0 else { throw Problem("No playable audio.") }
    generation += 1
    back.stop()
    discard(previous)
    previous = nil
    let old = front
    front = back
    back = old
    if seconds > 0 && back.isPlaying {
      previous = file
      fade = seconds
    } else {
      back.stop()
      discard(file)
      fade = 0
    }
    file = next
    engine.disconnectNodeOutput(front)
    engine.connect(front, to: mixer, format: next.processingFormat)
    try schedule(start, play: play)
  }
  func seek(_ seconds: Double) throws {
    let resume = playing
    back.stop()
    discard(previous)
    previous = nil
    fade = 0
    try schedule(seconds, play: resume)
  }
  private func schedule(_ seconds: Double, play: Bool) throws {
    guard let file else { return }
    generation += 1
    let ticket = generation
    front.stop()
    front.volume = fade > 0 ? 0 : 1
    offset = min(max(0, seconds), max(0, duration - 0.05))
    let frame = AVAudioFramePosition(offset * file.processingFormat.sampleRate)
    front.scheduleSegment(
      file, startingFrame: frame, frameCount: AVAudioFrameCount(file.length - frame), at: nil,
      completionCallbackType: .dataPlayedBack
    ) { [weak self] _ in
      Task { @MainActor in
        guard let self, self.generation == ticket else { return }
        self.ended?()
      }
    }
    if play { try resume() }
  }
  func resume() throws {
    guard file != nil else { return }
    try AVAudioSession.sharedInstance().setActive(true)
    if !engine.isRunning { try engine.start() }
    front.play()
    if fade > 0 { back.play() }
  }
  func pause() {
    front.pause()
    back.pause()
  }
  func clear() {
    generation += 1
    front.stop()
    back.stop()
    engine.stop()
    discard(file)
    discard(previous)
    file = nil
    previous = nil
    offset = 0
    fade = 0
  }
}
