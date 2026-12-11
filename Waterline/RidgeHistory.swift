import Foundation

struct RidgeHistory: Codable {
    struct Observation: Codable {
        let signature: [Int]
        let detected: Double
        let confirmed: Double
    }
    private var entries: [Observation] = []

    mutating func record(signature: [Int], detected: Double, confirmed: Double) {
        guard signature.count == 24, abs(detected-confirmed) >= 0.045 else { return }
        entries.append(Observation(signature: signature, detected: detected, confirmed: confirmed))
        entries = Array(entries.suffix(32))
    }

    func repeatedRidges(signature: [Int]) -> [Double] {
        guard signature.count == 24 else { return [] }
        let matches = entries.filter { item in
            item.signature.count == 24 && zip(signature,item.signature).reduce(0) { $0 + abs($1.0-$1.1) } <= 24*8
        }
        var ridges: [Double] = []
        for (i,item) in matches.enumerated() {
            for other in matches.prefix(i) where abs(item.detected-other.detected)<0.018
                && abs(item.confirmed-other.confirmed)>0.025 {
                let level = (item.detected+other.detected)/2
                if !ridges.contains(where: { abs($0-level)<0.018 }) { ridges.append(level) }
            }
        }
        return ridges
    }
}
