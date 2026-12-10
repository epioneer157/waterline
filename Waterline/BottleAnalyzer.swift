import AVFoundation
import Vision
import CoreImage
import SwiftUI

struct BottleReference: Codable {
    let capacity: Int
    let aspect: Double
    let widths: [Double]
    let edges: [Double]
    let full: Int
}

struct BottleReading {
    let outline: [CGPoint]
    let size: CGSize
    let profile: BottleReference
    let remaining: Int?
    let strong: Bool
    let matches: Bool
    let stable: Int
}

enum BottleMath {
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

final class BottleAnalyzer: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let video = AVCaptureVideoDataOutput()
    private let context = CIContext()
    private let worker = DispatchQueue(label: "waterline.vision", qos: .userInitiated)
    private var last = -Double.infinity
    private var previous: BottleReading?
    private let capacity: Int
    private let reference: BottleReference?
    private let receive: (BottleReading?) -> Void

    init(capacity: Int, reference: BottleReference?, receive: @escaping (BottleReading?) -> Void) {
        self.capacity = capacity
        self.reference = reference
        self.receive = receive
        super.init()
        video.alwaysDiscardsLateVideoFrames = true
        video.setSampleBufferDelegate(self, queue: worker)
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        guard time - last > 0.24, let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        if time - last > 1.5 { previous = nil }
        last = time
        let result = autoreleasepool { try? analyze(CIImage(cvPixelBuffer: buffer).oriented(.right)) }
        previous = result
        DispatchQueue.main.async { self.receive(result) }
    }

    private func analyze(_ source: CIImage) throws -> BottleReading? {
        let scale = 512 / source.extent.height
        let image = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let w = Int(image.extent.width), h = 512
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(ciImage: image, options: [:])
        try handler.perform([request])
        guard let mask = request.results?.first, mask.allInstances.count == 1 else { return nil }
        let pixels = try mask.generateScaledMaskForImage(forInstances: mask.allInstances, from: handler)
        func gray(_ input: CIImage) -> [UInt8] {
            var data = [UInt8](repeating: 0, count: w*h)
            data.withUnsafeMutableBytes { bytes in
                context.render(input, toBitmap: bytes.baseAddress!, rowBytes: w,
                               bounds: CGRect(x: 0, y: 0, width: w, height: h),
                               format: .L8, colorSpace: CGColorSpaceCreateDeviceGray())
            }
            return data
        }
        let alpha = gray(CIImage(cvPixelBuffer: pixels))
        let light = gray(image)
        // CI bitmap rows run from bottom to top.
        func offset(_ y: Int) -> Int { (h-1-y)*w }
        var left = [Int](repeating: w, count: h)
        var right = [Int](repeating: -1, count: h)
        for y in 0..<h {
            let row = offset(y)
            for x in 0..<w where alpha[row+x] > 128 {
                left[y] = min(left[y], x)
                right[y] = x
            }
        }
        let rows = (0..<h).filter { right[$0]-left[$0] > 12 }
        guard let top = rows.first, let bottom = rows.last, top > 5, bottom < h-6,
              bottom-top > 210, rows.count == bottom-top+1 else { return nil }
        let height = bottom-top
        let mid = (top+bottom)/2
        let diameter = right[mid]-left[mid]
        let aspect = Double(diameter)/Double(height)
        guard (0.16...0.65).contains(aspect), abs(left[mid]+right[mid]-w) < w/3 else { return nil }
        var widths = [Double](), a = [CGPoint](), b = [CGPoint]()
        var edges = [Double](repeating: 0, count: 100)
        for i in 0..<100 {
            let y = top + i*height/100
            let l = left[y], r = right[y], d = r-l
            guard l > 3, r < w-4 else { return nil }
            if (25...90).contains(i) {
                guard abs(l+r-left[mid]-right[mid]) < diameter/4,
                      abs(d-diameter) < diameter/3 else { return nil }
            }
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
        let matches = reference.map { ref in
            ref.capacity == capacity && abs(ref.aspect-aspect) < 0.035 &&
            ref.widths.count == 100 && ref.edges.count == 100 &&
            zip(ref.widths,widths).reduce(0.0) { $0 + abs($1.0-$1.1) } < 6
        } ?? false
        let ref = matches ? reference : nil
        let shoulder = (5...30).first { widths[$0] > 0.88 } ?? 12
        let full = ref?.full ?? shoulder
        let profile = BottleReference(capacity: capacity, aspect: aspect, widths: widths, edges: edges, full: full)
        var scores = edges
        for i in 0..<100 {
            if i < full+2 || i > 93 { scores[i] = 0; continue }
            if let ref {
                let fixed = ref.edges[(i-2)...(i+2)].max() ?? 0
                scores[i] = max(0, edges[i]-fixed)
            }
        }
        let peak = BottleMath.peak(scores)
        let remaining = peak.map { BottleMath.ounces(ref?.widths ?? widths, full: full, surface: $0.0, capacity: capacity) }
        let strong = peak?.1 == true && matches
        var stable = 1
        if let prior = previous, prior.remaining == remaining, prior.strong == strong,
           abs(prior.profile.aspect-aspect) < 0.02,
           abs(prior.outline[50].x-a[50].x) < 12, abs(prior.outline[50].y-a[50].y) < 12 {
            stable = prior.stable+1
        }
        return BottleReading(outline: a + Array(b.reversed()), size: CGSize(width: w, height: h),
                             profile: profile, remaining: remaining, strong: strong, matches: matches, stable: stable)
    }
}
