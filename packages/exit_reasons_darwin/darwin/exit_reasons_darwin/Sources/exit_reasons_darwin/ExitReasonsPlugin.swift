#if os(iOS)
import Flutter
#elseif os(macOS)
import FlutterMacOS
#endif
import Foundation
import MetricKit

/// The native half of `exit_reasons` on iOS and macOS.
///
/// Subscribes to MetricKit when the plugin registers (iOS 14, macOS 12),
/// stores each payload that carries exit counts or crash or hang diagnostics
/// as it is delivered, hands Dart the stored payloads, and deletes a payload
/// once Dart has acknowledged every record in it.
///
/// Everything that interprets a payload lives in Dart, where it is tested;
/// this class only reads and stores.
public class ExitReasonsPlugin: NSObject, FlutterPlugin {
  public static func register(with registrar: FlutterPluginRegistrar) {
    #if os(iOS)
    let messenger = registrar.messenger()
    #else
    let messenger = registrar.messenger
    #endif
    let channel = FlutterMethodChannel(
      name: "design.codeux.exit_reasons/darwin", binaryMessenger: messenger)
    registrar.addMethodCallDelegate(ExitReasonsPlugin(), channel: channel)
    PayloadStore.shared.subscribe()
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "payloads":
      PayloadStore.shared.run(result) { try $0.read() }
    case "acknowledge":
      let args = call.arguments as? [String: Any]
      let payloads = args?["payloads"] as? [[String: Any]] ?? []
      PayloadStore.shared.run(result) {
        try $0.acknowledge(payloads)
        return nil
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}

/// The payloads MetricKit delivered and the app has not yet acknowledged
/// whole, one JSON file each, and the keys acknowledged so far in each.
///
/// Every read and write runs on one serial queue, so a delivery, a read and
/// acknowledgements from several engines never interleave.
final class PayloadStore {
  static let shared = PayloadStore()

  /// The most payloads kept. MetricKit delivers about one metric payload a
  /// day, and a diagnostic payload after a crash or hang; past this, the
  /// oldest are dropped, so an app that never acknowledges does not fill the
  /// disk.
  static let maxPayloads = 100

  private let queue = DispatchQueue(label: "design.codeux.exit_reasons")
  private let lock = NSLock()
  private var subscriber: AnyObject?

  /// Adds the MetricKit subscriber, once per process however many engines
  /// register the plugin.
  ///
  /// Not on [queue]: MetricKit may deliver from inside `add`, and a delivery
  /// waits for [queue].
  func subscribe() {
    guard #available(iOS 14.0, macOS 12.0, *) else { return }
    lock.lock()
    defer { lock.unlock() }
    guard subscriber == nil else { return }
    let s = Subscriber(store: self)
    subscriber = s
    MXMetricManager.shared.add(s)
  }

  /// Runs [work] on the queue and answers [result] on the main thread.
  func run(_ result: @escaping FlutterResult, _ work: @escaping (PayloadStore) throws -> Any?) {
    queue.async {
      let answer: Any?
      do {
        answer = try work(self)
      } catch {
        answer = FlutterError(
          code: "storage", message: error.localizedDescription, details: nil)
      }
      DispatchQueue.main.async { result(answer) }
    }
  }

  /// Stores one payload, and returns once it is on disk: MetricKit counts it
  /// as delivered when the subscriber returns, and will not deliver it again.
  func save(kind: String, begin: Date, end: Date, json: Data) {
    queue.sync {
      do {
        let envelope: [String: Any] = [
          "kind": kind,
          "begin": Self.ms(begin),
          "end": Self.ms(end),
          "json": String(decoding: json, as: UTF8.self),
        ]
        let data = try JSONSerialization.data(withJSONObject: envelope)
        // Named so that names sort by the payload's end.
        let name = String(format: "%015lld-%@-%@", Self.ms(end), kind, UUID().uuidString)
        try data.write(to: try payloadsDirectory().appendingPathComponent("\(name).json"), options: .atomic)
        try trim()
      } catch {
        NSLog("exit_reasons: could not store a MetricKit payload: %@", "\(error)")
      }
    }
  }

  /// Every stored payload, and the keys acknowledged in each.
  ///
  /// A file that cannot be read now is skipped and kept: before the first
  /// unlock after a restart, data protection refuses every read. Only a file
  /// that was read and is not a payload is deleted.
  func read() throws -> [String: Any] {
    var payloads: [[String: Any]] = []
    for url in try payloadFiles() {
      let data: Data
      do {
        data = try Data(contentsOf: url)
      } catch {
        NSLog("exit_reasons: cannot read payload %@ now: %@", url.lastPathComponent, "\(error)")
        continue
      }
      guard var payload = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
      else {
        NSLog("exit_reasons: dropping malformed payload %@", url.lastPathComponent)
        try? FileManager.default.removeItem(at: url)
        continue
      }
      payload["id"] = Self.id(of: url)
      payloads.append(payload)
    }
    return ["payloads": payloads, "acknowledged": try acknowledged()]
  }

  /// Adds each payload's `keys` to its acknowledged set, and deletes the
  /// payloads whose `all` keys are then all acknowledged. A payload no longer
  /// stored is skipped.
  ///
  /// The acknowledged sets are written, those of the payloads about to go
  /// included, before any payload is deleted, so a process that dies in
  /// between leaves a payload whose records are all acknowledged, which the
  /// next acknowledgement deletes, and never one whose records come back. A
  /// set outlives its payload only until the next acknowledgement.
  func acknowledge(_ payloads: [[String: Any]]) throws {
    let stored = Set(try payloadFiles().map(Self.id(of:)))
    var sets = try acknowledged().filter { stored.contains($0.key) }
    var done: [String] = []
    for p in payloads {
      guard let id = p["id"] as? String, stored.contains(id) else { continue }
      let keys = Set(sets[id] ?? []).union(p["keys"] as? [String] ?? [])
      let all = Set(p["all"] as? [String] ?? [])
      sets[id] = keys.sorted()
      if all.isSubset(of: keys) {
        done.append(id)
      }
    }
    let data = try JSONSerialization.data(withJSONObject: sets)
    try data.write(to: try acknowledgedFile(), options: .atomic)
    let dir = try payloadsDirectory()
    for id in done {
      try FileManager.default.removeItem(at: dir.appendingPathComponent("\(id).json"))
    }
  }

  /// Drops the oldest payloads past [maxPayloads].
  private func trim() throws {
    let files = try payloadFiles()
    for url in files.dropLast(Self.maxPayloads) {
      try FileManager.default.removeItem(at: url)
    }
  }

  /// The acknowledged sets. Throws when the file is there but cannot be read
  /// now, rather than answer as if nothing were acknowledged.
  private func acknowledged() throws -> [String: [String]] {
    let url = try acknowledgedFile()
    guard FileManager.default.fileExists(atPath: url.path) else { return [:] }
    let data = try Data(contentsOf: url)
    return (try JSONSerialization.jsonObject(with: data) as? [String: [String]]) ?? [:]
  }

  /// The stored payload files, oldest first.
  private func payloadFiles() throws -> [URL] {
    try FileManager.default
      .contentsOfDirectory(at: try payloadsDirectory(), includingPropertiesForKeys: nil)
      .filter { $0.pathExtension == "json" }
      .sorted { $0.lastPathComponent < $1.lastPathComponent }
  }

  private func acknowledgedFile() throws -> URL {
    try directory().appendingPathComponent("acknowledged.json")
  }

  private func payloadsDirectory() throws -> URL {
    let url = try directory().appendingPathComponent("payloads", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }

  /// `Application Support/<bundle id>/exit_reasons`, kept out of backups. The
  /// bundle id keeps apart the apps of a Mac that is not sandboxed, which share
  /// one Application Support.
  private func directory() throws -> URL {
    let support = try FileManager.default.url(
      for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    var url = support  // var: setResourceValues mutates it
      .appendingPathComponent(Bundle.main.bundleIdentifier ?? "exit_reasons", isDirectory: true)
      .appendingPathComponent("exit_reasons", isDirectory: true)
    if !FileManager.default.fileExists(atPath: url.path) {
      try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      try? url.setResourceValues(values)
    }
    return url
  }

  private static func id(of url: URL) -> String {
    url.deletingPathExtension().lastPathComponent
  }

  private static func ms(_ date: Date) -> Int64 {
    Int64((date.timeIntervalSince1970 * 1000).rounded())
  }
}

/// Receives MetricKit's payloads and stores those that carry anything this
/// package reports: exit counts, or crash or hang diagnostics.
@available(iOS 14.0, macOS 12.0, *)
private final class Subscriber: NSObject, MXMetricManagerSubscriber {
  private let store: PayloadStore

  init(store: PayloadStore) {
    self.store = store
  }

  func didReceive(_ payloads: [MXMetricPayload]) {
    for p in payloads where p.applicationExitMetrics != nil {
      store.save(
        kind: "metric", begin: p.timeStampBegin, end: p.timeStampEnd,
        json: p.jsonRepresentation())
    }
  }

  func didReceive(_ payloads: [MXDiagnosticPayload]) {
    for p in payloads
    where !(p.crashDiagnostics ?? []).isEmpty || !(p.hangDiagnostics ?? []).isEmpty {
      store.save(
        kind: "diagnostic", begin: p.timeStampBegin, end: p.timeStampEnd,
        json: p.jsonRepresentation())
    }
  }
}
