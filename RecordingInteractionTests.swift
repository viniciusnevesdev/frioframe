import Foundation
@main struct RecordingInteractionTests {
 static func main() {
  var s = RecordingInteraction(); var count = 0
  func check(_ ok: Bool, _ description: String) { precondition(ok,description); count += 1; print("PASS: \(description)") }
  check(s.preview == .full && s.phase == .idle,"framing")
  s.policy.selected = .onDemand; s.start()
  check(s.phase == .starting && s.preview == .off && s.brightness == 0,"preventive immediately")
  check(!s.controlsVisible && !s.refreshControls,"initial minimal UI")
  s.press(true); check(s.preview == .reduced && s.sampleFPS == 10 && s.brightness == 0.25,"hold inspection")
  s.press(false); check(s.preview == .off && s.sampleFPS == 0 && s.brightness == 0,"release/cancel")
  s.started(); check(s.phase == .recording,"actual recording callback")
  s.toggleControls(); check(s.controlsVisible && s.refreshControls,"show controls")
  s.toggleControls(); check(!s.refreshControls,"hide controls")
  s.press(true); s.stop(); check(s.phase == .stopping && s.preview == .off,"stop while holding")
  s.press(true); check(!s.pressing,"ignore press while stopping")
  s.started(); check(s.phase == .stopping,"late start cannot undo stop")
  s.finish(); check(s.phase == .idle && s.preview == .full && s.refreshControls,"finish resets")
  s.policy.selected = .periodic; s.start(); check(s.preview == .reduced && s.sampleFPS == 1,"periodic 1 Hz")
  s.press(true); check(!s.pressing && s.sampleFPS == 1,"periodic ignores gesture")
  s.finish(); s.policy.selected = .normal; s.start(); check(s.preview == .full && s.sampleFPS == 0,"native normal")
  s.stop(); s.finish(); check(!s.active,"normal stop")
  print("\(count) logical checks passed; physical behavior unverified.")
 }
}
