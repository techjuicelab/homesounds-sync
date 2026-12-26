import Foundation

/// The primary slot uses the original defaults keys so calibrated v0.2 devices survive upgrades.
struct Tuning {
    enum Slot: String, CaseIterable { case a = "A", b = "B" }
    static let maximum = 20_000
    private let defaults: UserDefaults
    private var first: [String: Double]
    private var second: [String: Double]
    private var volumes: [String: Double]
    private var slots: [String: String]
    private let initial: Double
    private(set) var enabled: Set<String>

    init(_ defaults: UserDefaults) {
        self.defaults = defaults
        first = defaults.dictionary(forKey: "localDelayMsByUID") as? [String: Double] ?? [:]
        second = defaults.dictionary(forKey: "secondDelayMsByUID") as? [String: Double] ?? [:]
        volumes = defaults.dictionary(forKey: "localGainByUID") as? [String: Double] ?? [:]
        slots = defaults.dictionary(forKey: "tuningSlots") as? [String: String] ?? [:]
        enabled = Set(defaults.stringArray(forKey: "enabledLocalUIDs") ?? [])
        initial = Self.clamped(defaults.object(forKey: "delayMs") as? Double ?? 2000)
    }

    static func clamped(_ value: Double) -> Double {
        value.isFinite ? min(Double(maximum), max(0, value)) : 2000
    }
    func slot(_ id: String) -> Slot { slots[id] == "B" ? .b : .a }
    func delay(_ id: String, at choice: Slot? = nil) -> Double {
        let base = first[id] ?? initial
        return Self.clamped((choice ?? slot(id)) == .a ? base : second[id] ?? base)
    }
    func gain(_ id: String) -> Double { min(150, max(0, volumes[id] ?? 100)) }
    mutating func select(_ id: String, on: Bool) {
        if on { enabled.insert(id) } else { enabled.remove(id) }
        defaults.set(enabled.sorted(), forKey: "enabledLocalUIDs")
    }
    mutating func setSlot(_ choice: Slot, for id: String) {
        if choice == .b && second[id] == nil {
            second[id] = delay(id, at: .a)
            defaults.set(second, forKey: "secondDelayMsByUID")
        }
        slots[id] = choice.rawValue
        defaults.set(slots, forKey: "tuningSlots")
    }
    mutating func setDelay(_ value: Double, for id: String) {
        let ms = Self.clamped(value).rounded()
        if slot(id) == .a {
            first[id] = ms
            defaults.set(first, forKey: "localDelayMsByUID")
        } else {
            second[id] = ms
            defaults.set(second, forKey: "secondDelayMsByUID")
        }
    }
    mutating func setGain(_ value: Double, for id: String) {
        guard value.isFinite else { return }
        volumes[id] = min(150, max(0, value))
        defaults.set(volumes, forKey: "localGainByUID")
    }
}
