import AVFoundation
import Foundation
import CoreImage
import CoreMedia
import CoreVideo
import QuartzCore

// Integration scaffold, not an installable app. Owner handles permissions,
// audio, interruption recovery, thermal alerts and UI on main actor.
final class CapturePrototype: NSObject, AVCaptureFileOutputRecordingDelegate, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "frioframe.capture")
    private let movie = AVCaptureMovieFileOutput()
    private let sampled = AVCaptureVideoDataOutput()
    private lazy var context = CIContext(options: [.cacheIntermediates: false])
    private var sampleFPS: Double = 0
    private var lastFrame: CFTimeInterval = -1
    private var generation = 0
    private var delivering = false
    private var recordingRequested = false
    private var stopPending = false
    private var codec: AVVideoCodecType?
    private var bitrate: Int?
    private var videoInput: AVCaptureDeviceInput?
    var onStarted: (() -> Void)?
    var onFrame: ((CGImage, Int) -> Void)?
    private var camera: AVCaptureDevice?
    private var configured = false
    var onFinished: ((URL, Error?) -> Void)?
    enum Fault: Error { case unsupportedEncodingSettings, alreadyConfigured, unauthorized, cameraMissing, unsupportedFormat, cannotAddInput, cannotAddOutput, audioUnavailable, notReady, recording, insufficientStorage }
    struct Capability: Codable {
        let lens: String; let width: Int; let height: Int
        let fpsRanges: [[Double]]; let iso: [Float]; let exposureSeconds: [Double]
    }
    static func capabilities() -> [Capability] {
        let discovery = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera],mediaType:.video,position:.back)
        return discovery.devices.flatMap { device in device.formats.map { format in
            let d = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            return Capability(lens:device.deviceType.rawValue,width:Int(d.width),height:Int(d.height),fpsRanges:format.videoSupportedFrameRateRanges.map{[$0.minFrameRate,$0.maxFrameRate]},iso:[format.minISO,format.maxISO],exposureSeconds:[CMTimeGetSeconds(format.minExposureDuration),CMTimeGetSeconds(format.maxExposureDuration)])
        }}
    }
    // No silent fallback. The exact requested dimensions/FPS must exist.
    func configure(width: Int32, height: Int32, fps: Int32, audio: Bool = true, completion: @escaping (Result<Void,Error>) -> Void) {
        queue.async {
            let result = Result<Void,Error> {
                guard !self.configured else { throw Fault.alreadyConfigured }
                guard AVCaptureDevice.authorizationStatus(for:.video) == .authorized else { throw Fault.unauthorized }
                guard let device = AVCaptureDevice.default(.builtInWideAngleCamera,for:.video,position:.back) else { throw Fault.cameraMissing }
                guard fps > 0, let format = device.formats.first(where: { f in
                    let d = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
                    return d.width == width && d.height == height && f.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= Double(fps) && $0.maxFrameRate >= Double(fps) }
                }) else { throw Fault.unsupportedFormat }
                let input = try AVCaptureDeviceInput(device:device)
                self.session.beginConfiguration()
                defer { self.session.commitConfiguration() }
                guard self.session.canAddInput(input) else { throw Fault.cannotAddInput }
                self.session.addInput(input)
                guard self.session.canAddOutput(self.movie) else { self.session.removeInput(input); throw Fault.cannotAddOutput }
                self.session.addOutput(self.movie)
                self.session.sessionPreset = .inputPriority
                // Audio is mandatory when requested; never silently record mute.
                if audio {
                    guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
                          let mic = AVCaptureDevice.default(for: .audio),
                          let micInput = try? AVCaptureDeviceInput(device: mic), self.session.canAddInput(micInput) else {
                        self.session.removeOutput(self.movie); self.session.removeInput(input); throw Fault.audioUnavailable
                    }
                    self.session.addInput(micInput)
                }
                self.sampled.alwaysDiscardsLateVideoFrames = true
                self.sampled.automaticallyConfiguresOutputBufferDimensions = true
                self.sampled.videoSettings = [:] // device-native pixel format; no forced BGRA
                // No forced BGRA conversion; use the native buffer format.
                self.sampled.setSampleBufferDelegate(self, queue: self.queue)
                guard self.session.canAddOutput(self.sampled) else {
                    self.session.removeOutput(self.movie); self.session.inputs.forEach { self.session.removeInput($0) }; throw Fault.cannotAddOutput
                }
                self.session.addOutput(self.sampled)
                self.sampled.connection(with: .video)?.isEnabled = false
                do {
                    try device.lockForConfiguration(); defer { device.unlockForConfiguration() }
                    device.activeFormat = format
                    if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
                    if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { device.whiteBalanceMode = .continuousAutoWhiteBalance }
                    if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
                    let duration = CMTime(value:1,timescale:fps)
                    device.activeVideoMinFrameDuration = duration; device.activeVideoMaxFrameDuration = duration
                    input.videoMinFrameDurationOverride = duration
                    let maxT = min(CMTimeGetSeconds(duration), CMTimeGetSeconds(format.maxExposureDuration))
                    if maxT >= CMTimeGetSeconds(format.minExposureDuration) { device.activeMaxExposureDuration = CMTime(seconds:maxT, preferredTimescale:1_000_000_000) }
                } catch { self.session.removeOutput(self.sampled); self.session.removeOutput(self.movie); self.session.inputs.forEach { self.session.removeInput($0) }; throw error }
                for output in [self.movie as AVCaptureOutput, self.sampled as AVCaptureOutput] {
                    if let c = output.connection(with: .video), c.isVideoOrientationSupported { c.videoOrientation = .portrait }
                }
                self.camera = device; self.videoInput = input; self.configured = true
                Diagnostics.shared.event("capture_configured", ["width": String(width), "height": String(height), "fps": String(fps), "lens": device.deviceType.rawValue])
            }
            if case .success = result { self.session.startRunning() }
            DispatchQueue.main.async { completion(result) }
        }
    }
    func setPreviewEnabled(_ enabled: Bool, connection: AVCaptureConnection?) {
        queue.async { connection?.isEnabled = enabled }
    }
    // Only preview branches change. Never modify activeFormat or movie connection here.
    func routePreview(native: Bool, sampleRate: Double, generation: Int, connection: AVCaptureConnection?) {
        queue.async {
            connection?.isEnabled = native
            self.generation = generation; self.sampleFPS = max(0, sampleRate); self.lastFrame = -1
            self.sampled.connection(with: .video)?.isEnabled = sampleRate > 0
        }
    }
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard output === sampled, sampleFPS > 0, !delivering else { return }
        let now = CACurrentMediaTime()
        guard lastFrame < 0 || now-lastFrame >= 1/sampleFPS,
              let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastFrame = now
        let image = CIImage(cvPixelBuffer: buffer)
        let factor = min(1, 480 / max(image.extent.width, image.extent.height))
        let small = image.transformed(by: CGAffineTransform(scaleX: factor, y: factor))
        guard let cg = context.createCGImage(small, from: small.extent.integral) else { return }
        let token = generation; delivering = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.onFrame?(cg, token)
            self.queue.async { self.delivering = false }
        }
    }
    func startRecording(to url: URL, completion: @escaping (Result<Void,Error>) -> Void) {
        queue.async {
            let result = Result<Void,Error> {
                guard self.configured, self.session.isRunning else { throw Fault.notReady }
                guard !self.recordingRequested, !self.movie.isRecording else { throw Fault.recording }
                let free = try? url.deletingLastPathComponent().resourceValues(forKeys:[.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
                if let free, free < 200_000_000 { throw Fault.insufficientStorage }
                Diagnostics.shared.event("storage", ["availableBytes":free.map{String($0)} ?? "unknown"])
                // Caller provides a unique, writable .mov path. Success here
                // means requested; delegate determines actual result.
                guard let c = self.movie.connection(with: .video) else { throw Fault.notReady }
                let keys = self.movie.supportedOutputSettingsKeys(for:c)
                var settings: [String:Any] = [:]
                if let requested = self.codec {
                    guard keys.contains(AVVideoCodecKey), self.movie.availableVideoCodecTypes.contains(requested) else { throw Fault.unsupportedEncodingSettings }
                    settings[AVVideoCodecKey] = requested
                }
                if let rate = self.bitrate {
                    guard settings[AVVideoCodecKey] != nil, keys.contains(AVVideoCompressionPropertiesKey) else { throw Fault.unsupportedEncodingSettings }
                    settings[AVVideoCompressionPropertiesKey] = [AVVideoAverageBitRateKey:rate]
                }
                if let rejection = FFApplyMovieSettings(self.movie, settings.isEmpty ? nil : settings, c) {
                    Diagnostics.shared.event("encoding_settings_rejected", ["reason":rejection, "requestedBitrate":self.bitrate.map{String($0)} ?? "system"])
                    throw NSError(domain:"FrioFrame.Encoding", code:1, userInfo:[NSLocalizedDescriptionKey:rejection])
                }
                self.movie.minFreeDiskSpaceLimit = 200_000_000
                self.recordingRequested = true; self.stopPending = false
                Diagnostics.shared.event("record_requested", ["codec": (settings[AVVideoCodecKey] as? AVVideoCodecType)?.rawValue ?? "system", "requestedBitrate":self.bitrate.map{String($0)} ?? "system", "outputSettings":String(describing:self.movie.outputSettings(for:c))])
                self.movie.startRecording(to:url,recordingDelegate:self)
            }
            DispatchQueue.main.async { completion(result) }
        }
    }
    func stopRecording() { queue.async {
        if self.movie.isRecording { self.movie.stopRecording() }
        else if self.recordingRequested { self.stopPending = true }
    } }
    func suspend() { queue.async {
        self.sampleFPS = 0; self.sampled.connection(with: .video)?.isEnabled = false
        if self.movie.isRecording { self.movie.stopRecording() }
        else if self.recordingRequested { self.stopPending = true }
        else { self.session.stopRunning() }
    } }
    func resume() { queue.async { if self.configured && !self.session.isRunning { self.session.startRunning() } } }
    func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL, from connections: [AVCaptureConnection]) {
        queue.async {
            Diagnostics.shared.event("record_started")
            if self.stopPending { self.movie.stopRecording() }
            DispatchQueue.main.async { self.onStarted?() }
        }
    }
    func fileOutput(_ output: AVCaptureFileOutput,didFinishRecordingTo outputFileURL: URL,from connections: [AVCaptureConnection],error: Error?) {
        queue.async {
            self.recordingRequested = false; self.stopPending = false
            let size = (try? outputFileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            let reportedSuccess = error.map { (($0 as NSError).userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? NSNumber)?.boolValue == true } ?? true
            Diagnostics.shared.event("record_finished", ["bytes":String(size), "reportedSuccess":String(reportedSuccess), "error":error.map { ($0 as NSError).domain + ":" + String(($0 as NSError).code) } ?? "none"])
            Task {
                let asset = AVURLAsset(url: outputFileURL)
                do {
                    let duration = try await asset.load(.duration)
                    let tracks = try await asset.loadTracks(withMediaType: .video)
                    let audio = try await asset.loadTracks(withMediaType: .audio)
                    var info = ["duration":String(CMTimeGetSeconds(duration)),"videoTracks":String(tracks.count),"audioTracks":String(audio.count)]
                    if let t = tracks.first {
                        let size = try await t.load(.naturalSize); info["dimensions"] = "\(size.width)x\(size.height)"
                        info["nominalFPS"] = String(try await t.load(.nominalFrameRate))
                        info["bitrate"] = String(try await t.load(.estimatedDataRate))
                        let descriptions = try await t.load(.formatDescriptions)
                        info["videoCodecFourCC"] = descriptions.map { description in
                            let code = CMFormatDescriptionGetMediaSubType(description)
                            return String(bytes: [UInt8((code >> 24) & 255), UInt8((code >> 16) & 255), UInt8((code >> 8) & 255), UInt8(code & 255)], encoding: .ascii) ?? String(code)
                        }.joined(separator:",")
                        info["preferredTransform"] = String(describing:try await t.load(.preferredTransform))
                    }
                    Diagnostics.shared.event("file_inspected",info)
                } catch { Diagnostics.shared.event("file_inspection_error",Diagnostics.error(error)) }
            }
            DispatchQueue.main.async { self.onFinished?(outputFileURL,error) }
        }
    }
}

extension CapturePrototype {
 struct ManualSnapshot {
  let values: [ManualParameter:Double]; let locked: [ManualParameter:Bool]
  let bounds: [ManualParameter:ManualBounds]; let supported: [ManualParameter:Bool]; let fps: Double
 }
 enum ManualFault: Error { case unsupported, invalidValue, unavailable }
 func changeFormat(_ choice: CaptureChoice, completion: @escaping (Result<Void,Error>) -> Void) {
  queue.async {
   let result = Result<Void,Error> {
    guard let d = self.camera, self.configured else { throw Fault.notReady }
    guard !self.recordingRequested, !self.movie.isRecording else { throw Fault.recording }
    guard let f = d.formats.first(where: { f in
     let size = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
     return Int(size.width)==choice.width && Int(size.height)==choice.height && f.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= Double(choice.fps) && $0.maxFrameRate >= Double(choice.fps) }
    }) else { throw Fault.unsupportedFormat }
    try d.lockForConfiguration(); defer { d.unlockForConfiguration() }
    self.session.beginConfiguration(); defer { self.session.commitConfiguration() }
    if d.isExposureModeSupported(.continuousAutoExposure) { d.exposureMode = .continuousAutoExposure }
    if d.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { d.whiteBalanceMode = .continuousAutoWhiteBalance }
    if d.isFocusModeSupported(.continuousAutoFocus) { d.focusMode = .continuousAutoFocus }
    d.activeFormat = f
    let t = CMTime(value:1,timescale:Int32(choice.fps)); d.activeVideoMinFrameDuration=t; d.activeVideoMaxFrameDuration=t
    self.videoInput?.videoMinFrameDurationOverride = t
    let maxT = min(CMTimeGetSeconds(t),CMTimeGetSeconds(f.maxExposureDuration))
    if maxT >= CMTimeGetSeconds(f.minExposureDuration) { d.activeMaxExposureDuration = CMTime(seconds:maxT,preferredTimescale:1_000_000_000) }
   }
   DispatchQueue.main.async { completion(result) }
  }
 }
 func snapshot(_ completion: @escaping (ManualSnapshot?) -> Void) {
  queue.async {
   guard let d = self.camera else { DispatchQueue.main.async { completion(nil) }; return }
   let wb = d.temperatureAndTintValues(for:d.deviceWhiteBalanceGains)
   let frame = CMTimeGetSeconds(d.activeVideoMinFrameDuration)
   let e = d.exposureMode == .custom || d.exposureMode == .locked
   var isoLocked = e, shutterLocked = e
   if #available(iOS 27.0, *) { isoLocked = !d.automaticallyAdjustsISO; shutterLocked = !d.automaticallyAdjustsExposureDuration }
   let w = d.whiteBalanceMode == .locked, f = d.focusMode == .locked
   let exposure = d.isExposureModeSupported(.custom), white = d.isLockingWhiteBalanceWithCustomDeviceGainsSupported && d.isWhiteBalanceModeSupported(.locked), focus = d.isLockingFocusWithCustomLensPositionSupported && d.isFocusModeSupported(.locked)
   let s = ManualSnapshot(values:[.temperature:Double(wb.temperature),.tint:Double(wb.tint),.iso:Double(d.iso),.shutter:CMTimeGetSeconds(d.exposureDuration),.focus:Double(d.lensPosition)],locked:[.temperature:w,.tint:w,.iso:isoLocked,.shutter:shutterLocked,.focus:f],bounds:[.temperature:.init(min:2500,max:10000,logarithmic:false),.tint:.init(min:-100,max:100,logarithmic:false),.iso:.init(min:Double(d.activeFormat.minISO),max:Double(d.activeFormat.maxISO),logarithmic:true),.shutter:.init(min:CMTimeGetSeconds(d.activeFormat.minExposureDuration),max:min(frame,CMTimeGetSeconds(d.activeFormat.maxExposureDuration)),logarithmic:true),.focus:.init(min:0,max:1,logarithmic:false)],supported:[.temperature:white,.tint:white,.iso:exposure,.shutter:exposure,.focus:focus],fps:1/frame)
   DispatchQueue.main.async { completion(s) }
  }
 }
 // Exposure priority is native on iOS 27+. White balance uses shared hardware mode.
 // Manual values are requests; read back actual hardware state on subsequent snapshot.
 func manual(_ p: ManualParameter, value: Double?, automatic: Bool, completion: @escaping (Error?) -> Void) {
  queue.async {
   let result = Result<Void,Error> {
    guard let d = self.camera else { throw Fault.notReady }
    if let value, !value.isFinite { throw ManualFault.invalidValue }
    try d.lockForConfiguration(); defer { d.unlockForConfiguration() }
    switch p {
    case .iso,.shutter:
     guard d.isExposureModeSupported(.custom) else { throw ManualFault.unsupported }
     let minT = CMTimeGetSeconds(d.activeFormat.minExposureDuration), maxT = min(CMTimeGetSeconds(d.activeFormat.maxExposureDuration),CMTimeGetSeconds(d.activeVideoMinFrameDuration))
     let seconds = p == .shutter ? value ?? CMTimeGetSeconds(d.exposureDuration) : CMTimeGetSeconds(d.exposureDuration)
     let iso = p == .iso ? value ?? Double(d.iso) : Double(d.iso)
     guard minT.isFinite, maxT.isFinite, maxT >= minT else { throw ManualFault.unavailable }
     let t = CMTime(seconds:min(maxT,max(minT,seconds)),preferredTimescale:1_000_000_000)
     let fixedISO = Float(min(Double(d.activeFormat.maxISO),max(Double(d.activeFormat.minISO),iso)))
     if #available(iOS 27.0, *) {
      let plan = ExposureLocks(iso: !d.automaticallyAdjustsISO, shutter: !d.automaticallyAdjustsExposureDuration).setting(p, automatic:automatic)
      if !plan.iso && !plan.shutter {
       guard d.isExposureModeSupported(.continuousAutoExposure) else { throw ManualFault.unsupported }
       d.exposureMode = .continuousAutoExposure
      } else {
       d.setExposureModeCustom(duration:plan.shutter ? t : AVCaptureDevice.autoExposureDuration,iso:plan.iso ? fixedISO : AVCaptureDevice.autoISO,completionHandler:nil)
      }
      Diagnostics.shared.event("exposure_priority",["isoLocked":String(plan.iso),"shutterLocked":String(plan.shutter)])
     } else if automatic {
      guard d.isExposureModeSupported(.continuousAutoExposure) else { throw ManualFault.unsupported }; d.exposureMode = .continuousAutoExposure
     } else { d.setExposureModeCustom(duration:t,iso:fixedISO,completionHandler:nil) }
    case .temperature,.tint:
     if automatic { guard d.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) else { throw ManualFault.unsupported }; d.whiteBalanceMode = .continuousAutoWhiteBalance; return }
     guard d.isWhiteBalanceModeSupported(.locked), d.isLockingWhiteBalanceWithCustomDeviceGainsSupported else { throw ManualFault.unsupported }
     var gains = d.deviceWhiteBalanceGains
     if let value {
      let wb = d.temperatureAndTintValues(for:gains)
      gains = d.deviceWhiteBalanceGains(for:.init(temperature:p == .temperature ? Float(value) : wb.temperature,tint:p == .tint ? Float(value) : wb.tint))
     }
     guard gains.redGain.isFinite, gains.greenGain.isFinite, gains.blueGain.isFinite else { throw ManualFault.invalidValue }
     gains.redGain=min(d.maxWhiteBalanceGain,max(1,gains.redGain)); gains.greenGain=min(d.maxWhiteBalanceGain,max(1,gains.greenGain)); gains.blueGain=min(d.maxWhiteBalanceGain,max(1,gains.blueGain))
     d.setWhiteBalanceModeLocked(with:gains,completionHandler:nil)
    case .focus:
     if automatic { guard d.isFocusModeSupported(.continuousAutoFocus) else { throw ManualFault.unsupported }; d.focusMode = .continuousAutoFocus; return }
     guard d.isFocusModeSupported(.locked), d.isLockingFocusWithCustomLensPositionSupported else { throw ManualFault.unsupported }
     d.setFocusModeLocked(lensPosition:Float(min(1,max(0,value ?? Double(d.lensPosition)))),completionHandler:nil)
    }
   }
   DispatchQueue.main.async { if case .failure(let error) = result { completion(error) } else { completion(nil) } }
  }
 }
}

extension CapturePrototype {
 func codecs(_ completion: @escaping ([AVVideoCodecType]) -> Void) {
  queue.async { let values = self.movie.availableVideoCodecTypes; DispatchQueue.main.async { completion(values) } }
 }
 func selectCodec(_ value: AVVideoCodecType, completion: @escaping (Bool) -> Void) {
  queue.async {
   let ok = !self.recordingRequested && !self.movie.isRecording && self.movie.availableVideoCodecTypes.contains(value)
   if ok { self.codec = value; Diagnostics.shared.event("codec_selected",["codec":value.rawValue]) }
   DispatchQueue.main.async { completion(ok) }
  }
 }
 func bitrateSupported(_ completion: @escaping (Bool) -> Void) {
  queue.async { let ok = self.movie.connection(with:.video).map { c in
   let keys = self.movie.supportedOutputSettingsKeys(for:c)
   return keys.contains(AVVideoCodecKey) && keys.contains(AVVideoCompressionPropertiesKey) && self.movie.availableVideoCodecTypes.contains(where:{$0 == .hevc || $0 == .h264})
  } ?? false; DispatchQueue.main.async { completion(ok) } }
 }
 func selectBitrate(_ rate: Int?, completion:@escaping (Bool) -> Void) {
  queue.async {
   let keys = self.movie.connection(with:.video).map { self.movie.supportedOutputSettingsKeys(for:$0) } ?? []
   let ok = !self.recordingRequested && !self.movie.isRecording && (rate == nil || (self.codec.map{self.movie.availableVideoCodecTypes.contains($0)} == true && keys.contains(AVVideoCodecKey) && keys.contains(AVVideoCompressionPropertiesKey) && rate.map{ (1_000_000...200_000_000).contains($0) } == true))
   if ok { self.bitrate = rate; Diagnostics.shared.event("bitrate_selected",["bitsPerSecond":rate.map{String($0)} ?? "system"]) }
   DispatchQueue.main.async { completion(ok) }
  }
 }
 func reportCapabilities() {
  queue.async {
   if let d = self.camera {
    let f = d.activeFormat
    Diagnostics.shared.event("hardware", ["lens":d.deviceType.rawValue,"isoMin":String(f.minISO),"isoMax":String(f.maxISO),"pressure":String(describing:d.systemPressureState.level),"hardwareCost":String(self.session.hardwareCost),"pixelFormats":self.sampled.availableVideoPixelFormatTypes.map{String($0)}.joined(separator:","),"compressionKeys":self.movie.connection(with:.video).map{self.movie.supportedOutputSettingsKeys(for:$0).joined(separator:",")} ?? "none","codecs":self.movie.availableVideoCodecTypes.map{$0.rawValue}.joined(separator:",")])
   }
   for c in Self.capabilities() { Diagnostics.shared.event("format", ["size":"\(c.width)x\(c.height)","fps":String(describing:c.fpsRanges),"iso":String(describing:c.iso),"exposure":String(describing:c.exposureSeconds)]) }
  }
 }
 func zoom(_ value: Double, completion:@escaping (Double?) -> Void) {
  queue.async {
   guard let d = self.camera, value.isFinite else { DispatchQueue.main.async { completion(nil) }; return }
   do { try d.lockForConfiguration(); defer { d.unlockForConfiguration() }
    d.videoZoomFactor = CGFloat(min(Double(d.activeFormat.videoMaxZoomFactor),max(1,value)))
    let applied = Double(d.videoZoomFactor); Diagnostics.shared.event("zoom",["factor":String(applied)]); DispatchQueue.main.async { completion(applied) }
   } catch { Diagnostics.shared.event("zoom_error",Diagnostics.error(error)); DispatchQueue.main.async { completion(nil) } }
  }
 }
}
