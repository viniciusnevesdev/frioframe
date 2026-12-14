import Foundation

enum ManualParameter: String, CaseIterable { case temperature = "Temperatura", tint = "Tint", iso = "ISO", shutter = "Obturador", focus = "Foco" }
struct CaptureChoice: Hashable {
 let width: Int; let height: Int; let fps: Int
 var label: String { "\(width)×\(height) · \(fps) FPS" }
 static func choices(width: Int, height: Int, ranges: [[Double]]) -> [Self] {
  let standard = [(1280,720),(1920,1080),(3840,2160)].contains { $0.0 == width && $0.1 == height }
  let fullAspect = width >= 1920 && height >= 1440 && abs(Double(width)/Double(height)-4.0/3.0) < 0.025
  guard standard || fullAspect else { return [] }
  return [24,30,60].filter { fps in ranges.contains { $0.count == 2 && $0[0] <= Double(fps) && $0[1] >= Double(fps) } }.map { Self(width:width,height:height,fps:$0) }
 }
}
struct ManualBounds {
 let min: Double; let max: Double; let logarithmic: Bool
 func value(_ fraction: Double) -> Double {
  let f = Swift.max(0,Swift.min(1,fraction))
  if logarithmic && min > 0 { return exp(log(min)+(log(max)-log(min))*f) }
  return min+(max-min)*f
 }
 func fraction(_ value: Double) -> Double {
  guard max > min else { return 0 }
  let v = Swift.max(min,Swift.min(max,value))
  return logarithmic && min > 0 ? (log(v)-log(min))/(log(max)-log(min)) : (v-min)/(max-min)
 }
}

// Pure model for the two independent native exposure priority flags (iOS 27+).
struct ExposureLocks: Equatable {
 var iso: Bool; var shutter: Bool
 func setting(_ p: ManualParameter, automatic:Bool) -> Self {
  var next = self
  if p == .iso { next.iso = !automatic }
  if p == .shutter { next.shutter = !automatic }
  return next
 }
}
