// Writes metric_payload.json with MetricKit's own serializer: it fills the
// private fields of MetricKit's classes by key-value coding and prints the
// payload's jsonRepresentation(). Run on a Mac (the fixture was made on
// macOS 27.0.1):
//
//   swift -framework MetricKit metric_payload.swift > metric_payload.json

import Foundation
import MetricKit

func make(_ name: String, _ values: [String: Any?]) -> NSObject {
  let cls = NSClassFromString(name) as! NSObject.Type
  let o = cls.init()
  for (k, v) in values { o.setValue(v, forKey: k) }
  return o
}
let fg = make("MXForegroundExitData", ["cumulativeNormalAppExitCount": 3, "cumulativeBadAccessExitCount": 1, "cumulativeAppWatchdogExitCount": 2])
let bg = make("MXBackgroundExitData", ["cumulativeMemoryPressureExitCount": 5, "cumulativeSuspendedWithLockedFileExitCount": 1, "cumulativeBackgroundTaskAssertionTimeoutExitCount": 1, "cumulativeCPUResourceLimitExitCount": 4])
let exits = make("MXAppExitMetric", ["foregroundExitData": fg, "backgroundExitData": bg])
let meta = make("MXMetaData", ["regionFormat": "AT", "osVersion": "iPhone OS 26.2 (23C55)", "deviceType": "iPhone11,8", "applicationBuildVersion": "512", "platformArchitecture": "arm64e", "pid": 4242, "bundleIdentifier": "design.codeux.example", "isTestFlightApp": false])
let begin = Date(timeIntervalSince1970: 1_766_016_000)
let end = Date(timeIntervalSince1970: 1_766_102_340)
let metric = make("MXMetricPayload", ["latestApplicationVersion": "2.4.0", "includesMultipleApplicationVersions": false, "timeStampBegin": begin, "timeStampEnd": end, "applicationExitMetrics": exits, "metaData": meta])
let mp = metric as! MXMetricPayload
print(String(data: mp.jsonRepresentation(), encoding: .utf8)!)
