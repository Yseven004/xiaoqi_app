import AVFoundation
import Flutter
import Speech

final class OfflineSpeechChannel {
  private var channel: FlutterMethodChannel?
  private var active: Session?

  func bind(to messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "xiaoqi_app/offline_speech", binaryMessenger: messenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(FlutterMethodNotImplemented)
        return
      }
      self.handle(call, result: result)
    }
    self.channel = channel
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    if call.method == "modelDirectory" {
      modelDirectory(result)
      return
    }
    let arguments = call.arguments as? [String: Any]
    guard let id = (arguments?["session"] as? NSNumber)?.intValue else {
      result(FlutterError(code: "speech_failed", message: nil, details: nil))
      return
    }
    let session = active?.id == id ? active : nil
    switch call.method {
    case "prepare":
      prepare(result)
    case "start":
      start(id, result: result)
    case "stop":
      guard let session = session else {
        result("")
        return
      }
      stop(session, result: result)
    case "cancel":
      if let session = session { cancel(session) }
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func modelDirectory(_ result: FlutterResult) {
    do {
      let files = FileManager.default
      let support = try files.url(
        for: .applicationSupportDirectory, in: .userDomainMask,
        appropriateFor: nil, create: true
      )
      var directory = support.appendingPathComponent("offline_speech_plugin", isDirectory: true)
      try files.createDirectory(at: directory, withIntermediateDirectories: true)
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      try directory.setResourceValues(values)
      result(directory.path)
    } catch {
      result(FlutterError(code: "speech_storage_unavailable", message: nil, details: nil))
    }
  }

  private func prepare(_ result: @escaping FlutterResult) {
    let respond: (SFSpeechRecognizerAuthorizationStatus) -> Void = { status in
      guard status == .authorized else {
        result(FlutterError(code: "speech_permission", message: nil, details: nil))
        return
      }
      guard Self.offlineRecognizer() != nil else {
        result(FlutterError(code: "speech_language_unavailable", message: nil, details: nil))
        return
      }
      result(nil)
    }
    let status = SFSpeechRecognizer.authorizationStatus()
    if status == .notDetermined {
      SFSpeechRecognizer.requestAuthorization { status in
        DispatchQueue.main.async { respond(status) }
      }
    } else {
      respond(status)
    }
  }

  private static func offlineRecognizer() -> SFSpeechRecognizer? {
    guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")),
      recognizer.supportsOnDeviceRecognition, recognizer.isAvailable
    else { return nil }
    return recognizer
  }

  private func start(_ id: Int, result: FlutterResult) {
    if let active = active { cancel(active) }
    guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
      result(FlutterError(code: "speech_permission", message: nil, details: nil))
      return
    }
    guard let recognizer = Self.offlineRecognizer() else {
      result(FlutterError(code: "speech_language_unavailable", message: nil, details: nil))
      return
    }

    let session = Session(id: id, recognizer: recognizer)
    active = session
    do {
      try beginCapture(session)
      result(nil)
    } catch {
      cancel(session)
      result(FlutterError(code: "speech_failed", message: nil, details: nil))
    }
  }

  private func beginCapture(_ session: Session) throws {
    let audio = AVAudioSession.sharedInstance()
    session.previousSettings = AudioSettings(
      category: audio.category, mode: audio.mode, options: audio.categoryOptions
    )
    try audio.setCategory(.record, mode: .measurement, options: [])
    try audio.setActive(true)
    session.audioActive = true

    let input = session.engine.inputNode
    let format = input.outputFormat(forBus: 0)
    guard format.sampleRate > 0, format.channelCount > 0 else {
      throw CaptureError.unavailableInput
    }

    let request = session.request
    request.requiresOnDeviceRecognition = true
    request.taskHint = .dictation
    input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self, weak session] buffer, _ in
      request.append(buffer)
      let now = ProcessInfo.processInfo.systemUptime
      guard let session = session, now - session.lastLevelAt >= 0.1,
        let level = Self.soundLevel(buffer) else { return }
      session.lastLevelAt = now
      DispatchQueue.main.async { [weak self, weak session] in
        guard let self = self, let session = session, self.active === session,
          session.tapInstalled, session.stopping == nil else { return }
        self.channel?.invokeMethod("level", arguments: ["session": session.id, "level": level])
      }
    }
    session.tapInstalled = true
    session.engine.prepare()
    session.task = session.recognizer.recognitionTask(with: request) { [weak self, weak session] result, error in
      DispatchQueue.main.async { [weak self, weak session] in
        guard let self = self, let session = session else { return }
        if let result = result, result.isFinal {
          self.finish(session, outcome: .text(result.bestTranscription.formattedString))
        } else if error != nil {
          self.finish(session, outcome: .error("speech_failed"))
        }
      }
    }
    try session.engine.start()
  }

  private static func soundLevel(_ buffer: AVAudioPCMBuffer) -> Double? {
    guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return nil }
    let count = Int(buffer.frameLength)
    var energy = 0.0
    for index in 0..<count {
      let sample = Double(samples[index])
      energy += sample * sample
    }
    let decibels = 10 * log10(max(energy / Double(count), 0.00000001))
    return min(1, max(0, (decibels + 72) / 48))
  }

  private func stop(_ session: Session, result: @escaping FlutterResult) {
    if let outcome = session.outcome {
      active = nil
      outcome.reply(result)
      return
    }
    guard session.stopping == nil else {
      result(FlutterError(code: "speech_failed", message: nil, details: nil))
      return
    }
    session.stopping = result
    stopCapture(session)
  }

  private func finish(_ session: Session, outcome: Outcome) {
    guard active === session, session.outcome == nil else { return }
    session.outcome = outcome
    stopCapture(session)
    session.task = nil
    if let result = session.stopping {
      session.stopping = nil
      active = nil
      outcome.reply(result)
    }
  }

  private func cancel(_ session: Session) {
    active = nil
    stopCapture(session)
    session.task?.cancel()
    session.task = nil
    session.stopping?("")
    session.stopping = nil
  }

  private func stopCapture(_ session: Session) {
    if session.tapInstalled {
      session.engine.stop()
      session.engine.inputNode.removeTap(onBus: 0)
      session.tapInstalled = false
      session.request.endAudio()
    }
    let audio = AVAudioSession.sharedInstance()
    if session.audioActive {
      try? audio.setActive(false, options: .notifyOthersOnDeactivation)
      session.audioActive = false
    }
    if let previous = session.previousSettings {
      try? audio.setCategory(previous.category, mode: previous.mode, options: previous.options)
      session.previousSettings = nil
    }
  }

  private enum CaptureError: Error { case unavailableInput }

  private struct AudioSettings {
    let category: AVAudioSession.Category
    let mode: AVAudioSession.Mode
    let options: AVAudioSession.CategoryOptions
  }

  private enum Outcome {
    case text(String)
    case error(String)

    func reply(_ result: FlutterResult) {
      switch self {
      case .text(let text): result(text)
      case .error(let code): result(FlutterError(code: code, message: nil, details: nil))
      }
    }
  }

  private final class Session {
    let id: Int
    let recognizer: SFSpeechRecognizer
    let request = SFSpeechAudioBufferRecognitionRequest()
    let engine = AVAudioEngine()
    var task: SFSpeechRecognitionTask?
    var stopping: FlutterResult?
    var outcome: Outcome?
    var previousSettings: AudioSettings?
    var audioActive = false
    var tapInstalled = false
    // Accessed only by the capture tap, separate from the main-thread state.
    var lastLevelAt: TimeInterval = 0

    init(id: Int, recognizer: SFSpeechRecognizer) {
      self.id = id
      self.recognizer = recognizer
    }
  }
}
