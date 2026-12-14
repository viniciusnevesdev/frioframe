import Foundation
// Independent of UIKit: state transitions, not camera configuration.
struct RecordingInteraction {
 enum Phase: Equatable { case idle, starting, recording, stopping }
 private(set) var phase: Phase = .idle
 private(set) var pressing = false
 private(set) var controlsVisible = true
 var policy = PreviewPolicy()
 var active: Bool { phase != .idle }
 var preview: PreviewMode { policy.effectiveMode(recording: active, pressing: pressing) }
 var brightness: Double { policy.brightness(recording: active, pressing: pressing) }
 var sampleFPS: Double { guard preview == .reduced else { return 0 }; return policy.selected == .periodic ? 1 : 10 }
 var refreshControls: Bool { policy.shouldRefreshControls(recording: active, controlsVisible: controlsVisible) }
 mutating func start() { guard phase == .idle else { return }; phase = .starting; pressing = false; controlsVisible = policy.selected != .onDemand }
 mutating func started() { if phase == .starting { phase = .recording } }
 mutating func stop() { guard phase == .starting || phase == .recording else { return }; phase = .stopping; pressing = false }
 mutating func finish() { phase = .idle; pressing = false; controlsVisible = true }
 mutating func press(_ down: Bool) { pressing = down && (phase == .starting || phase == .recording) && policy.selected == .onDemand }
 mutating func toggleControls() { if active { controlsVisible.toggle() } }
}
