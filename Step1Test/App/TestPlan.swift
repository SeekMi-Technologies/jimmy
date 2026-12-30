/// A fixed plan that produces every kind of cue. It repeats after the last set.
enum TestPlan {
    private static let sets: [(exercise: String, set: Int, kilos: Int?)] = [
        ("Pull-Up", 1, 10), ("Pull-Up", 2, 10), ("Pull-Up", 3, 15),
        ("Push-Up", 1, nil), ("Push-Up", 2, nil),
    ]

    static var cues: [String] { sets.indices.map(cue(at:)) }

    static func cue(at index: Int) -> String {
        let next = sets[index % sets.count]
        let weight = next.kilos.map { ", \($0) kilos" } ?? ""
        if next.set == 1 { return "\(next.exercise)\(weight)." }
        let previous = sets[index % sets.count - 1]
        return "Set \(next.set)\(next.kilos == previous.kilos ? "" : weight)."
    }

    static func label(at index: Int) -> String {
        let next = sets[index % sets.count]
        return "\(next.exercise), set \(next.set)" + (next.kilos.map { ", \($0) kg" } ?? "")
    }
}
