import AVFoundation
import Vision
import CoreImage
import SwiftUI
import QuartzCore

struct BottleReference: Codable {
    let capacity: Int
    let aspect: Double
    let widths: [Double]
    let edges: [Double]
    var emptyEdges: [Double]? = nil
    var halfReading: Int? = nil
    let full: Int
}

struct ReferenceCheck {
    let accepted: Bool
    let score: Int?
    let reason: String
    static func compare(_ saved: BottleReference?, capacity: Int, aspect: Double, widths: [Double]) -> Self {
        guard let saved else { return Self(accepted: false, score: nil, reason: "No usable reference") }
        guard saved.capacity == capacity else { return Self(accepted: false, score: nil, reason: "Capacity differs") }
        guard saved.widths.count == 100, saved.edges.count == 100, widths.count == 100 else {
            return Self(accepted: false, score: nil, reason: "Incomplete profile")
        }
        let ratio = abs(saved.aspect-aspect)
        let shape = zip(saved.widths,widths).reduce(0.0) { $0 + abs($1.0-$1.1) }
        let ok = ratio < 0.035 && shape < 6
        let reason = ok ? "Profile matched" : (ratio >= 0.035 ? (shape >= 6 ? "Proportions and shape differ" : "Proportions differ") : "Shape differs")
        // Similarity index, not a probability. The stricter of the two
        // existing normalized gates determines the score.
        let score = Int((100 / (1 + max(ratio/0.035,shape/6))).rounded())
        return Self(accepted: ok, score: score, reason: reason)
    }
}

struct ScanStill {
    let image: CGImage
    let boundary: [CGPoint]
    let surface: Int
    let check: ReferenceCheck
}

struct BottleReading {
    var still: ScanStill? = nil
    let outline: [CGPoint]
    let size: CGSize
    let profile: BottleReference
    let remaining: Int?
    let strong: Bool
    let matches: Bool
    let tracked: Int
    let suggestion: Int?
    let stable: Int
    let mode: String
    let contrast: Int
    var milliseconds = 0
    var fps = 0
    var generation = 0
}

enum BottleMath {
    // Require a compact majority around a measured median, including
    // the latest sample. Never average two competing water surfaces.
    static func suggestion(_ recent: [Int], capacity: Int) -> Int? {
        let frames = Array(recent.suffix(7))
        guard frames.count >= 5, let newest = frames.last else { return nil }
        let sorted = frames.sorted()
        let center = sorted[sorted.count/2]
        let tolerance = min(2, max(1, capacity/48))
        guard abs(newest-center) <= tolerance,
              frames.filter({ abs($0-center) <= tolerance }).count * 4 >= 3 * frames.count,
              frames.filter({ $0 == center }).count >= 2 else { return nil }
        return center
    }

    // Integrate horizontal slices, assuming a circular cross section.
    static func ounces(_ widths: [Double], full: Int, surface: Int, capacity: Int) -> Int {
        func volume(_ start: Int) -> Double {
            widths.dropFirst(start).dropLast(3).reduce(0) { $0 + $1 * $1 }
        }
        let fraction = volume(max(full, surface)) / max(0.001, volume(full))
        return Int((Double(capacity) * fraction).rounded())
    }

    static func peak(_ scores: [Double]) -> (Int, Bool)? {
        guard let i = scores.indices.max(by: { scores[$0] < scores[$1] }),
              scores[i] > 9 else { return nil }
        let other = scores.indices.filter { abs($0-i) > 5 }.map { scores[$0] }.max() ?? 0
        guard scores[i] > other * 1.12 else { return nil }
        return (i, scores[i] > 19 && scores[i] > other * 1.65)
    }
}

enum BottleBoundary {
    struct Shape {
        let top: Int
        let bottom: Int
        var left: [Int]
        var right: [Int]
        let score: Double
    }

    // Find the long, nearly vertical walls of a centered transparent vessel.
    // Coordinates are normalized to the 512-row portrait analysis frame.
    static func walls(_ light: [UInt8], w: Int, h: Int) -> Shape? {
        guard h == 512, w >= 160, light.count == w*h else { return nil }
        struct Line {
            let x: Int
            let slope: Int
            let score: Int
            func at(_ y: Int) -> Int { x+(y-284)*slope/240 }
        }
        func contrast(_ x: Int, _ y: Int) -> Int {
            guard x >= 3, x < w-3 else { return 0 }
            let p = y*w+x
            return min(45, abs(Int(light[p-2])-Int(light[p+2])))
        }
        func find(_ sign: Int) -> Line? {
            var best: Line?
            for distance in 18..<min(122,w/2-4) {
                let x = w/2+sign*distance
                for slope in -22...22 {
                    var score = 0
                    for y in stride(from: 164, to: 404, by: 2) {
                        score += contrast(x+(y-284)*slope/240,y)
                    }
                    if score > (best?.score ?? 2200) { best = Line(x: x, slope: slope, score: score) }
                }
            }
            return best
        }
        guard let l = find(-1), let r = find(1), abs(l.x+r.x-w) < w/5,
              abs(l.slope+r.slope) < 23, abs(l.slope-r.slope) <= 30 else { return nil }
        func supported(_ y: Int) -> Bool {
            var a = 0, b = 0
            for row in y..<(y+16) {
                a += contrast(l.at(row),row)
                b += contrast(r.at(row),row)
            }
            return min(a,b) > 16*11
        }
        guard supported(244) else { return nil }
        var top = 244, bottom = 244
        while top > 28 && (supported(top-8) || supported(top-16) || supported(top-24)) { top -= 8 }
        while bottom < 468 && (supported(bottom+8) || supported(bottom+16) || supported(bottom+24)) { bottom += 8 }
        top += 8
        bottom += 8
        guard bottom-top >= 180, top > 20, bottom < 492,
              (r.x-l.x)*10 < (bottom-top)*7 else { return nil }
        let left = (0..<h).map { l.at($0) }
        let right = (0..<h).map { r.at($0) }
        for y in [top,bottom] {
            guard left[y] > 3, right[y] < w-4, right[y]-left[y] > 30 else { return nil }
        }
        return Shape(top: top, bottom: bottom, left: left, right: right, score: 0)
    }

    static func median(_ values: [Int]) -> Int { values.sorted()[values.count/2] }

    // Arrays use top-down coordinates. Fit a body from many rows before
    // deciding which gaps, stray pixels and foreground objects to discard.
    static func fit(_ mask: [UInt8], light: [UInt8], w: Int, h: Int) -> Shape? {
        var left = [Int](repeating: w, count: h)
        var right = [Int](repeating: -1, count: h)
        for y in 0..<h {
            let row = y*w
            for x in 0..<w where mask[row+x] >= 80 {
                left[y] = min(left[y], x)
                right[y] = x
            }
        }
        let rows = (0..<h).filter { right[$0]-left[$0] > 10 }
        guard rows.count > h/4 else { return nil }
        let core = rows.filter { y in
            (max(0,y-5)...min(h-1,y+5)).filter { right[$0]-left[$0] > 10 }.count >= 6
        }
        guard let top = core.first, let bottom = core.last, top >= 4, bottom < h-4 else { return nil }
        let height = bottom-top
        guard height >= h/3, core.count*4 >= height*3 else { return nil }
        let body = core.filter { (top+height/4...bottom-height/10).contains($0) }
        guard !body.isEmpty else { return nil }
        let l = median(body.map { left[$0] }), r = median(body.map { right[$0] })
        let d = r-l
        guard d >= 34, l > 3, r < w-4, abs(l+r-w) < w/2,
              (0.13...0.72).contains(Double(d)/Double(height)) else { return nil }
        let good = core.filter { y in
            guard left[y] > 2, right[y] < w-3, abs(left[y]+right[y]-l-r) < d/2 else { return false }
            if y < top+height/4 || y > bottom-height/10 { return right[y]-left[y] < d*3/2 }
            return abs(left[y]-l) < d/3 && abs(right[y]-r) < d/3
        }
        guard let start = good.first, let end = good.last, start-top < 9, bottom-end < 9,
              good.count*4 >= height*3 else { return nil }
        for (a,b) in zip(good,good.dropFirst()) where b-a > 1 {
            guard b-a <= height/7 else { return nil }
            for y in (a+1)..<b {
                left[y] = left[a]+(left[b]-left[a])*(y-a)/(b-a)
                right[y] = right[a]+(right[b]-right[a])*(y-a)/(b-a)
            }
        }
        // Refine each side against vertical contrast in the camera image.
        // Require support across neighboring rows to avoid snapping to a label.
        func refine(_ boundary: [Int]) -> [Int] {
            var out = boundary
            for y in start...end {
                let band = max(start,y-3)...min(end,y+3)
                let x = median(Array(boundary[band]))
                let reach = min(10,d/9)
                var best = 8, position = x
                for k in max(3,x-reach)...min(w-4,x+reach) {
                    var sum = 0
                    for row in band {
                        let p = row*w+k
                        sum += abs(Int(light[p-2])-Int(light[p+2]))
                    }
                    let value = sum/band.count - abs(k-x)*2
                    if value > best { best = value; position = k }
                }
                out[y] = position
            }
            var smooth = out
            for y in start...end {
                smooth[y] = median(Array(out[max(start,y-2)...min(end,y+2)]))
            }
            return smooth
        }
        let a = refine(left), b = refine(right)
        guard (start...end).allSatisfy({ b[$0]-a[$0] >= 6 }) else { return nil }
        let score = Double(good.count)/Double(h) - Double(abs(l+r-w))/Double(w)*0.55
        return Shape(top: start, bottom: end, left: a, right: b, score: score)
    }
}

// A second pass for upright, straight-sided bottles with a distinct dark
// closure and a visible foot. Coordinates are top-down, 512 rows high.
enum RimDetector {
    struct Fit {
        let top: Int
        let floor: Int
        let surface: Int?
        let score: Double
    }
    static func find(_ light: [UInt8], w: Int, x: Int, diameter d: Int) -> Fit? {
        guard w > 0, light.count == w*512, d >= 48, d <= 210,
              x-d/2 >= 0, x+d/2 < w else { return nil }
        let columns = (-9...9).map { x + $0*d/24 }
        var prefix = [0]
        for row in 0..<512 {
            let values = columns.map { light[row*w+$0] }.sorted()
            prefix.append(prefix[row]+Int(values[9]))
        }
        func mean(_ start: Int, _ end: Int) -> Double {
            Double(prefix[end]-prefix[start])/Double(end-start)
        }
        var top = 0, foot = 0
        var topScore = 28.0, footScore = 23.0
        for i in 45...210 {
            let change = mean(i,i+10)-mean(i-10,i)
            if change > topScore { top = i; topScore = change }
        }
        guard top > 0 else { return nil }
        for i in max(275,top+145)...484 {
            let change = mean(i+5,i+20)-mean(i-12,i)
            if change > footScore { foot = i; footScore = change }
        }
        // Approximate the recessed bottom above the table contact shadow.
        let floor = foot-d/4
        guard floor-top >= 140, floor-top > d*3/2, floor-top < 5*d else { return nil }
        var peaks = [(Int, Double)]()
        let radii = stride(from: 2, through: min(17,d/7), by: 2)
        let arcs = radii.map { radius in
            (-9...9).map { j -> Int in
                let t = Double(j)/12
                return Int((sqrt(1-t*t)*Double(radius)).rounded())
            }
        }
        for y in (top+d*32/100)..<(floor-d*30/100) {
            // A reflection usually returns to its initial brightness.
            guard mean(y-18,y-10)-mean(y+8,y+16) >= 5 else { continue }
            var best = 0.0
            for arc in arcs {
                var front = [Int](), rear = [Int](), step = [Int]()
                for j in columns.indices {
                    let near = (y+arc[j])*w+columns[j]
                    let far = (y-arc[j])*w+columns[j]
                    front.append(Int(light[near-2*w])-Int(light[near+2*w]))
                    rear.append(abs(Int(light[far-2*w])-Int(light[far+2*w])))
                    step.append(Int(light[far-4*w])-Int(light[near+4*w]))
                }
                let edge = front.sorted()[6], drop = step.sorted()[7]
                guard edge >= 9, drop >= 6, rear.sorted()[7] >= 4 else { continue }
                let value = Double(edge)+0.60*Double(rear.sorted()[7])+0.45*Double(drop)
                best = max(best, value)
            }
            if best > 0 { peaks.append((y,best)) }
        }
        let strongest = peaks.max { $0.1 < $1.1 } ?? (0,0.0)
        let other = peaks.filter { abs($0.0-strongest.0) > max(10,d/7) }.map { $0.1 }.max() ?? 0
        let clear = strongest.1 >= 23 && strongest.1 > other*1.22
        return Fit(top: top, floor: floor, surface: clear ? strongest.0 : nil, score: strongest.1)
    }
}

final class BottleAnalyzer: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let video = AVCaptureVideoDataOutput()
    private let diagnosticMode: Bool
    private let context = CIContext()
    private let worker = DispatchQueue(label: "waterline.vision", qos: .userInitiated)
    private var last = -Double.infinity
    private var samples: [(time: Double, amount: Int)] = []
    private var lastSeen = -Double.infinity
    private var missed = false
    private var previous: BottleReading?
    private var tracker: VNTrackObjectRequest?
    private var sequence = VNSequenceRequestHandler()
    private var generation = 0
    func restart(_ token: Int) {
        worker.async { [weak self] in
            guard let self else { return }
            self.generation = token
            self.previous = nil
            self.tracker = nil
            self.samples.removeAll()
            self.missed = true
        }
    }
    private var refreshed = -Double.infinity
    private let level: Int
    private let capacity: Int
    private let reference: BottleReference?
    private let receive: (BottleReading?) -> Void

    init(capacity: Int, level: Int, reference: BottleReference?, diagnostics: Bool, receive: @escaping (BottleReading?) -> Void) {
        self.level = level
        self.diagnosticMode = diagnostics
        self.capacity = capacity
        self.reference = reference
        self.receive = receive
        super.init()
        video.alwaysDiscardsLateVideoFrames = true
        video.setSampleBufferDelegate(self, queue: worker)
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        guard time - last > 0.085, let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        if time - lastSeen > 0.85 { previous = nil; tracker = nil; samples.removeAll() }
        let interval = time - last
        last = time
        let start = CACurrentMediaTime()
        var result = autoreleasepool { try? analyze(CIImage(cvPixelBuffer: buffer).oriented(.right)) }
        result?.generation = generation
        result?.milliseconds = Int((CACurrentMediaTime()-start)*1000)
        result?.fps = Int((1 / interval).rounded())
        missed = result == nil
        if let result { previous = result; lastSeen = time }
        let frame = result
        DispatchQueue.main.async { self.receive(frame) }
    }

    private func analyze(_ source: CIImage) throws -> BottleReading? {
        let scale = 512 / source.extent.height
        let image = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let w = Int(image.extent.width), h = 512
        func gray(_ input: CIImage) -> [UInt8] {
            var data = [UInt8](repeating: 0, count: w*h)
            data.withUnsafeMutableBytes { bytes in
                context.render(input, toBitmap: bytes.baseAddress!, rowBytes: w,
                               bounds: CGRect(x: 0, y: 0, width: w, height: h),
                               format: .L8, colorSpace: CGColorSpaceCreateDeviceGray())
            }
            var upright = data
            for y in 0..<h {
                let src = (h-1-y)*w
                upright.replaceSubrange(y*w..<(y+1)*w, with: data[src..<(src+w)])
            }
            return upright
        }
        let light = gray(image)
        func offset(_ y: Int) -> Int { y*w }
        func locate(_ frame: CIImage) throws -> BottleBoundary.Shape? {
            let request = VNGenerateForegroundInstanceMaskRequest()
            let handler = VNImageRequestHandler(ciImage: frame, options: [:])
            try handler.perform([request])
            guard let result = request.results?.first else { return nil }
            var shapes: [BottleBoundary.Shape] = []
            for id in result.allInstances.prefix(6) {
                guard let pixels = try? result.generateScaledMaskForImage(forInstances: IndexSet(integer: id), from: handler) else { continue }
                if let shape = BottleBoundary.fit(gray(CIImage(cvPixelBuffer: pixels)), light: light, w: w, h: h) {
                    shapes.append(shape)
                }
            }
            return shapes.max { $0.score < $1.score }
        }
        let walls = BottleBoundary.walls(light, w: w, h: h)
        let wallFit = walls.flatMap { body -> RimDetector.Fit? in
            let row = (body.top+body.bottom)/2
            let x = (body.left[row]+body.right[row])/2
            return RimDetector.find(light, w: w, x: x, diameter: body.right[row]-body.left[row])
        }
        // Validate motion against freshly measured walls. Only a fresh
        // segmentation can establish or renew a tracking session.
        var followed = false
        if wallFit == nil, let tracker, let walls, last-refreshed < 0.60, !missed,
           let prior = previous, prior.tracked >= 2, !prior.strong,
           let old = tracker.inputObservation as? VNDetectedObjectObservation {
            try? sequence.perform([tracker], on: image)
            if let obs = tracker.results?.first as? VNDetectedObjectObservation,
               obs.confidence >= 0.65 {
                let box = obs.boundingBox
                let mid = (walls.top+walls.bottom)/2
                let width = CGFloat(w), height = CGFloat(h)
                let dx = abs(box.midX-old.boundingBox.midX)*width
                let dy = abs(box.midY-old.boundingBox.midY)*height
                if dx < 14 && dy < 14 &&
                    abs(box.minX*width-CGFloat(walls.left[mid])) < 10 &&
                    abs(box.maxX*width-CGFloat(walls.right[mid])) < 10 &&
                    abs((1-box.maxY)*height-CGFloat(walls.top)) < 12 &&
                    abs((1-box.minY)*height-CGFloat(walls.bottom)) < 12 {
                    tracker.inputObservation = obs
                    followed = true
                }
            }
        }
        var shape = (followed || wallFit != nil) ? nil : (try? locate(image))
        if shape == nil && walls == nil {
            let enhanced = image.applyingFilter("CIColorControls", parameters: ["inputContrast": 1.55])
            shape = try? locate(enhanced)
        }
        // If Vision found the lid alone, or the walls include a large cap,
        // measure just the supported body. Never auto-log from walls alone.
        let vision = shape
        if let walls, let mask = shape {
            let y = (walls.top+walls.bottom)/2
            if y < mask.top || y > mask.bottom ||
               abs(mask.left[y]-walls.left[y]) + abs(mask.right[y]-walls.right[y]) < w/7 {
                shape = walls
            }
        } else if shape == nil { shape = walls }
        guard let shape else { return nil }
        let bodyOnly = shape.score == 0
        let backedByMask = vision.map { mask in
            let y = (shape.top+shape.bottom)/2
            return y >= mask.top && y <= mask.bottom &&
                abs(mask.left[y]-shape.left[y])+abs(mask.right[y]-shape.right[y]) < w/12
        } ?? false
        let rim = bodyOnly ? wallFit : nil
        let top = rim?.top ?? shape.top
        let bottom = rim.map { top + (($0.floor-top)*100+48)/97 } ?? shape.bottom
        let left = shape.left, right = shape.right
        guard top >= 4, bottom < h-3, top < bottom,
              [top,bottom].allSatisfy({ left[$0] >= 0 && right[$0] < w && right[$0]-left[$0] > 20 }) else { return nil }
        let height = bottom-top, mid = (top+bottom)/2
        let diameter = right[mid]-left[mid]
        guard diameter > 0, height > 0 else { return nil }
        if !followed {
            tracker = nil
            refreshed = last
            if bodyOnly && backedByMask {
                let box = CGRect(x: CGFloat(left[mid])/CGFloat(w), y: 1-CGFloat(bottom)/CGFloat(h),
                                 width: CGFloat(diameter)/CGFloat(w), height: CGFloat(height)/CGFloat(h))
                sequence = VNSequenceRequestHandler()
                let request = VNTrackObjectRequest(detectedObjectObservation: VNDetectedObjectObservation(boundingBox: box))
                request.trackingLevel = .fast
                tracker = request
            }
        }
        let aspect = Double(diameter)/Double(height)
        var widths = [Double](), a = [CGPoint](), b = [CGPoint]()
        var edges = [Double](repeating: 0, count: 100)
        for i in 0..<100 {
            let y = top + i*height/100
            let l = left[y], r = right[y], d = r-l
            widths.append(Double(d)/Double(diameter))
            a.append(CGPoint(x: l, y: y))
            b.append(CGPoint(x: r, y: y))
            guard i >= 5, i < 96 else { continue }
            // Compare broad horizontal transitions across the bottle interior.
            var contrasts = [Double]()
            for j in 2...10 {
                let x = l+j*d/12
                let above = Int(light[offset(y-2)+x]) + Int(light[offset(y-3)+x])
                let below = Int(light[offset(y+2)+x]) + Int(light[offset(y+3)+x])
                contrasts.append(Double(abs(above-below))/2)
            }
            edges[i] = contrasts.sorted()[3]
        }
        let check = ReferenceCheck.compare(reference, capacity: capacity, aspect: aspect, widths: widths)
        let matches = check.accepted
        let ref = matches ? reference : nil
        let shoulder = bodyOnly ? 0 : ((5...35).first { i in
            widths[i..<(i+7)].allSatisfy { $0 > 0.94 }
        } ?? 12)
        let full = rim == nil ? (ref?.full ?? shoulder) : 0
        let profile = BottleReference(capacity: capacity, aspect: aspect, widths: widths, edges: edges, full: full)
        var originalScores = edges
        var scores = edges
        for i in 0..<100 {
            if i < max(2,full+2) || i > 93 { originalScores[i] = 0; scores[i] = 0; continue }
            if let ref {
                var fixed = ref.edges[(i-2)...(i+2)].max() ?? 0
                originalScores[i] = max(0, edges[i]-fixed)
                if let empty = ref.emptyEdges, empty.count == 100 {
                    fixed = max(fixed, empty[(i-1)...(i+1)].max() ?? 0)
                }
                scores[i] = max(0, edges[i]-fixed)
            }
        }
        func estimate(_ index: Int) -> Int {
            let raw: Int
            if let rim, let surface = rim.surface {
                let fraction = Double(rim.floor-surface)/Double(rim.floor-rim.top)
                raw = Int((fraction*Double(capacity)).rounded())
            } else {
                raw = BottleMath.ounces(ref?.widths ?? widths, full: full, surface: index, capacity: capacity)
            }
            guard let half = ref?.halfReading, half > 0, half < capacity else { return raw }
            let ratio = raw <= half ? Double(raw)/Double(half) : 1 + Double(raw-half)/Double(capacity-half)
            return Int((Double(capacity)*ratio/2).rounded())
        }
        var peak = BottleMath.peak(scores)
        // Resolve ambiguous reflections only for a user-reviewed estimate.
        if peak == nil, level < capacity {
            var ranked = scores
            for i in ranked.indices where ranked[i] > 0 && estimate(i) > level {
                ranked[i] *= 0.7
            }
            if let best = BottleMath.peak(ranked), estimate(best.0) < level {
                peak = (best.0, false)
            }
        }
        // Two similarly prominent transitions may be the front and back
        // of the water surface. Only suggest their midpoint for review.
        if peak == nil, bodyOnly, let first = scores.indices.max(by: { scores[$0] < scores[$1] }),
           scores[first] > 25 {
            let others = scores.indices.filter { abs($0-first) > 5 }
            if let second = others.max(by: { scores[$0] < scores[$1] }),
               abs(second-first) <= 16, scores[second] > scores[first]*0.88 {
                peak = ((first+second)/2, false)
            }
        }
        if let rim {
            // Use the actual neck and floor for straight bottles. A weak or
            // competing pair of arcs must not fall through to a table edge.
            peak = rim.surface.map { (min(96,max(1,(($0-top)*100+height/2)/height)), false) }
        }
        let remaining = peak.map { estimate($0.0) }
        let baseline = BottleMath.peak(originalScores)
        let strong = peak?.1 == true && matches && backedByMask &&
            baseline?.1 == true && baseline?.0 == peak?.0 &&
            remaining == peak.map({ BottleMath.ounces(ref?.widths ?? widths, full: full, surface: $0.0, capacity: capacity) })
        var stable = 1, tracked = 1
        var outline = a + Array(b.reversed())
        if let prior = previous, abs(prior.profile.aspect-aspect) < 0.065,
           abs(prior.outline[50].x-a[50].x) < 16, abs(prior.outline[50].y-a[50].y) < 16,
           abs(prior.outline[0].y-a[0].y) < 18, abs(prior.outline[99].y-a[99].y) < 18 {
            tracked = missed ? 1 : prior.tracked+1
            for i in outline.indices {
                let old = prior.outline[i], new = outline[i]
                let delta = max(abs(new.x-old.x), abs(new.y-old.y))
                let weight: CGFloat = delta < 2 ? 0 : (delta < 7 ? 0.20 : 0.65)
                outline[i] = CGPoint(x: old.x+(new.x-old.x)*weight, y: old.y+(new.y-old.y)*weight)
            }
            if !missed && abs(prior.profile.aspect-aspect) < 0.04 && prior.remaining == remaining && prior.strong == strong {
                stable = prior.stable+1
            }
        } else {
            // Keep independent measurement evidence through small changes
            // of the detected lid boundary, but discard it on a scene change.
            if let prior = previous {
                let shift = abs(prior.outline[50].x-a[50].x)
                let baseShift = abs(prior.outline[99].y-a[99].y)
                let oldWidth = prior.outline[149].x-prior.outline[50].x
                if shift > 20 || baseShift > 24 || abs(oldWidth-CGFloat(diameter)) > 12 {
                    samples.removeAll()
                }
            } else { samples.removeAll() }
        }
        if let previous, (previous.mode == "Rim") != (rim != nil) { samples.removeAll() }
        samples.removeAll { last-$0.time > 1.8 }
        if let remaining { samples.append((last, remaining)) }
        let suggestion = remaining == nil ? nil : BottleMath.suggestion(samples.map { $0.amount }, capacity: capacity)
        let measurementMode = rim != nil ? "Rim" : (followed ? "Tracking" : (backedByMask ? "Vision" : "Walls"))
        let strength = Int(rim?.score ?? scores.max() ?? 0)
        var result = BottleReading(outline: outline, size: CGSize(width: w, height: h),
                             profile: profile, remaining: remaining, strong: strong, matches: matches, tracked: tracked, suggestion: suggestion, stable: stable, mode: measurementMode, contrast: strength)
        if diagnosticMode, let suggestion, suggestion < level, let peak,
           let still = context.createCGImage(image, from: CGRect(x: 0, y: 0, width: w, height: h)) {
            let report = rim != nil && matches && ref?.halfReading == nil
                ? ReferenceCheck(accepted: false, score: check.score, reason: "Matched • rim geometry")
                : check
            result.still = ScanStill(image: still, boundary: a + Array(b.reversed()), surface: peak.0, check: report)
        }
        return result
    }
}
