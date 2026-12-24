import Foundation

struct AppSettings: Codable, Equatable {
    var isMonitoring = true
    var detection = DetectionSettings()
    var playsSound = true
    /// `nil` uses the system default camera.
    var cameraID: String?
    var baseline: Baseline?
}

/// How many times each expression was caught on a given day.
struct DailyCount: Codable, Equatable {
    var day = Calendar.current.startOfDay(for: .now)
    var counts: [Expression: Int] = [:]

    mutating func rollOver() {
        let today = Calendar.current.startOfDay(for: .now)
        if day != today { self = DailyCount(day: today) }
    }
}

extension UserDefaults {
    func decode<Value: Decodable>(_ type: Value.Type, forKey key: String) -> Value? {
        data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    func encode(_ value: some Encodable, forKey key: String) {
        set(try? JSONEncoder().encode(value), forKey: key)
    }
}
