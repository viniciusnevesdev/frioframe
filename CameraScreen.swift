import UIKit
import AVFoundation

// Portrait prototype; format selection is idle-only, manual controls during capture.
@MainActor final class CameraScreen: UIViewController {
 private let engine = CapturePrototype()
 private let native = PreviewSurface(frame: .zero)
 private let sampled = UIImageView()
 private let touchArea = UIView()
 private let brightness = BrightnessSession()
 private let modes = UISegmentedControl(items: ["Normal", "Econômico", "Sob demanda"])
 private let record = UIButton(type: .system), toggle = UIButton(type: .system)
 private let indicator = UILabel(), details = UILabel()
 private var interaction = RecordingInteraction()
 private var generation = 0, ready = false, foreground = true
 private var lastRoute = ""
 private let panel = UIStackView(), parameters = UISegmentedControl(items: ["Temp", "Tint", "ISO", "Obturador", "Foco"])
 private let adjust = ShutterMarkedSlider(), valueLabel = UILabel(), lock = UIButton(type: .system), format = UIButton(type: .system), guide = UIButton(type: .system), fineDown = UIButton(type:.system), fineUp = UIButton(type:.system)
 private var snapshot: CapturePrototype.ManualSnapshot?, timer: Timer?, readPending = false, applyPending = false
 private var guideKey = ""
 private var choice = CaptureChoice(width:3840,height:2160,fps:30), reference = MainsReference.hz60
 private var selected: ManualParameter { ManualParameter.allCases[max(0,parameters.selectedSegmentIndex)] }

 private let tools = UIButton(type:.system)
 private var chosenCodec = "Sistema"
 private var chosenBitrate: Int?
 private var bitrateAvailable = false
 private var observers: [NSObjectProtocol] = []
 override func viewDidLoad() {
  super.viewDidLoad(); view.backgroundColor = .black
  Diagnostics.shared.event("launch",["version":"0.1.2","os":UIDevice.current.systemVersion,"model":UIDevice.current.model,"thermal":String(describing:ProcessInfo.processInfo.thermalState)])
  UIDevice.current.isBatteryMonitoringEnabled = true
  for name in [ProcessInfo.thermalStateDidChangeNotification, UIDevice.batteryStateDidChangeNotification, AVCaptureSession.runtimeErrorNotification, AVCaptureSession.wasInterruptedNotification, AVCaptureSession.interruptionEndedNotification] {
   observers.append(NotificationCenter.default.addObserver(forName:name,object:nil,queue:.main) { [weak self] note in
    MainActor.assumeIsolated { self?.diagnosticNotification(note) }
   })
  }
  interaction.policy.selected = .onDemand; modes.selectedSegmentIndex = 2
  native.preview.session = engine.session
  native.preview.videoGravity = .resizeAspect
  sampled.contentMode = .scaleAspectFit; sampled.backgroundColor = .black
  touchArea.backgroundColor = .clear
  for v in [native, sampled, touchArea, modes, record, toggle, indicator, details] { view.addSubview(v); v.translatesAutoresizingMaskIntoConstraints = false }
  let g = view.safeAreaLayoutGuide
  NSLayoutConstraint.activate([
   native.topAnchor.constraint(equalTo: g.topAnchor), native.bottomAnchor.constraint(equalTo: record.topAnchor, constant: -12), native.leadingAnchor.constraint(equalTo: g.leadingAnchor), native.trailingAnchor.constraint(equalTo: g.trailingAnchor),
   sampled.centerXAnchor.constraint(equalTo: native.centerXAnchor), sampled.centerYAnchor.constraint(equalTo: native.centerYAnchor), sampled.widthAnchor.constraint(equalTo: native.widthAnchor, multiplier: 0.6), sampled.heightAnchor.constraint(equalTo: native.heightAnchor, multiplier: 0.6),
   touchArea.topAnchor.constraint(equalTo: native.topAnchor), touchArea.bottomAnchor.constraint(equalTo: native.bottomAnchor), touchArea.leadingAnchor.constraint(equalTo: native.leadingAnchor), touchArea.trailingAnchor.constraint(equalTo: native.trailingAnchor),
   modes.topAnchor.constraint(equalTo: g.topAnchor, constant: 8), modes.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 12), modes.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -12),
   details.topAnchor.constraint(equalTo: modes.bottomAnchor, constant: 8), details.centerXAnchor.constraint(equalTo: g.centerXAnchor),
   record.centerXAnchor.constraint(equalTo: g.centerXAnchor), record.bottomAnchor.constraint(equalTo: g.bottomAnchor, constant: -8), record.widthAnchor.constraint(equalToConstant: 108), record.heightAnchor.constraint(equalToConstant: 50),
   toggle.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -12), toggle.centerYAnchor.constraint(equalTo: record.centerYAnchor), toggle.widthAnchor.constraint(equalToConstant: 92), toggle.heightAnchor.constraint(equalToConstant: 50),
   indicator.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 12), indicator.centerYAnchor.constraint(equalTo: record.centerYAnchor)])
  record.setTitleColor(.systemRed, for: .normal); record.addTarget(self, action: #selector(recordTapped), for: .touchUpInside)
  toggle.setTitleColor(.lightGray, for: .normal); toggle.addTarget(self, action: #selector(toggleTapped), for: .touchUpInside)
  modes.addTarget(self, action: #selector(modeChanged), for: .valueChanged)
  details.text = "Wide · 4K · 30 FPS"; details.textColor = .lightGray; indicator.textColor = .systemRed
  let hold = UILongPressGestureRecognizer(target: self, action: #selector(holdChanged(_:)))
  hold.minimumPressDuration = 0; hold.allowableMovement = 10000; hold.numberOfTouchesRequired = 1; touchArea.addGestureRecognizer(hold)
  engine.onFrame = { [weak self] image, token in guard let self, self.foreground, token == self.generation, self.interaction.preview == .reduced else { return }; self.sampled.image = UIImage(cgImage: image) }
  engine.onStarted = { [weak self] in self?.interaction.started(); self?.render() }
  engine.onFinished = { [weak self] url, error in self?.finished(url, error) }
  for (name, active) in [(UIApplication.willResignActiveNotification, false), (UIApplication.didBecomeActiveNotification, true)] {
   observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
    MainActor.assumeIsolated { self?.sceneActive(active) }
   })
  }
  installManualPanel(); render(); authorize()
 }
 deinit { observers.forEach { NotificationCenter.default.removeObserver($0) } }
 private func authorize() {
  AVCaptureDevice.requestAccess(for: .video) { [weak self] ok in
   guard ok else { DispatchQueue.main.async { self?.failure("Permissão de câmera necessária") }; return }
   AVCaptureDevice.requestAccess(for: .audio) { allowed in
    DispatchQueue.main.async {
     guard let self else { return }; guard allowed else { self.failure("Permissão de microfone necessária"); return }
     self.engine.configure(width: 3840, height: 2160, fps: 30) { result in
      switch result { case .success:
       self.ready = true; self.populateFormats(); self.engine.reportCapabilities(); self.updateBitrateAvailability(); self.refreshTools()
       if let c = self.native.preview.connection, c.isVideoOrientationSupported { c.videoOrientation = .portrait }
       self.lastRoute = ""; if !self.foreground { self.engine.suspend() }; self.render()
      case .failure(let error): self.failure("Configuração indisponível: \(error)") }
     }
    }
   }
  }
 }
 @objc private func modeChanged() { guard !interaction.active else { return }; interaction.policy.selected = [RecordingPreview.normal,.periodic,.onDemand][modes.selectedSegmentIndex]; render() }
 @objc private func toggleTapped() { interaction.toggleControls(); render() }
 @objc private func holdChanged(_ recognizer: UILongPressGestureRecognizer) {
  switch recognizer.state { case .began: interaction.press(true); case .ended,.cancelled,.failed: interaction.press(false); default: return }; render()
 }
 @objc private func recordTapped() {
  guard ready, foreground else { return }
  if interaction.phase == .idle {
   guard let screen = view.window?.windowScene?.screen else { return }
   let original = screen.brightness; interaction.policy.framingBrightness = Double(original)
   brightness.begin(on: screen); interaction.start(); Diagnostics.shared.event("record_mode",["mode":interaction.policy.selected.rawValue,"format":choice.label,"battery":String(UIDevice.current.batteryLevel),"charging":String(describing:UIDevice.current.batteryState),"thermal":String(describing:ProcessInfo.processInfo.thermalState)]); render()
   let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("FrioFrame-\(UUID().uuidString).mov")
   engine.startRecording(to: url) { [weak self] result in
    if case .failure(let error) = result { self?.interaction.finish(); self?.brightness.restore(); self?.render(); self?.failure("Não iniciou: \(error)") }
   }
  } else if interaction.phase == .starting || interaction.phase == .recording { interaction.stop(); render(); engine.stopRecording() }
 }
 private func finished(_ url: URL, _ error: Error?) {
  interaction.finish(); brightness.restore(); render(); if !foreground { engine.suspend() }
  if let error { failure("Gravação encerrada com aviso: \(error.localizedDescription). Verifique o arquivo local.") }
  else { details.text = "Salvo em Arquivos · FrioFrame" }
 }
 private func failure(_ message: String) { Diagnostics.shared.event("ui_error",["message":message]); details.text = message; details.numberOfLines = 3; details.isHidden = false }
 private func sceneActive(_ active: Bool) {
  Diagnostics.shared.event("foreground",["active":String(active)]); foreground = active; interaction.press(false)
  if !active { if interaction.active { interaction.stop() }; brightness.restore(); engine.suspend() }
  else { engine.resume() }; lastRoute = ""; render()
 }
 private func render() {
  tools.isEnabled = !interaction.active
  let mode: PreviewMode = foreground ? interaction.preview : .off
  let rate = foreground ? interaction.sampleFPS : 0
  let route = "\(mode)-\(rate)"
  if route != lastRoute {
   lastRoute = route; generation += 1; sampled.image = nil
   native.isHidden = mode != .full; sampled.isHidden = mode != .reduced
   engine.routePreview(native: mode == .full, sampleRate: rate, generation: generation, connection: native.preview.connection)
  }
  if foreground && interaction.active { brightness.apply(interaction.brightness) }
  modes.isHidden = interaction.active && !interaction.controlsVisible; modes.isEnabled = !interaction.active
  details.isHidden = !interaction.refreshControls; toggle.isHidden = !interaction.active
  panel.isHidden = !foreground || !interaction.refreshControls; format.isEnabled = ready && !interaction.active && !applyPending
  syncPolling()
  toggle.setTitle(interaction.controlsVisible ? "Ocultar" : "Controles", for: .normal)
  record.setTitle(interaction.active ? "Parar" : "Gravar", for: .normal)
  record.isEnabled = ready && foreground && interaction.phase != .stopping
  indicator.text = interaction.phase == .recording ? "REC" : interaction.phase == .starting ? "Iniciando" : interaction.phase == .stopping ? "Salvando" : ""
 }

 private func installManualPanel() {
  panel.axis = .vertical; panel.spacing = 4; panel.backgroundColor = UIColor.black.withAlphaComponent(0.90)
  panel.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(panel)
  NSLayoutConstraint.activate([panel.leadingAnchor.constraint(equalTo:view.safeAreaLayoutGuide.leadingAnchor,constant:10),panel.trailingAnchor.constraint(equalTo:view.safeAreaLayoutGuide.trailingAnchor,constant:-10),panel.bottomAnchor.constraint(equalTo:record.topAnchor,constant:-8)])
  format.setTitle("4K · 30 FPS",for:.normal); format.showsMenuAsPrimaryAction = true
  guide.setTitle("Anticintilação · 60 Hz",for:.normal); guide.showsMenuAsPrimaryAction = true
  parameters.selectedSegmentIndex = 0; parameters.addTarget(self,action:#selector(parameterChanged),for:.valueChanged)
  valueLabel.textColor = .white; valueLabel.font = .monospacedDigitSystemFont(ofSize:14,weight:.medium); valueLabel.textAlignment = .center; valueLabel.numberOfLines = 2
  lock.addTarget(self,action:#selector(lockTapped),for:.touchUpInside)
  adjust.minimumValue = 0; adjust.maximumValue = 1; adjust.isContinuous = false; adjust.addTarget(self,action:#selector(sliderChanged),for:.valueChanged)
  fineDown.setTitle("− fino",for:.normal); fineUp.setTitle("+ fino",for:.normal)
  fineDown.addTarget(self,action:#selector(fineMinus),for:.touchUpInside); fineUp.addTarget(self,action:#selector(finePlus),for:.touchUpInside)
  let row = UIStackView(arrangedSubviews:[fineDown,adjust,fineUp]); row.spacing = 8
  let val = UIStackView(arrangedSubviews:[valueLabel,lock]); val.spacing = 8; lock.setContentHuggingPriority(.required,for:.horizontal)
  tools.setTitle("Opções e diagnóstico",for:.normal); tools.showsMenuAsPrimaryAction = true; refreshTools()
  [format,parameters,val,row,guide,tools].forEach { panel.addArrangedSubview($0) }; refreshManualUI()
 }
 private func populateFormats() {
  let choices = Set(CapturePrototype.capabilities().flatMap { CaptureChoice.choices(width:$0.width,height:$0.height,ranges:$0.fpsRanges) }).sorted { ($0.width,$0.height,$0.fps) < ($1.width,$1.height,$1.fps) }
  format.menu = UIMenu(title:"Formato real · alterar retorna ao automático",children:choices.map { c in
   UIAction(title:c.label,state:c == choice ? .on : .off) { [weak self] _ in self?.selectFormat(c) }
  })
 }
 private func selectFormat(_ c:CaptureChoice) {
  guard !interaction.active, !applyPending, c != choice else { return }
  applyPending = true; ready = false; render()
  engine.changeFormat(c) { [weak self] result in
   guard let self else { return }; self.applyPending = false; self.ready = true
   switch result { case .success: self.choice = c; self.snapshot = nil; self.details.text = "Wide · \(c.label)"; self.format.setTitle(c.label,for:.normal); self.populateFormats(); self.engine.reportCapabilities(); self.updateBitrateAvailability(); self.refreshTools()
   case .failure(let e): self.failure("Formato indisponível: \(e)") }
   self.render(); self.poll()
  }
 }
 private func syncPolling() {
  if ready && foreground && interaction.refreshControls {
   if timer == nil { timer = Timer.scheduledTimer(withTimeInterval:0.25,repeats:true) { [weak self] _ in MainActor.assumeIsolated { self?.poll() } }; poll() }
  } else { timer?.invalidate(); timer = nil }
 }
 private func poll() {
  guard ready, foreground, interaction.refreshControls, !readPending, !applyPending else { return }
  readPending = true; engine.snapshot { [weak self] s in
   guard let self else { return }; self.readPending = false
   guard self.foreground, self.interaction.refreshControls, !self.applyPending else { return }
   self.snapshot = s; self.refreshManualUI()
  }
 }
 @objc private func parameterChanged() { refreshManualUI() }
 private func refreshManualUI() {
  let p = selected, s = snapshot, v = s?.values[p] ?? 0, locked = s?.locked[p] ?? false
  let suffix = p == .temperature ? " K" : ""
  let display = p == .shutter && v > 0 ? String(format:"1/%.2f s",1/v) : String(format:p == .focus ? "%.3f" : "%.1f",v)+suffix
  let pair: String
  if p == .temperature || p == .tint { pair = " · Temp/Tint" }
  else if #available(iOS 27.0, *) { pair = "" }
  else { pair = p == .iso || p == .shutter ? " · ISO/obturador" : "" }
  valueLabel.text = s == nil ? "Lendo câmera…" : display + (locked ? " · Fixo" : " · Auto") + pair
  lock.setImage(UIImage(systemName:locked ? "lock.fill" : "lock.open"),for:.normal); lock.accessibilityLabel = locked ? "Retornar ao automático" : "Fixar valor atual"
  let enabled = s?.supported[p] == true && !applyPending
  lock.isEnabled = enabled; adjust.isEnabled = enabled
  if !adjust.isTracking, let b = s?.bounds[p], v.isFinite { adjust.value = Float(b.fraction(v)) }
  fineDown.isHidden = p != .shutter; fineUp.isHidden = p != .shutter; fineDown.isEnabled = enabled; fineUp.isEnabled = enabled
  if p == .shutter, let s, let b = s.bounds[.shutter], let range = ShutterRange(min:b.min,max:b.max,fps:s.fps) {
   adjust.markerFractions = range.candidates(reference).map { CGFloat(b.fraction($0.seconds)) }
  } else { adjust.markerFractions = [] }
  let key = "\(reference.rawValue)-\(s?.fps ?? 0)-\(s?.bounds[.shutter]?.min ?? 0)-\(s?.bounds[.shutter]?.max ?? 0)"
  guard key != guideKey else { return }; guideKey = key
  var actions:[UIAction] = MainsReference.allCases.map { r in UIAction(title:r == .off ? "Desativar assistência" : "\(r.rawValue) Hz",state:r == reference ? .on : .off) { [weak self] _ in self?.reference = r; self?.refreshManualUI() } }
  if let s, let b = s.bounds[.shutter], let range = ShutterRange(min:b.min,max:b.max,fps:s.fps) {
   actions += range.candidates(reference).map { c in UIAction(title:String(format:"Testar 1/%.2f s",c.denominator)) { [weak self] _ in self?.apply(.shutter,value:c.seconds,automatic:false) } }
  }
  guide.setTitle(reference == .off ? "Anticintilação · off" : "Anticintilação · \(reference.rawValue) Hz",for:.normal); guide.menu = UIMenu(title:"Candidatos, não garantia para LED",children:actions)
 }
 private func apply(_ p:ManualParameter,value:Double?,automatic:Bool) {
  guard ready, !applyPending, snapshot?.supported[p] == true else { return }; applyPending = true
  engine.manual(p,value:value,automatic:automatic) { [weak self] error in
   guard let self else { return }; self.applyPending = false
   if let error { self.failure("Ajuste não aplicado: \(error)") } else { Diagnostics.shared.event("manual_request",["parameter":p.rawValue,"value":value.map{String($0)} ?? "current","auto":String(automatic)]) }; self.poll()
  }
 }
 @objc private func lockTapped() { apply(selected,value:nil,automatic:snapshot?.locked[selected] == true) }
 @objc private func sliderChanged() { if let b = snapshot?.bounds[selected] { apply(selected,value:b.value(Double(adjust.value)),automatic:false) } }
 @objc private func fineMinus() { fine(-1.0/96) }
 @objc private func finePlus() { fine(1.0/96) }
 private func fine(_ stops:Double) {
  guard let s = snapshot, let b = s.bounds[.shutter], let v = s.values[.shutter], let range = ShutterRange(min:b.min,max:b.max,fps:s.fps), let next = range.adjusted(v,stops:stops) else { return }
  apply(.shutter,value:next,automatic:false)
 }

 private func diagnosticNotification(_ note: Notification) {
  var fields = ["thermal":String(describing:ProcessInfo.processInfo.thermalState),"battery":String(UIDevice.current.batteryLevel),"charging":String(describing:UIDevice.current.batteryState)]
  if let e = note.userInfo?[AVCaptureSessionErrorKey] as? Error { fields.merge(Diagnostics.error(e)){_,new in new} }
  Diagnostics.shared.event(note.name.rawValue,fields)
  if note.name == AVCaptureSession.runtimeErrorNotification || note.name == AVCaptureSession.wasInterruptedNotification {
   if interaction.active { interaction.stop(); engine.stopRecording(); brightness.restore(); render() }
   failure("Captura interrompida. Consulte diagnóstico.")
  } else if note.name == AVCaptureSession.interruptionEndedNotification, foreground { engine.resume() }
 }
 private func updateBitrateAvailability() {
  engine.bitrateSupported { [weak self] ok in self?.bitrateAvailable = ok; self?.refreshTools() }
 }
 private func refreshTools() {
  engine.codecs { [weak self] codecs in
   guard let self else { return }
   let codecActions = codecs.filter{ $0 == .h264 || $0 == .hevc }.map { c in
    UIAction(title:c == .hevc ? "HEVC" : "H.264", attributes:self.interaction.active ? .disabled : [], state:self.chosenCodec == c.rawValue ? .on : .off) { [weak self] _ in
     self?.engine.selectCodec(c) { ok in if ok { self?.chosenCodec = c.rawValue; self?.refreshTools() } else { self?.failure("Codec indisponível") } }
    }
   }
   let presets: [Int?] = [nil,10,20,40,60,80,100,120]
   let rates = presets.map { $0.map{$0 * 1_000_000} }
   let bitrateActions = rates.map { rate in UIAction(title:rate.map{"\($0/1_000_000) Mbps"} ?? "Automático",attributes:((!self.bitrateAvailable || self.chosenCodec == "Sistema") && rate != nil) || self.interaction.active ? .disabled : [],state:self.chosenBitrate == rate ? .on : .off) { [weak self] _ in
    self?.engine.selectBitrate(rate) { ok in if ok { self?.chosenBitrate = rate; self?.refreshTools() } else { self?.failure("Bitrate indisponível neste formato") } }
   } }
   let zoomActions = [1.0,1.5,2.0,3.0].map { z in UIAction(title:"\(z)x digital · Wide") { [weak self] _ in self?.engine.zoom(z){ if $0 == nil { self?.failure("Zoom indisponível") } } } }
   let brightnessActions = [0.0,0.05,0.1,0.2,0.35].map { b in UIAction(title:"\(Int(b*100))%",state:self.interaction.policy.recordingBrightness == b ? .on : .off) { [weak self] _ in self?.interaction.policy.recordingBrightness = b; self?.refreshTools() } }
   let inspectionActions = [0.1,0.25,0.4,0.6].map { b in UIAction(title:"\(Int(b*100))%",state:self.interaction.policy.inspectionBrightness == b ? .on : .off) { [weak self] _ in self?.interaction.policy.inspectionBrightness = b; self?.refreshTools() } }
   self.tools.menu = UIMenu(children:[UIMenu(title:"Brilho durante gravação",children:brightnessActions),UIMenu(title:"Brilho durante inspeção",children:inspectionActions),UIMenu(title:"Codec · \(self.chosenCodec)",children:codecActions),UIMenu(title:self.chosenCodec == "Sistema" ? "Bitrate · escolha H.264 ou HEVC primeiro" : "Bitrate · \(self.chosenBitrate.map{String($0/1_000_000)+" Mbps"} ?? "Automático")",children:bitrateActions),UIMenu(title:"Zoom",children:zoomActions),UIAction(title:"Registrar capacidades") { [weak self] _ in self?.engine.reportCapabilities() },UIAction(title:"Exportar diagnóstico") { [weak self] _ in self?.exportDiagnostics() }])
  }
 }
 private func exportDiagnostics() {
  guard !interaction.active else { failure("Encerre a gravação para exportar"); return }
  Diagnostics.shared.event("export_requested")
  Diagnostics.shared.export { [weak self] result in
   guard let self else { return }
   switch result { case .success(let url):
    let sheet = UIActivityViewController(activityItems:[url],applicationActivities:nil); sheet.popoverPresentationController?.sourceView = self.tools; self.present(sheet,animated:true)
   case .failure(let e): self.failure("Diagnóstico: \(e.localizedDescription)") }
  }
 }
}

// Markers are visual hints, not restrictions or snapping. Native slider remains accessible.
private final class ShutterMarkedSlider: UISlider {
 var markerFractions: [CGFloat] = [] { didSet { if oldValue != markerFractions { setNeedsLayout() } } }
 private let markerLayer = CAShapeLayer()
 override init(frame:CGRect) { super.init(frame:frame); configureMarkers() }
 required init?(coder:NSCoder) { super.init(coder:coder); configureMarkers() }
 private func configureMarkers() { markerLayer.strokeColor = UIColor.systemYellow.cgColor; markerLayer.lineWidth = 1.5; layer.addSublayer(markerLayer) }
 override func layoutSubviews() {
  super.layoutSubviews()
  let track = trackRect(forBounds:bounds)
  let start = thumbRect(forBounds:bounds,trackRect:track,value:minimumValue).midX
  let end = thumbRect(forBounds:bounds,trackRect:track,value:maximumValue).midX
  let path = UIBezierPath()
  for fraction in markerFractions { let x = start + (end-start)*fraction; path.move(to:CGPoint(x:x,y:track.maxY+3)); path.addLine(to:CGPoint(x:x,y:track.maxY+8)) }
  CATransaction.begin(); CATransaction.setDisableActions(true); markerLayer.frame = bounds; markerLayer.path = path.cgPath; CATransaction.commit()
 }
}
