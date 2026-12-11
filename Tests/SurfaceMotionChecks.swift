func scene(_ shift: Int, background: Bool = false) -> [[Int]] {
    let side = (0..<400).map { y -> Int in
        let row = y-shift
        if background && row >= 280 { return 160 }
        return (40..<80).contains(row) || (305..<350).contains(row) ? 90 : 30
    }
    return [side, side]
}
func profile(_ row: Int, shift: Int = 0, fixed: Int = 23) -> [Int] {
    var scores = [Int](repeating: 0, count: 400)
    scores[row+shift] = 20
    scores[280+shift] = fixed
    return scores
}
var motion = SurfaceMotion()
for i in 0..<20 {
    let shift = [0,4,-2,3][i%4]
    let result = motion.select(scores: profile(150,shift: shift), sides: scene(shift), time: Double(i)/15)
    precondition(result?.row == 280+shift)
}
var slosh = SurfaceMotion()
for (i,row) in [150,155,151,147,150,150].enumerated() {
    let shift = [0,3,2,5,4,3][i]
    let result = slosh.select(scores: profile(row,shift: shift), sides: scene(shift), time: Double(i)/15)
    if i >= 3 { precondition(result?.row == row+shift && result?.strength == 20) }
}
precondition(slosh.select(scores: profile(150), sides: scene(0), time: 2)?.row == 280)
precondition(slosh.select(scores: profile(150), sides: scene(0,background:true), time: 3)?.row == 150)
precondition(slosh.select(scores: profile(150,fixed:60), sides: scene(0,background:true), time: 4)?.row == 280)
precondition(slosh.select(scores: [Int](repeating:0,count:400), sides: [], time: 5) == nil)
for i in 0..<100 {
    let scores = (0..<400).map { ($0*17+i*13)%63 }
    let baseline = scores.firstIndex(of:scores.max()!)
    precondition(slosh.select(scores:scores, sides:[], time:6+Double(i)/15)?.row == baseline)
}
