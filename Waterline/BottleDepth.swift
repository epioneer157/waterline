import AVFoundation

enum BottleDepth {
    // A transparent bottle may have sparse returns. Require a foreground object
    // on several rows before treating clear background returns as useful evidence.
    static func downweightBackground(
        _ depth: AVDepthData, imageWidth: Int, imageHeight: Int, top: Int, spacing: Int, scores: inout [Int]
    ) -> Bool {
        let map = depth.converting(toDepthDataType: kCVPixelFormatType_DepthFloat32).depthDataMap
        let width = CVPixelBufferGetWidth(map)
        let height = CVPixelBufferGetHeight(map)
        guard width > 0, height > 0, abs(Double(width) / Double(height) - Double(imageWidth) / Double(imageHeight)) < 0.02,
              CVPixelBufferLockBaseAddress(map, .readOnly) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(map, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(map) else { return false }

        let pixels = base.assumingMemoryBound(to: Float.self)
        let rowPitch = CVPixelBufferGetBytesPerRow(map) / MemoryLayout<Float>.stride
        func distance(_ x: Int, _ y: Int) -> Float? {
            guard (0..<imageWidth).contains(x), (0..<imageHeight).contains(y) else { return nil }
            let value = pixels[(y * height / imageHeight) * rowPitch + x * width / imageWidth]
            return value.isFinite && value > 0 ? value : nil
        }

        let center = imageWidth / 2
        func rowSeparation(_ row: Int) -> Float? {
            let y = top + row
            guard let left = distance(center - 9 * spacing, y),
                  let right = distance(center + 9 * spacing, y),
                  abs(left - right) <= 0.06,
                  let insideLeft = distance(center - 2 * spacing, y),
                  let insideCenter = distance(center, y),
                  let insideRight = distance(center + 2 * spacing, y) else { return nil }
            let background = min(left, right)
            return background - min(insideLeft, insideCenter, insideRight)
        }

        let checkInterval = max(1, scores.count / 12)
        let foregroundRows = stride(from: 0, to: scores.count, by: checkInterval).filter {
            (rowSeparation($0) ?? 0) >= 0.10
        }
        guard foregroundRows.count >= 5 else { return false }

        var used = false
        for row in scores.indices where scores[row] > 0 {
            guard let separation = rowSeparation(row), abs(separation) <= 0.025 else { continue }
            // Keep optical evidence even where LiDAR sees through the bottle.
            let penalty = scores[row] / 5
            scores[row] -= penalty
            used = used || penalty > 0
        }
        return used
    }
}
