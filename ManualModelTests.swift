import Foundation
@main struct ManualModelTests {
 static func main() {
  var n = 0
  func check(_ ok:Bool,_ name:String) { precondition(ok,name); n += 1; print("PASS: \(name)") }
  check(CaptureChoice.choices(width:3840,height:2160,ranges:[[24,30]]).map(\.fps) == [24,30],"4K available rates")
  check(CaptureChoice.choices(width:1280,height:720,ranges:[[60,60]]).map(\.fps) == [60],"720p exact rate")
  check(CaptureChoice.choices(width:1920,height:1080,ranges:[[1,60]]).count == 3,"1080p all rates")
  check(CaptureChoice.choices(width:4032,height:3024,ranges:[[24,30]]).count == 2,"4:3 candidate")
  check(CaptureChoice.choices(width:100,height:100,ranges:[[1,60]]).isEmpty,"reject unrelated resolution")
  check(CaptureChoice.choices(width:3840,height:2160,ranges:[[60]]).isEmpty,"reject malformed range")
  let b = ManualBounds(min:0.001,max:0.04,logarithmic:true)
  check(abs(b.value(0)-0.001)<1e-10,"minimum duration")
  check(abs(b.value(1)-0.04)<1e-10,"maximum duration")
  check(abs(b.fraction(b.value(0.63))-0.63)<1e-10,"logarithmic round trip")
  check(b.fraction(2)==1,"clamp out of range")
  let l = ManualBounds(min:-100,max:100,logarithmic:false)
  check(l.value(0.5)==0,"tint midpoint")
  check(l.fraction(-200)==0,"tint clamp")
  let r = ShutterRange(min:0.001,max:0.1,fps:60)!
  check(r.candidates(.hz60).count==2,"60 Hz at 60 fps")
  check(r.candidates(.off).isEmpty,"guide off")
  check(r.adjusted(1.0/120,stops:1.0/96)! > 1.0/120,"fine step")
  let auto = ExposureLocks(iso:false,shutter:false)
  let shutter = auto.setting(.shutter,automatic:false)
  check(shutter == ExposureLocks(iso:false,shutter:true),"shutter priority")
  let iso = auto.setting(.iso,automatic:false)
  check(iso == ExposureLocks(iso:true,shutter:false),"ISO priority")
  let both = shutter.setting(.iso,automatic:false)
  check(both == ExposureLocks(iso:true,shutter:true),"both fixed")
  check(both.setting(.iso,automatic:true) == shutter,"unlock ISO only")
  check(both.setting(.shutter,automatic:true) == iso,"unlock shutter only")
  check(shutter.setting(.shutter,automatic:true) == auto,"return to auto")
  check(iso.setting(.focus,automatic:true) == iso,"unrelated parameter unchanged")
  print("\(n) logical checks passed; SDK/device unverified.")
 }
}
