import Foundation

/// What you've listened to, for the hub's stats column. Counted from when this was added
/// (2026-12-13); nothing earlier is estimated.
final class ListeningStats: ObservableObject {
    static let shared = ListeningStats()

    @Published private(set) var repliesHeard: Int
    @Published private(set) var secondsListened: Double
    @Published private(set) var listeningDays: Set<String>

    private let d = UserDefaults.standard
    private static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private init() {
        repliesHeard = d.integer(forKey: "stats.repliesHeard")
        secondsListened = d.double(forKey: "stats.secondsListened")
        listeningDays = Set(d.stringArray(forKey: "stats.days") ?? [])
    }

    func replyFinished() {
        repliesHeard += 1
        d.set(repliesHeard, forKey: "stats.repliesHeard")
    }

    /// Called once a second while something is playing.
    func listened(seconds: Double) {
        secondsListened += seconds
        let today = Self.dayFormat.string(from: Date())
        if !listeningDays.contains(today) {
            listeningDays.insert(today)
            d.set(Array(listeningDays), forKey: "stats.days")
        }
        // Save every 10 seconds rather than every tick.
        if Int(secondsListened) % 10 == 0 { d.set(secondsListened, forKey: "stats.secondsListened") }
    }

    func flush() { d.set(secondsListened, forKey: "stats.secondsListened") }

    var minutesListened: Int { Int(secondsListened / 60) }

    /// Consecutive days with listening, ending today (or yesterday, so the streak survives
    /// until you've had a chance to listen today).
    var streak: Int {
        let cal = Calendar.current
        var day = Date()
        if !listeningDays.contains(Self.dayFormat.string(from: day)) {
            day = cal.date(byAdding: .day, value: -1, to: day)!
        }
        var count = 0
        while listeningDays.contains(Self.dayFormat.string(from: day)) {
            count += 1
            day = cal.date(byAdding: .day, value: -1, to: day)!
        }
        return count
    }
}
