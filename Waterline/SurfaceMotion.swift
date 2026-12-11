import Foundation

// All positions are camera rows. Only the short edge history survives a frame.
struct SurfaceMotion {
    private struct Track {
        var row: Int
        var strength: Int
        var steps: [Int] = []
    }
    private var tracks: [Track] = []
    private var previous: [[Int]] = []
    private var lastTime = -Double.infinity

    // Only vertical displacement changes a horizontal line's measured height.
    // Require both sides to support the same translation. Skip motion scoring
    // for blank surroundings, ambiguous patterns, zoom or substantial rotation.
    private func displacement(_ old: [Int], _ new: [Int]) -> Int? {
        guard old.count == new.count, new.count > 80 else { return nil }
        var costs = [Int]()
        var detail = 0
        for y in stride(from: 14, to: new.count-14, by: 2) {
            detail += abs(old[y]-old[y-2])
        }
        guard detail >= 40 else { return nil }
        for shift in -12...12 {
            var cost = 0
            for y in stride(from: 14, to: new.count-14, by: 2) {
                cost += abs(old[y]-new[y+shift])
            }
            costs.append(cost)
        }
        guard let index = costs.indices.min(by: { costs[$0] < costs[$1] }),
              index > 0, index < 24 else { return nil }
        let alternative = costs.indices.filter { abs($0-index) > 2 }.map { costs[$0] }.min()!
        guard costs[index] + max(15, detail/10) < alternative else { return nil }
        return index-12
    }

    mutating func select(scores: [Int], sides: [[Int]], time: Double) -> (row: Int, strength: Int)? {
        var shift: Int?
        if previous.count == 2, sides.count == 2, time > lastTime, time-lastTime < 0.2,
           let left = displacement(previous[0], sides[0]),
           let right = displacement(previous[1], sides[1]), abs(left-right) <= 1 {
            shift = (left+right)/2
        }
        previous = sides
        lastTime = time
        var available = shift == nil ? [] : tracks
        tracks.removeAll(keepingCapacity: true)
        // Preserve build 41's strongest row and first-row tie break.
        let peaks = scores.indices.filter { i in
            scores[i] > 9 && (i == 0 || scores[i] > scores[i-1]) &&
                (i+1 == scores.count || scores[i] >= scores[i+1])
        }.sorted { a,b in scores[a] == scores[b] ? a < b : scores[a] > scores[b] }
        guard let first = peaks.first else { return nil }
        var best = first
        var rank = 0
        for row in peaks {
            if tracks.count == 10 { break }
            if tracks.contains(where: { abs($0.row-row) < 8 }) { continue }
            let strength = scores[row]
            var track = Track(row: row, strength: strength)
            if let delta = shift {
                let matches = available.indices.filter { i in
                    abs(available[i].row+delta-row) <= 12 &&
                    abs(available[i].strength-strength) <= max(8,strength/2)
                }
                if let i = matches.min(by: { abs(available[$0].row+delta-row) < abs(available[$1].row+delta-row) }) {
                    let old = available.remove(at: i)
                    track.steps = Array(old.steps.suffix(6)) + [row-old.row-delta]
                }
            }
            tracks.append(track)
            // An edge must move in both directions relative to the scene.
            let oscillates = track.steps.count >= 3 && track.steps.contains { $0 >= 3 }
                && track.steps.contains { $0 <= -3 }
            let continues = sides.count == 2 && sides.allSatisfy { side in
                guard row >= 5, row+5 < side.count else { return false }
                return ((row-2)...(row+2)).contains { y in
                    abs(side[y+3]-side[y-3]) >= max(12, strength*2/3)
                }
            }
            // Keep measured contrast unchanged for the two-second hold.
            // Outside edges lose only close ties. Motion never counts against a still line.
            let bonus = oscillates && !continues ? min(10, strength/2) : 0
            let value = strength + bonus - (continues ? min(5, strength/5) : 0)
            if value > rank { rank = value; best = row }
        }
        return (best, scores[best])
    }
}
