import Foundation
public enum PreviewMode: String, CaseIterable { case full, reduced, sparse50, sparse75, frozen, off }
public enum RecordingPreview: String, CaseIterable { case normal, periodic, onDemand }
// Pure policy; no thermal-triggered adaptation, no capture-format changes.
public struct PreviewPolicy {
 public var selected: RecordingPreview = .normal
 public var framingBrightness: Double = 0.5
 public var recordingBrightness: Double = 0.0
 public var inspectionBrightness: Double = 0.25
 public init() {}
 public func effectiveMode(recording: Bool, pressing: Bool = false) -> PreviewMode {
  guard recording else { return .full }
  switch selected { case .normal: return .full; case .periodic: return .reduced; case .onDemand: return pressing ? .reduced : .off }
 }
 public func brightness(recording: Bool, pressing: Bool = false) -> Double {
  let x = !recording || selected == .normal ? framingBrightness : selected == .onDemand && pressing ? inspectionBrightness : recordingBrightness
  return x.isFinite ? min(1,max(0,x)) : 0
 }
 // Desired delivery rate, not hardware configuration. nil = native continuous.
 public func previewFPS(recording: Bool, pressing: Bool = false) -> Double? {
  guard recording else { return nil }
  switch selected { case .normal: return nil; case .periodic: return 1; case .onDemand: return pressing ? nil : 0 }
 }
 public func shouldRefreshControls(recording: Bool, controlsVisible: Bool) -> Bool { !recording || controlsVisible }
}
