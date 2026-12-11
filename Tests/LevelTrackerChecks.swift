var tracker = LevelTracker()
for i in 0..<6 {
    _ = tracker.update(0.5, contrast: 12, at: Double(i)/10)
}
precondition(tracker.update(nil, contrast: 0, at: 0.6) == nil)
for (i, value) in [0.62, 0.625, 0.1, 0.625, 0.63].enumerated() {
    _ = tracker.update(CGFloat(value), contrast: 20, at: 1.6 + Double(i)/10)
}
precondition(tracker.update(nil, contrast: 0, at: 2.1) == 0.625)
precondition(tracker.update(0.2, contrast: 40, at: 3.999) == 0.625)
precondition(tracker.update(0.2, contrast: 40, at: 4) == 0.2)
precondition(tracker.update(nil, contrast: 0, at: 4.1) == nil)
