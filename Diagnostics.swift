import Foundation
import AVFoundation
import UIKit

// Bounded local log. Never stores frames, audio, account details or full file paths.
final class Diagnostics {
 static let shared = Diagnostics()
 private let queue = DispatchQueue(label: "frioframe.diagnostics")
 private let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("FrioFrame-diagnostics.jsonl")
 private let limit = 512 * 1024
 func event(_ name: String, _ fields: [String: String] = [:]) {
  queue.async {
   var record = fields; record["event"] = name; record["date"] = ISO8601DateFormatter().string(from: Date())
   guard var line = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]) else { return }; line.append(10)
   do {
    try FileManager.default.createDirectory(at: self.url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let size = (try? self.url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    if size + line.count > self.limit { try line.write(to: self.url, options: .atomic) }
    else if FileManager.default.fileExists(atPath: self.url.path) {
     let h = try FileHandle(forWritingTo: self.url); defer { try? h.close() }; try h.seekToEnd(); try h.write(contentsOf: line)
    } else { try line.write(to: self.url, options: .atomic) }
   } catch { NSLog("FrioFrame diagnostics write failed: %@", error.localizedDescription) }
  }
 }
 func export(_ completion: @escaping (Result<URL,Error>) -> Void) {
  queue.async {
   let result = Result<URL,Error> {
    let dest = FileManager.default.temporaryDirectory.appendingPathComponent("FrioFrame-diagnostico-\(UUID().uuidString).jsonl")
    try FileManager.default.copyItem(at: self.url, to: dest); return dest
   }
   DispatchQueue.main.async { completion(result) }
  }
 }
 static func error(_ e: Error) -> [String:String] { let n = e as NSError; return ["domain": n.domain, "code": String(n.code), "description": n.localizedDescription] }
}
