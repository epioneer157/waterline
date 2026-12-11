import Foundation

struct LevelTracker {
    private var recent: [(time: Double, level: CGFloat?)] = []
    private var hold: (level: CGFloat, until: Double)?

    mutating func update(_ level: CGFloat?, contrast: Int, at time: Double) -> CGFloat? {
        if let hold, time < hold.until { return hold.level }
        hold = nil
        // The detector's score already requires agreement across five of seven strips.
        recent.removeAll { time - $0.time > 0.45 }
        if recent.count == 5 { recent.removeFirst() }
        recent.append((time, contrast >= 16 ? level : nil))
        let strong = recent.compactMap { $0.level }.sorted()
        guard strong.count >= 4 else { return level }
        for start in 0...(strong.count - 4) {
            if strong[start + 3] - strong[start] <= 0.015 {
                let median = (strong[start + 1] + strong[start + 2]) / 2
                hold = (median, time + 2)
                recent.removeAll()
                return median
            }
        }
        return level
    }
}
