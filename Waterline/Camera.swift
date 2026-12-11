import SwiftUI
import UIKit
import JavaScriptCore
import AVFoundation

private final class BottlePreview: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
}

struct Camera: View {
    @EnvironmentObject var store: Store
    @AppStorage("automaticDetection") private var automatic = true
    @AppStorage("automaticSave") private var autoSave = false
    @AppStorage("bottleReference") private var reference = Data()
    @Environment(\.scenePhase) private var phase
    @State private var finished = false
    @State private var paused = false
    @State private var candidate: Int?
    @State private var began = Date()
    @State private var generation = 0
    @State private var trials: [Int] = []
    @AppStorage("scanDiagnostics") private var diagnostics = false
    @State private var enlarged = false
    @State private var frozen: BottleReading?
    @State private var elapsed = 0.0
    @State private var manualHint = false
    let calibrating: Bool
    let calibrationKind: String
    let saved: (Drink) -> Void
    let finish: (UIImage?) -> Void
    @StateObject private var capture = BottleCapture()

    var body: some View {
        ZStack(alignment: .bottom) {
            LiveBottlePreview(session: capture.session).ignoresSafeArea()
            if automatic && capture.ready && capture.problem == nil {
                if diagnostics, let frozen, let still = frozen.still {
                    Color.black.ignoresSafeArea()
                    ScanInspection(still: still, reading: frozen, level: store.data.level,
                                   elapsed: elapsed, history: trialText)
                        .contentShape(Rectangle())
                        .onTapGesture { enlarged = true }
                        .padding(.bottom, 283)
                } else if diagnostics {
                    Text(diagnosticText + trialText).font(.caption.monospacedDigit()).padding(8)
                        .background(.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 10))
                        .frame(maxHeight: .infinity, alignment: .top).padding(.top, 8).allowsHitTesting(false)
                }
                VStack(spacing: 12) {
                    Text(instruction).font(.headline).multilineTextAlignment(.center)
                    if calibrating {
                        Button(calibrationKind == "full" ? "Remember full bottle" : "Save calibration") {
                            guard let reading = capture.reading, locked else { return }
                            var profile = reading.profile
                            if calibrationKind != "full" {
                                guard var old = try? JSONDecoder().decode(BottleReference.self, from: reference), reading.matches else { return }
                                if calibrationKind == "empty" {
                                    old.emptyEdges = profile.edges
                                    old.halfReading = nil
                                } else { old.halfReading = reading.remaining }
                                profile = old
                            }
                            if let data = try? JSONEncoder().encode(profile) {
                                autoSave = false
                                reference = data
                                finished = true
                                finish(nil)
                            }
                        }.yellowSave().disabled(!locked)
                    } else if let amount = candidate {
                        Button("Save \(store.data.level-amount) fl oz") { save(amount) }.yellowSave()
                        HStack {
                            Button("−1 oz") { candidate = amount+1 }.disabled(amount >= store.data.level-1)
                            Spacer()
                            Button("Scan again") { frozen = nil; candidate = nil; paused = true; generation += 1; capture.restart(generation); began = Date(); manualHint = false }
                            Spacer()
                            Button("+1 oz") { candidate = amount-1 }.disabled(amount <= 0)
                        }.font(.subheadline).frame(minHeight: 44)
                    }
                }.padding().background(.black.opacity(0.76), in: RoundedRectangle(cornerRadius: 20))
                    .padding(.horizontal).padding(.bottom, 106)
            }
            if let problem = capture.problem {
                Text(problem).multilineTextAlignment(.center).padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            ZStack {
                Button { paused = true; capture.takePhoto(finish) } label: {
                    Circle().fill(.white).padding(5)
                        .overlay(Circle().stroke(.white, lineWidth: 3))
                        .frame(width: 72, height: 72)
                }.accessibilityLabel("Take bottle photo").disabled(!capture.ready)
                    .opacity(calibrating ? 0 : (capture.ready ? 1 : 0.45)).allowsHitTesting(!calibrating).accessibilityHidden(calibrating)
                HStack {
                    Button("Cancel") { finished = true; finish(nil) }
                        .padding(12).background(.black.opacity(0.65), in: Capsule())
                    Spacer()
                    if automatic && !calibrating { Button("Manual") { paused = true; capture.takePhoto(finish) }.padding(10).background(.black.opacity(0.65), in: Capsule()).disabled(!capture.ready) }
                }
            }.padding(.horizontal, 20).padding(.bottom, 12)
        }.foregroundStyle(.white).background(.black).statusBarHidden()
        .task {
            if automatic {
                var ref = try? JSONDecoder().decode(BottleReference.self, from: reference)
                if calibrating { ref?.halfReading = nil }
                capture.configure(diagnostics: diagnostics && !calibrating, capacity: store.data.capacity, level: calibrating ? store.data.capacity : store.data.level, reference: calibrating && calibrationKind == "full" ? nil : ref)
            }
            await capture.start()
        }
        .task(id: began) {
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { manualHint = true }
        }
        .onReceive(capture.$reading) { reading in

            guard !finished, !calibrating, capture.ready, candidate == nil, phase == .active,
                  let reading, reading.generation == generation, let current = reading.remaining, current < store.data.level else { return }
            if autoSave && !diagnostics && !paused && reading.strong && current > 0 && store.data.level-current >= 2 {
                if reading.stable >= 5 && reading.suggestion == current { save(current) }
                else if Date().timeIntervalSince(began) > 2, let amount = reading.suggestion, amount < store.data.level {
                    showEstimate(amount, reading: reading)
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                }
            } else if let amount = reading.suggestion, amount < store.data.level {
                showEstimate(amount, reading: reading)
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
        }
        .overlay {
            if enlarged, let frozen, let still = frozen.still {
                VStack {
                    ScanInspection(still: still, reading: frozen, level: store.data.level, elapsed: elapsed, history: trialText)
                    Button("Done") { enlarged = false }.padding()
                }.foregroundStyle(.white).background(Color.black.ignoresSafeArea())
            }
        }
        .onDisappear { finished = true; capture.stop() }
    }

    private func showEstimate(_ amount: Int, reading: BottleReading) {
        frozen = reading
        elapsed = Date().timeIntervalSince(began)
        candidate = amount
        if diagnostics {
            if trials.count == 10 { trials.removeAll() }
            trials.append(store.data.level-amount)
        }
    }

    private var locked: Bool {
        guard let r = capture.reading else { return false }
        if calibrating {
            guard r.tracked >= 3 else { return false }
            if calibrationKind == "full" { return true }
            guard r.matches else { return false }
            if calibrationKind == "empty" { return true }
            guard let oz = r.remaining, r.stable >= 3 else { return false }
            return abs(Double(oz)/Double(store.data.capacity)-0.5) <= 0.15
        }
        return r.suggestion != nil
    }

    private var trialText: String {
        guard !trials.isEmpty else { return "" }
        let values = trials.map { String($0) }.joined(separator: ", ")
        return "\nScans \(trials.count)/10 • \(values) fl oz"
    }

    private var diagnosticText: String {
        guard let r = frozen ?? capture.reading else { return "Searching • No bottle lock" }
        let confidence = r.strong ? "Strong" : (r.suggestion == nil ? "Checking" : "Review")
        let time = String(format: "%.2f", frozen == nil ? Date().timeIntervalSince(began) : elapsed)
        return "\(r.mode) • \(r.fps) fps • \(r.milliseconds) ms • \(time) s\n\(confidence) • edge \(r.contrast) • stable \(r.stable) • \(r.matches ? "Matched" : "No match")"
    }

    private var instruction: String {
        if calibrating && calibrationKind != "full" {
            let label = calibrationKind == "empty" ? "empty" : "half-full"
            return locked ? "Confirm the \(label) bottle." : "Center the same \(label) bottle upright. Hold still."
        }
        if calibrating { return locked ? "Fill to the shoulder and confirm." : "Center the full bottle upright. Hold still." }
        if let candidate { return "About \(candidate) fl oz remaining" }
        if !manualHint { return "Hold the bottle upright and steady." }
        if manualHint && capture.reading?.remaining == nil { return "No clear waterline yet. Tap Manual to adjust a photo, or keep scanning." }
        guard let r = capture.reading else { return "Center the bottle upright. Fill most of the frame and leave space above and below." }
        guard let amount = r.remaining else { return "Try a plainer background or tap the shutter to adjust manually." }
        if amount >= store.data.level { return "No drop detected. If you refilled, tap Cancel and then Refill." }
        return "Hold still…"
    }

    private func save(_ amount: Int) {
        guard !finished else { return }
        finished = true
        if store.log(amount), let drink = store.data.drinks.last {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            saved(drink)
        }
        finish(nil)
    }
}

private struct ScanInspection: View {
    let still: ScanStill
    let reading: BottleReading
    let level: Int
    let elapsed: Double
    let history: String

    private var report: String {
        let frame = reading.remaining ?? 0
        let result = reading.suggestion ?? frame
        let percent = Int((100 * Double(result) / Double(max(1, reading.profile.capacity))).rounded())
        let check = still.check
        let score = check.score.map { "\($0)/100" } ?? "—"
        let state = check.accepted ? "Used" : "Unused"
        let timing = String(format: "%.2f", elapsed)
        return "\(reading.mode) • \(timing)s • frame \(frame) oz left\nEstimate \(percent)% full • \(result) left • \(level-result) consumed (oz)\nReference \(state) • \(score) • \(check.reason)" + history
    }

    var body: some View {
        VStack(spacing: 4) {
            Text(report).multilineTextAlignment(.center).lineLimit(6).minimumScaleFactor(0.72)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                Text("Outline")
                Text("Full").foregroundStyle(.green)
                Text("Water").foregroundStyle(.cyan)
                Text("Base").foregroundStyle(.red)
            }.bold()
            Image(decorative: still.image, scale: 1, orientation: .up)
                .resizable().scaledToFit()
                .overlay {
                    Canvas { context, size in
                        let points = still.boundary
                        guard points.count == 200 else { return }
                        func point(_ i: Int) -> CGPoint {
                            let p = points[i]
                            return CGPoint(x: p.x * size.width / reading.size.width,
                                           y: p.y * size.height / reading.size.height)
                        }
                        var outline = Path()
                        outline.move(to: point(0))
                        for i in 1..<200 { outline.addLine(to: point(i)) }
                        outline.closeSubpath()
                        context.stroke(outline, with: .color(.white), lineWidth: 1.3)
                        // Volume integrates slices up to, but excluding, row 97.
                        let marks: [(Int, Color)] = [(reading.profile.full, .green), (still.surface, .cyan), (97, .red)]
                        for (row, color) in marks where (0..<100).contains(row) {
                            var line = Path()
                            line.move(to: point(row))
                            line.addLine(to: point(199-row))
                            context.stroke(line, with: .color(.black), lineWidth: 4)
                            context.stroke(line, with: .color(color), lineWidth: 2.5)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }.font(.caption.monospacedDigit()).padding(.horizontal, 6)
    }
}

private struct LiveBottlePreview: UIViewRepresentable {
    let session: AVCaptureSession
    func makeUIView(context: Context) -> BottlePreview {
        let view = BottlePreview()
        view.preview.videoGravity = .resizeAspectFill
        view.preview.session = session
        return view
    }
    func updateUIView(_ view: BottlePreview, context: Context) {}
}

private final class BottleCapture: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate {
    @Published var reading: BottleReading?
    func restart(_ token: Int) {
        reading = nil
        analyzer?.restart(token)
    }
    private var clearReading: Task<Void, Never>?
    private var analyzer: BottleAnalyzer?
    func configure(diagnostics: Bool, capacity: Int, level: Int, reference: BottleReference?) {
        analyzer = BottleAnalyzer(capacity: capacity, level: level, reference: reference, diagnostics: diagnostics) { [weak self] frame in
            guard let self else { return }
            self.reading = frame
            if frame != nil {
                self.clearReading?.cancel()

                self.clearReading = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(850))
                    if !Task.isCancelled { self?.reading = nil }
                }
            }
        }
    }
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "waterline.capture")
    private let output = AVCapturePhotoOutput()
    @Published private(set) var ready = false
    @Published private(set) var problem: String?
    private var completion: ((UIImage?) -> Void)?

    @MainActor func start() async {
        let granted = await AVCaptureDevice.requestAccess(for: .video)
        guard !Task.isCancelled else { return }
        guard granted else {
            problem = "Allow camera access in iPhone Settings to take a bottle photo."
            return
        }
        queue.async { [self] in
            session.beginConfiguration()
            session.sessionPreset = analyzer == nil ? .photo : .hd1280x720
            guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                  let input = try? AVCaptureDeviceInput(device: device),
                  session.canAddInput(input), session.canAddOutput(output) else {
                session.commitConfiguration()
                DispatchQueue.main.async { self.problem = "The camera is unavailable." }
                return
            }
            session.addInput(input)
            session.addOutput(output)
            if let video = analyzer?.video, !session.canAddOutput(video) {
                DispatchQueue.main.async { self.problem = "Live scanning unavailable. Cancel or use the shutter for manual review." }
            }
            if let video = analyzer?.video, session.canAddOutput(video) {
                session.addOutput(video)
                if let connection = video.connection(with: .video), connection.isVideoRotationAngleSupported(0) {
                    connection.videoRotationAngle = 0
                    if connection.isVideoStabilizationSupported,
                       device.activeFormat.isVideoStabilizationModeSupported(.standard) {
                        connection.preferredVideoStabilizationMode = .standard
                    }
                }
            }
            session.commitConfiguration()
            session.startRunning()
            DispatchQueue.main.async { self.ready = true }
        }
    }

    func stop() {
        completion = nil
        queue.async { [self] in if session.isRunning { session.stopRunning() } }
    }

    func takePhoto(_ finish: @escaping (UIImage?) -> Void) {
        guard ready else { return }
        ready = false
        completion = finish
        queue.async { [self] in
            if let connection = output.connection(with: .video), connection.isVideoRotationAngleSupported(90) {
                connection.videoRotationAngle = 90
            }
            output.capturePhoto(with: AVCapturePhotoSettings(), delegate: self)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let image = photo.fileDataRepresentation().flatMap { UIImage(data: $0) }
        DispatchQueue.main.async {
            guard let finish = self.completion else { return }
            self.completion = nil
            if let image, error == nil { finish(image) }
            else { self.ready = true; self.problem = "Couldn’t take that photo. Try again." }
        }
    }
}
struct PhotoReview:View{
    @EnvironmentObject var store:Store
    
    let image:UIImage
    let close:()->Void
    @State private var top=0.15
    @State private var base=0.9
    @State private var surface=0.5
    @State private var feedback=""
    @State private var ready=false
    @State private var hint: ScanHint?
    @State private var detectedBounds: ClosedRange<Double>?
    private var remaining:Int { Int((Double(store.data.capacity)*(base-surface)/(base-top)).rounded()) }
    var body:some View{
        VStack(alignment:.leading,spacing:12){
            Text("Review water level").panelTitle()
            Text("Drag the white lines to the full and empty marks. Drag the yellow line to the water.").foregroundStyle(muted)
            Image(uiImage:image).resizable().aspectRatio(contentMode:.fit)
                .overlay { GeometryReader { g in
                    marker("Full",top,g.size)
                    marker("Empty",base,g.size)
                    marker("Water",surface,g.size)
                }.coordinateSpace(name:"photo") }
            if !feedback.isEmpty {Text(feedback).foregroundStyle(muted)}
            Button("Save drink"){
                guard remaining < store.data.level else {
                    feedback="This reading records 0 fl oz. Move the yellow line to the current water level, or cancel."
                    return
                }
                var confirmed = detectedBounds == (top...base) ? hint : nil
                confirmed?.surface=(surface-top)/(base-top)
                if store.log(remaining,scanHint:confirmed){close()}
                else {feedback=store.message ?? "Couldn’t save this reading. Try again."}
            }.yellowSave().disabled(!ready)
            Button("Cancel"){close()}.buttonStyle(ActionStyle())
        }.padding(21).onAppear{estimate()}
    }
    private func marker(_ name:String,_ fraction:Double,_ size:CGSize)->some View {
        let water=name=="Water"
        let color:Color=water ? .yellow : .white
        // Separate the handles horizontally so all three stay reachable at an overlap.
        let x:CGFloat=name=="Full" ? 0.16 : (water ? 0.50 : 0.84)
        return ZStack {
            Rectangle().fill(color).frame(height:2).shadow(radius:1)
            Text(water ? "\(max(0,store.data.level-remaining)) fl oz drunk" : name)
                .font(.caption.bold()).foregroundStyle(.black).padding(4).background(color,in:Capsule())
                .position(x:size.width*x,y:22)
        }
        .frame(width:size.width,height:44)
        .contentShape(Rectangle().path(in:CGRect(x:0,y:14,width:size.width,height:16)).union(Path(CGRect(x:size.width*x-32,y:0,width:64,height:44))))
        .highPriorityGesture(DragGesture(minimumDistance:0,coordinateSpace:.named("photo")).onChanged{ value in
            let at=min(1,max(0,value.location.y/max(1,size.height)))
            if name=="Full"{top=min(at,base-0.025);surface=max(top,surface)}
            else if water {surface=min(base,max(top,at))}
            else {base=max(at,top+0.025);surface=min(base,surface)}
            feedback=""
        })
        .position(x:size.width/2,y:size.height*fraction)
    }
    private func estimate(){
        defer{ready=true}
        let ratio=360/max(image.size.width,image.size.height)
        let w=max(1,Int(image.size.width*ratio)),h=max(1,Int(image.size.height*ratio))
        let size=CGSize(width:w,height:h)
        let format=UIGraphicsImageRendererFormat();format.scale=1
        let upright=UIGraphicsImageRenderer(size:size,format:format).image{_ in image.draw(in:CGRect(origin:.zero,size:size))}
        var bytes=[UInt8](repeating:0,count:w*h*4)
        guard let cg=upright.cgImage,let url=Bundle.main.url(forResource:"detect",withExtension:"js"),let code=try? String(contentsOf:url,encoding:.utf8),let js=JSContext() else{return}
        let rendered=bytes.withUnsafeMutableBytes{buffer -> Bool in
            guard let ctx=CGContext(data:buffer.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else{return false}
            ctx.draw(cg,in:CGRect(origin:.zero,size:size));return true
        }
        guard rendered else{return}
        js.evaluateScript(code)
        var arguments:[Any] = [bytes,w,h]
        if let prior=store.data.scanHint {
            arguments.append(["profile":prior.profile,"aspect":prior.aspect,"surface":prior.surface] as [String:Any])
        }
        guard let value=js.objectForKeyedSubscript("measureBottle")?.call(withArguments:arguments),let found=value.toDictionary(),let a=found["top"] as? NSNumber,let b=found["base"] as? NSNumber,let y=found["surface"] as? NSNumber,b.doubleValue-a.doubleValue>Double(h)*0.04 else{return}
        top=a.doubleValue/Double(h);base=b.doubleValue/Double(h);surface=min(base,max(top,y.doubleValue/Double(h)))
        detectedBounds = top...base
        if let profile=found["profile"] as? [Int], let aspect=found["aspect"] as? NSNumber {
            hint=ScanHint(profile:profile,aspect:aspect.doubleValue,surface:(surface-top)/(base-top))
        }
    }
}

