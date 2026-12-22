import Foundation

/// What the user agrees to on the sharing page. The server keeps it, with the words they were shown.
struct Consent: Encodable {
    let kinds: [String]
    let allowSend: Bool
    let text: String

    enum CodingKeys: String, CodingKey { case kinds, allowSend = "allow_send", text }

    init(kinds: Set<Kind>, allowSend: Bool, words: Words) {
        self.kinds = Kind.allCases.filter(kinds.contains).map(\.rawValue)
        self.allowSend = allowSend
        text = words.all
    }

    /// The page shows these, so what is recorded is always what was on screen.
    struct Words {
        let destination: String
        let agents = "Agents you approve can read all of it. What they read goes to the company behind them, such as Anthropic or OpenAI."
        let workouts = "With effort, pace, power and cadence"
        let send = "Send workouts to Apple Watch"
        let sendDetail = "Agents can add workouts to your watch"
        let change = "You can change this at any time. Turning something off also deletes it from the server."

        init(server: URL) {
            let runBy = server == Server.cloud ? ", run by the maker of inbeat" : ""
            destination = "What you turn on is copied from Apple Health to \(server.host() ?? "your server")\(runBy). Whoever runs the server can read it."
        }

        var all: String { [destination, agents, "\(Kind.workout.title): \(workouts)", "\(send): \(sendDetail)", change].joined(separator: "\n") }
    }
}
