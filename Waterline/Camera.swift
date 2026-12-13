import SwiftUI
import AVFoundation
import CoreImage

// Coordinates are fractions of the aspect-filled portrait image on screen.
private struct Guide {
    let size: CGSize
    var height: CGFloat { min(size.height - 210, size.width * 1.65) }
    var width: CGFloat { height * 0.42 }
    var bottom: CGFloat { (size.height + height) / 2 - 22 }
    var full: CGFloat { bottom - height * 0.86 }
    func y(_ fraction: CGFloat) -> CGFloat { bottom - fraction * (bottom - full) }
    var outline: Path {
        Path { p in
            let x = size.width / 2, r = width / 2, n = r * 0.49
            let shoulder = full + width * 0.3
            p.move(to: CGPoint(x:x-n,y:full-6))
            p.addCurve(to: CGPoint(x:x-r,y:shoulder), control1: CGPoint(x:x-n,y:shoulder-24), control2: CGPoint(x:x-r,y:full+8))
            p.addLine(to: CGPoint(x:x-r,y:bottom-18))
            p.addQuadCurve(to: CGPoint(x:x-r+18,y:bottom), control: CGPoint(x:x-r,y:bottom))
            p.addLine(to: CGPoint(x:x+r-18,y:bottom))
            p.addQuadCurve(to: CGPoint(x:x+r,y:bottom-18), control: CGPoint(x:x+r,y:bottom))
            p.addLine(to: CGPoint(x:x+r,y:shoulder))
            p.addCurve(to: CGPoint(x:x+n,y:full-6), control1: CGPoint(x:x+r,y:full+8), control2: CGPoint(x:x+n,y:shoulder-24))
            p.addRoundedRect(in: CGRect(x:x-n-4,y:bottom-height,width:2*n+8,height:height*0.14-6), cornerSize: CGSize(width:8,height:8))
        }
    }
}

private struct Frame {
    let signature: [Int]
    let image: CGImage
    let level: CGFloat?
    let depthAssisted: Bool
}

private final class Feed: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureDataOutputSynchronizerDelegate {
    @Published var frame: Frame?
    @Published var error: String?
    @Published private(set) var hasLiDAR = false
    private let session = AVCaptureSession()
    private var synchronizer: AVCaptureDataOutputSynchronizer?
    private var videoOutput: AVCaptureVideoDataOutput?
    private var depthOutput: AVCaptureDepthDataOutput?
    private var useLiDAR = true
    private let queue = DispatchQueue(label:"waterline.guide")
    private let context = CIContext()
    private var priorFraction = 1.0
    private var guide = Guide(size:.zero)
    private var last = -Double.infinity
    private var tracker = LevelTracker()
    private var motion = SurfaceMotion()

    private var history = RidgeHistory()
    private var historyKey = ""
    private var signature: [Int] = []

    func remember(_ frame: Frame, confirmed: CGFloat) {
        guard let detected = frame.level else { return }
        queue.async { [self] in
            history.record(signature: frame.signature, detected: Double(detected), confirmed: Double(confirmed))
            if let data = try? JSONEncoder().encode(history) {
                UserDefaults.standard.set(data, forKey: historyKey)
            }
        }
    }

    @MainActor func start(_ size: CGSize, prior: Double, capacity: Int) async {
        let allowed = await AVCaptureDevice.requestAccess(for:.video)
        guard !Task.isCancelled else { return }
        guard allowed else { error = "Allow camera access in iPhone Settings."; return }
        queue.async { [self] in
            historyKey = "waterline.correctedRidges.v1." + String(capacity)
            if let data = UserDefaults.standard.data(forKey: historyKey),
               let saved = try? JSONDecoder().decode(RidgeHistory.self, from: data) { history = saved }
            priorFraction = prior
            guide = Guide(size:size)
            if let camera = AVCaptureDevice.default(.builtInLiDARDepthCamera, for: .video, position: .back),
               configure(camera, withDepth: true) {
                DispatchQueue.main.async { self.hasLiDAR = true }
            } else {
                guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                      configure(camera, withDepth: false) else { fail(); return }
            }
            session.startRunning()
        }
    }

    private func configure(_ camera: AVCaptureDevice, withDepth: Bool) -> Bool {
        session.beginConfiguration()
        var configured = false
        defer {
            if !configured {
                for output in session.outputs { session.removeOutput(output) }
                for input in session.inputs { session.removeInput(input) }
            }
            session.commitConfiguration()
        }

        guard let input = try? AVCaptureDeviceInput(device: camera),
              session.canAddInput(input) else { return false }
        session.addInput(input)

        if withDepth {
            let formats = camera.formats.filter {
                let width = $0.formatDescription.dimensions.width
                return width >= 640
                    && $0.formatDescription.mediaSubType.rawValue == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
                    && !$0.supportedDepthDataFormats.isEmpty
            }
            let format = formats.min {
                abs($0.formatDescription.dimensions.width - 1280) < abs($1.formatDescription.dimensions.width - 1280)
            }
            guard let format, let depthFormat = format.supportedDepthDataFormats.first(where: {
                let type = $0.formatDescription.mediaSubType.rawValue
                return type == kCVPixelFormatType_DepthFloat16 || type == kCVPixelFormatType_DepthFloat32
            }), session.canSetSessionPreset(.inputPriority) else { return false }
            do {
                try camera.lockForConfiguration()
            } catch {
                return false
            }
            session.sessionPreset = .inputPriority
            camera.activeFormat = format
            camera.activeDepthDataFormat = depthFormat
            camera.unlockForConfiguration()
        } else {
            guard session.canSetSessionPreset(.hd1280x720) else { return false }
            session.sessionPreset = .hd1280x720
        }

        let video = AVCaptureVideoDataOutput()
        video.alwaysDiscardsLateVideoFrames = true
        video.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
        guard session.canAddOutput(video) else { return false }
        session.addOutput(video)
        guard let videoConnection = video.connection(with: .video),
              videoConnection.isVideoRotationAngleSupported(90) else { return false }
        videoConnection.videoRotationAngle = 90

        if withDepth {
            let depth = AVCaptureDepthDataOutput()
            depth.isFilteringEnabled = false
            guard session.canAddOutput(depth) else { return false }
            session.addOutput(depth)
            guard let depthConnection = depth.connection(with: .depthData),
                  depthConnection.isVideoRotationAngleSupported(90) else { return false }
            depthConnection.videoRotationAngle = 90
            let synchronizer = AVCaptureDataOutputSynchronizer(dataOutputs: [video, depth])
            synchronizer.setDelegate(self, queue: queue)
            self.synchronizer = synchronizer
            videoOutput = video
            depthOutput = depth
        } else {
            video.setSampleBufferDelegate(self, queue: queue)
        }
        configured = true
        return true
    }

    func setLiDAR(_ enabled: Bool) {
        queue.async { [self] in
            useLiDAR = enabled
            tracker = LevelTracker()
            motion = SurfaceMotion()
        }
    }

    private func fail() { DispatchQueue.main.async { self.error = "Camera unavailable. Try logging manually." } }
    func running(_ live: Bool) {
        queue.async { [self] in
            tracker = LevelTracker()
            motion = SurfaceMotion()
            last = -Double.infinity
            if live { session.startRunning() } else { session.stopRunning() }
        }
    }
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        process(sampleBuffer, depth: nil)
    }

    func dataOutputSynchronizer(_ synchronizer: AVCaptureDataOutputSynchronizer, didOutput collection: AVCaptureSynchronizedDataCollection) {
        guard let videoOutput, let depthOutput,
              let video = collection.synchronizedData(for: videoOutput) as? AVCaptureSynchronizedSampleBufferData,
              !video.sampleBufferWasDropped else { return }
        let depth = collection.synchronizedData(for: depthOutput) as? AVCaptureSynchronizedDepthData
        process(video.sampleBuffer, depth: useLiDAR && depth?.depthDataWasDropped == false ? depth?.depthData : nil)
    }

    private func process(_ sampleBuffer: CMSampleBuffer, depth: AVDepthData?) {
        let now = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        guard now-last >= 0.049, let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        last = now
        let ci = CIImage(cvPixelBuffer:buffer)
        guard let image = context.createCGImage(ci,from:ci.extent) else { return }
        signature = []
        var depthAssisted = false
        let sample = detect(buffer, depth: depth, depthAssisted: &depthAssisted)
        let level = tracker.update(sample?.level, contrast: sample?.contrast ?? 0, at: now)
        let frame = Frame(signature: signature, image: image, level: level, depthAssisted: depthAssisted)
        DispatchQueue.main.async { self.frame = frame }
    }

    // Score horizontal contrast across independent strips to suppress glare on one side.
    private func detect(_ buffer: CVPixelBuffer, depth: AVDepthData?, depthAssisted: inout Bool) -> (level: CGFloat, contrast: Int)? {
        guard CVPixelBufferLockBaseAddress(buffer,.readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(buffer,.readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer,0) else { return nil }
        let pixels = base.assumingMemoryBound(to:UInt8.self)
        let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer,0)
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
        let scale = min(CGFloat(w)/guide.size.width,CGFloat(h)/guide.size.height)
        func row(_ y: CGFloat) -> Int { h/2 + Int((y-guide.size.height/2)*scale) }
        let top = row(guide.full), bottom = row(guide.bottom)
        let step = Int(guide.width * scale * 0.08)
        guard step > 0, top >= 5, bottom < h-5, bottom-top > 32, step*4 < w/2 else { return nil }
        var profile = [Int](repeating: 0, count: bottom-top)
        var sides = [[Int]]()
        if step*9+2 < w/2 {
            for sign in [-1, 1] {
                var side = [Int]()
                side.reserveCapacity(bottom-top)
                for y in top..<bottom {
                    let center = y*stride + w/2
                    let near = center + sign*step*8
                    let far = center + sign*step*9
                    var total = 0
                    for dx in -2...2 {
                        total += Int(pixels[near+dx]) + Int(pixels[far+dx])
                    }
                    side.append(total/10)
                }
                sides.append(side)
            }
        }
        var lockEvidence = [UInt8](repeating: 0, count: bottom-top)
        let hasChroma = CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
            && CVPixelBufferGetPlaneCount(buffer) == 2
            && CVPixelBufferGetWidthOfPlane(buffer, 1) >= w / 2
            && CVPixelBufferGetHeightOfPlane(buffer, 1) >= (h + 1) / 2
        let uv = hasChroma ? CVPixelBufferGetBaseAddressOfPlane(buffer, 1)?.assumingMemoryBound(to: UInt8.self) : nil
        let uvStride = hasChroma ? CVPixelBufferGetBytesPerRowOfPlane(buffer, 1) : 0
        WLScoreSurfaceWithColor(uv, uvStride, pixels, stride, Int32(w), Int32(top), Int32(bottom), Int32(step),
                       priorFraction, &profile, &lockEvidence)
        if let depth {
            depthAssisted = BottleDepth.downweightBackground(
                depth, imageWidth: w, imageHeight: h, top: top, spacing: step, scores: &profile
            )
        }
        // Identify a similarly aligned cap by its normalized brightness pattern.
        // Flat caps provide too little information for reliable identification.
        let span = bottom-top
        if top > span/9+3 {
            var samples: [Int] = []
            for row in 1...8 {
                let y = top - row*span/80
                for col in -1...1 {
                    let index = y*stride + w/2 + col*step
                    var sum = 0
                    for dy in -1...1 {
                        for dx in -1...1 { sum += Int(pixels[index+dy*stride+dx]) }
                    }
                    samples.append(sum/9)
                }
            }
            if let lo = samples.min(), let hi = samples.max(), hi-lo >= 32 {
                let mean = samples.reduce(0,+)/samples.count
                signature = samples.map { $0-mean }
                for level in history.repeatedRidges(signature: signature) {
                    let center = Int((1-level)*Double(span))
                    let radius = max(1,span/70)
                    for row in max(0,center-radius)...min(span-1,center+radius) {
                        profile[row] -= min(profile[row]/6, 10) * (radius+1-abs(row-center))/(radius+1)
                    }
                }
            }
        }
        guard let selected = motion.select(scores: profile, sides: sides, time: last) else { return nil }
        return (CGFloat(bottom-top-selected.row)/CGFloat(bottom-top), lockEvidence[selected.row] != 0 ? selected.strength : 0)
    }
}

struct GuidedCamera: View {
    @EnvironmentObject var store: Store
    @StateObject private var feed = Feed()
    @State private var photo: Frame?
    @State private var adjusted: CGFloat = 0
    @State private var savedOnce = false
    @State private var lidarEnabled = true
    let close: () -> Void

    var body: some View {
        GeometryReader { proxy in
            let g = Guide(size:proxy.size)
            let x = proxy.size.width/2
            let level = photo == nil ? feed.frame?.level : adjusted
            let remaining = Int((adjusted * CGFloat(store.data.capacity)).rounded())
            let drank = max(0,store.data.level-remaining)
            ZStack {
                Color.black
                if let frame = photo ?? feed.frame {
                    Image(decorative:frame.image,scale:1).resizable().scaledToFill()
                        .frame(width:proxy.size.width,height:proxy.size.height).clipped()
                }
                g.outline.stroke(.white,lineWidth:2).shadow(radius:2)
                Rectangle().fill(.white).frame(width:g.width*0.55,height:2).position(x:x,y:g.full)
                Text("FULL").font(.caption.bold()).padding(5).background(.black.opacity(0.65),in:Capsule())
                    .position(x:x+g.width*0.3+26,y:g.full)
                if let level {
                    Capsule().fill(.yellow).frame(width:g.width+36,height:4)
                        .overlay(alignment:.trailing) { Circle().fill(.yellow).frame(width:20,height:20) }
                        .shadow(radius:2).position(x:x,y:g.y(level))
                }
                if photo != nil {
                    Color.clear.contentShape(Rectangle()).gesture(DragGesture(minimumDistance:0).onChanged { drag in
                        adjusted = min(1,max(0,(g.bottom-drag.location.y)/(g.bottom-g.full)))
                    })
                }
                VStack {
                    HStack {
                        Button("Cancel",action:close)
                        Spacer()
                        if photo == nil && feed.hasLiDAR {
                            Button(lidarEnabled ? "LiDAR On" : "LiDAR Off") {
                                lidarEnabled.toggle()
                                feed.setLiDAR(lidarEnabled)
                            }
                            .accessibilityHint("Switch between depth-assisted and camera-only detection")
                        }
                        if photo != nil {
                            Button("Retake") { feed.frame=nil; photo=nil; feed.running(true) }
                        }
                    }.padding().background(.black.opacity(0.55))
                    Spacer()
                    if let frame = photo ?? feed.frame, feed.hasLiDAR {
                        Text(frame.depthAssisted ? "Depth used" : "Camera only")
                            .font(.caption).padding(5).background(.black.opacity(0.65), in: Capsule())
                    }
                    Text(feed.error ?? (photo == nil ? "Align the base and neck with the outline" : "Drag the yellow line to the water surface"))
                        .font(.subheadline).multilineTextAlignment(.center).padding(8).background(.black.opacity(0.65),in:Capsule())
                    ZStack {
                        if let photo {
                            Button("Drank \(drank) oz") {
                                guard !savedOnce, store.log(remaining) else { return }
                                feed.remember(photo, confirmed: adjusted)
                                savedOnce=true
                                close()
                            }.yellowSave().disabled(drank == 0).opacity(drank == 0 ? 0.65 : 1)
                            .accessibilityHint(photo.level == nil ? "Adjust the line manually" : "Save this drink")
                        } else {
                            Button {
                                guard let frame = feed.frame else { return }
                                adjusted = frame.level ?? CGFloat(store.data.level)/CGFloat(max(1,store.data.capacity))
                                photo=frame
                                feed.running(false)
                            } label: {
                                Circle().fill(.white).frame(width:58,height:58).padding(5).overlay(Circle().stroke(.white,lineWidth:3))
                            }.disabled(feed.frame == nil).accessibilityLabel("Take photo")
                        }
                    }.frame(height:76).padding(.horizontal,24).padding(.bottom,8)
                }
            }.foregroundStyle(.white).tint(.white)
            .task { await feed.start(proxy.size, prior: Double(store.data.level)/Double(max(1, store.data.capacity)), capacity: store.data.capacity) }
            .onDisappear { feed.running(false) }
        }.background(Color.black.ignoresSafeArea())
    }
}
