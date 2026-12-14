import Foundation
@main struct PreviewPolicyTests { static func main() {
 var p = PreviewPolicy(); var n = 0
 func check(_ b: Bool,_ name: String) { precondition(b,name); n += 1; print("PASS: \(name)") }
 check(p.effectiveMode(recording:true) == .full,"normal")
 check(p.previewFPS(recording:true) == nil,"normal continuous")
 p.selected = .periodic
 check(p.effectiveMode(recording:true) == .reduced,"periodic reduced immediately")
 check(p.previewFPS(recording:true) == 1,"periodic target 1 Hz")
 check(p.brightness(recording:true) == 0,"periodic minimum")
 p.selected = .onDemand
 check(p.effectiveMode(recording:false) == .full,"framing")
 check(p.effectiveMode(recording:true) == .off,"recording starts off")
 check(p.previewFPS(recording:true) == 0,"off target")
 check(p.brightness(recording:true) == 0,"recording minimum")
 check(p.effectiveMode(recording:true,pressing:true) == .reduced,"press shows")
 check(p.brightness(recording:true,pressing:true) == 0.25,"press brightness")
 check(p.effectiveMode(recording:true,pressing:false) == .off,"release or cancel")
 check(p.brightness(recording:true,pressing:false) == 0,"release minimum")
 check(!p.shouldRefreshControls(recording:true,controlsVisible:false),"hidden controls")
 check(p.shouldRefreshControls(recording:true,controlsVisible:true),"visible controls")
 p.inspectionBrightness = 2; check(p.brightness(recording:true,pressing:true) == 1,"clamp")
 p.recordingBrightness = .nan; check(p.brightness(recording:true) == 0,"invalid minimum")
 print("\(n) logical checks passed; no physical measurement.")
} }
