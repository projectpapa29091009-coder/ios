import AVFoundation
import Combine
import Foundation
import Speech

@MainActor final class Assistant: NSObject, ObservableObject {
  @Published var status = ""
  @Published var listening = false
  var handle: ((Voice) -> Void)?
  private let engine = AVAudioEngine()
  private var task: SFSpeechRecognitionTask?, request: SFSpeechAudioBufferRecognitionRequest?
  private var timer: Task<Void, Never>?, restart: Task<Void, Never>?
  private var recognizer: SFSpeechRecognizer?
  private var generation = 0, turn = 0, failures = 0
  private var armedUntil = Date.distantPast
  private var tapped = false
  private var single = false
  private var deadline: Task<Void, Never>?
  func start(_ locale: String, once: Bool = false) async {
    stop()
    let epoch = generation
    guard await AVAudioApplication.requestRecordPermission(), epoch == generation else {
      if epoch == generation { status = "Allow microphone access in Settings." }
      return
    }
    let permission: SFSpeechRecognizerAuthorizationStatus = await withCheckedContinuation { c in
      SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) }
    }
    guard epoch == generation else { return }
    guard permission == .authorized, let r = SFSpeechRecognizer(locale: Locale(identifier: locale)),
      r.isAvailable
    else {
      status = "Speech unavailable. Check permission or language."
      return
    }
    guard r.supportsOnDeviceRecognition else {
      status = "Download on-device dictation for this language or choose another."
      return
    }
    do {
      let audio = AVAudioSession.sharedInstance()
      try audio.setCategory(
        .playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothA2DP])
      try audio.setActive(true)
      recognizer = r
      failures = 0
      single = once
      if once {
        armedUntil = Date().addingTimeInterval(10)
        deadline = Task { [weak self] in
          try? await Task.sleep(nanoseconds: 10_000_000_000)
          guard !Task.isCancelled, let self, self.generation == epoch else { return }
          self.stop()
        }
      }
      listening = true
      try capture(epoch)
    } catch {
      stop()
      status = "Microphone unavailable. Try again."
    }
  }
  private func capture(_ epoch: Int) throws {
    guard let recognizer, generation == epoch, listening else { return }
    turn += 1
    let ticket = turn
    let input = engine.inputNode
    let format = input.outputFormat(forBus: 0)
    guard format.sampleRate > 0, format.channelCount > 0 else {
      throw Problem("No microphone input.")
    }
    let req = SFSpeechAudioBufferRecognitionRequest()
    req.requiresOnDeviceRecognition = true
    req.shouldReportPartialResults = true
    req.taskHint = .search
    req.contextualStrings = ["Aftervox"]
    request = req
    input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in req.append(buffer) }
    tapped = true
    engine.prepare()
    try engine.start()
    status = Date() < armedUntil ? "Listening for a command…" : "Say “Aftervox”"
    task = recognizer.recognitionTask(with: req) { [weak self] result, error in
      Task { @MainActor in
        guard let self, self.generation == epoch, self.turn == ticket else { return }
        if let result {
          let transcript = result.bestTranscription.formattedString
          if result.isFinal {
            self.failures = 0
            let action = Voice.verified(
              transcript,
              confidence: result.bestTranscription.segments.map(\.confidence),
              armed: Date() < self.armedUntil)
            self.armedUntil = .distantPast
            switch action {
            case .wake: self.armedUntil = Date().addingTimeInterval(4)
            case .ignore: break
            default: self.handle?(action)
            }
            if self.single && action != .wake {
              self.stop()
              return
            }
            self.resetTurn(epoch, delay: 160)
          } else if self.tapped {
            if self.single { self.status = transcript }
            self.endAfter(1100, epoch: epoch, ticket: ticket)
          }
        } else if let error {
          if (error as NSError).code != 1110 { self.failures += 1 }
          if self.failures >= 4 {
            self.stop()
            self.status = "Speech paused. Re-enable hands-free playback."
            return
          }
          self.resetTurn(epoch, delay: 700)
        }
      }
    }
    endAfter(48000, epoch: epoch, ticket: ticket)
  }
  private func endAfter(_ ms: UInt64, epoch: Int, ticket: Int) {
    timer?.cancel()
    timer = Task { [weak self] in
      try? await Task.sleep(nanoseconds: ms * 1_000_000)
      guard !Task.isCancelled, let self, self.generation == epoch, self.turn == ticket else {
        return
      }
      self.releaseInput()
      self.request?.endAudio()
      try? await Task.sleep(nanoseconds: 2_200_000_000)
      if !Task.isCancelled && self.generation == epoch && self.turn == ticket {
        self.resetTurn(epoch, delay: 200)
      }
    }
  }
  private func releaseInput() {
    engine.stop()
    if tapped {
      engine.inputNode.removeTap(onBus: 0)
      tapped = false
    }
  }
  private func resetTurn(_ epoch: Int, delay: UInt64) {
    turn += 1
    timer?.cancel()
    releaseInput()
    task?.cancel()
    task = nil
    request = nil
    restart = Task { [weak self] in
      try? await Task.sleep(nanoseconds: delay * 1_000_000)
      guard !Task.isCancelled, let self, self.generation == epoch else { return }
      do { try self.capture(epoch) } catch {
        self.stop()
        self.status = "Check the microphone."
      }
    }
  }
  func stop() {
    deadline?.cancel()
    single = false
    generation += 1
    turn += 1
    restart?.cancel()
    timer?.cancel()
    releaseInput()
    request?.endAudio()
    task?.cancel()
    task = nil
    request = nil
    recognizer = nil
    armedUntil = .distantPast
    listening = false
    status = ""
    try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
  }
}
