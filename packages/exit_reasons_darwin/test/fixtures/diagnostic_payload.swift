// Writes diagnostic_payload.json with MetricKit's own serializer: it fills
// the private fields of MetricKit's classes by key-value coding and prints
// the payload's jsonRepresentation(). Run on a Mac (the fixture was made on
// macOS 27.0.1):
//
//   swift -framework MetricKit diagnostic_payload.swift > diagnostic_payload.json
//
// The frames are made up; their order (root frame innermost, its one
// sub-frame its caller) is the one real crash payloads use.

import Foundation
import MetricKit

func make(_ name: String, _ values: [String: Any?]) -> NSObject {
  let cls = NSClassFromString(name) as! NSObject.Type
  let o = cls.init()
  for (k, v) in values { o.setValue(v, forKey: k) }
  return o
}
func frame(_ name: String, _ uuid: String, _ off: Int, _ addr: Int, _ sub: [NSObject]) -> NSObject {
  make("MXCallStackFrame", ["binaryName": name, "binaryUUID": UUID(uuidString: uuid)!, "offsetInBinary": off, "address": addr, "sampleCount": 1, "subFrames": sub])
}
let dyld = frame("dyld", "0BA28CE2-8718-3CB3-BEF4-6DD44464EBE2", 19484, 6_830_000_000, [])
let app = frame("Runner", "4C4C4417-5555-3144-A1B2-C3D4E5F60718", 2_268_024, 4_300_000_000, [dyld])
let flutter = frame("App", "9E1F23A4-0B5C-36D7-8E9F-A0B1C2D3E4F5", 1_048_576, 4_400_000_000, [app])
let kernel = frame("libsystem_kernel.dylib", "A11BF433-17AB-3F01-88BC-54C467CE6287", 3284, 9_817_414_868, [flutter])
let crashed = make("MXCallStackThread", ["attributedThread": true, "topFrames": [kernel]])
let idle = make("MXCallStackThread", ["attributedThread": false, "topFrames": [frame("libsystem_kernel.dylib", "A11BF433-17AB-3F01-88BC-54C467CE6287", 4000, 9_817_415_584, [])]])
let tree = make("MXCallStackTree", ["callStackPerThread": true, "callStackThreads": [crashed, idle]])
let meta = make("MXMetaData", ["regionFormat": "AT", "osVersion": "iPhone OS 26.2 (23C55)", "deviceType": "iPhone11,8", "applicationBuildVersion": "512", "platformArchitecture": "arm64e", "pid": 4242, "bundleIdentifier": "design.codeux.example"])
let crash = make("MXCrashDiagnostic", ["metaData": meta, "applicationVersion": "2.4.0", "pid": 4242, "callStackTree": tree, "exceptionType": 1, "exceptionCode": 1, "signal": 11, "terminationReason": "Namespace SIGNAL, Code 11 Segmentation fault: 11", "virtualMemoryRegionInfo": "0 is not in any region."])
let hangTree = make("MXCallStackTree", ["callStackPerThread": true, "callStackThreads": [make("MXCallStackThread", ["attributedThread": true, "topFrames": [frame("libsystem_kernel.dylib", "A11BF433-17AB-3F01-88BC-54C467CE6287", 3284, 9_817_414_868, [app])]])]])
let fmt = MeasurementFormatter(); fmt.unitOptions = .providedUnit; fmt.locale = Locale(identifier: "en_US")
let hang = make("MXHangDiagnostic", ["measurementFormatter": fmt, "metaData": meta, "applicationVersion": "2.4.0", "pid": 4243, "callStackTree": hangTree, "hangDuration": NSMeasurement(doubleValue: 2.5, unit: UnitDuration.seconds)])
let begin = Date(timeIntervalSince1970: 1_766_090_000)
let p = make("MXDiagnosticPayload", ["timeStampBegin": begin, "timeStampEnd": begin, "crashDiagnostics": [crash], "hangDiagnostics": [hang]])
print(String(data: (p as! MXDiagnosticPayload).jsonRepresentation(), encoding: .utf8)!)
