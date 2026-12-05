import ActivityKit
import Foundation

/// A kitchen timer on the Lock Screen and in the Dynamic Island. The app starts one with each
/// timer and ends it when the timer is stopped; the countdown itself runs on the system's clock,
/// so it keeps going with the app closed.
nonisolated struct CookTimerAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable, Sendable {
        let ends: Date
        /// Set by the app once it sees the timer has run out. The activity is also stale by then,
        /// but the system can take a while to redraw it as such.
        var done = false

        init(ends: Date, done: Bool = false) {
            self.ends = ends
            self.done = done
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            ends = try c.decode(Date.self, forKey: .ends)
            done = try c.decodeIfPresent(Bool.self, forKey: .done) ?? false
        }
    }

    /// The app's own id for the timer, so a relaunched app can pick its timers up again.
    let timerId: UUID
    /// Short, like "Step 4".
    let label: String
    let recipe: String?
    let started: Date
}
