import Foundation

/// One line of the sign-in log: one server try and its full result or error text.
struct SignInEntry: Identifiable, Codable, Equatable {
    var id: String = UUID().uuidString
    var time: Date
    var stage: String
    var server: String
    var ok: Bool
    var message: String

    var line: String {
        let t = time.formatted(date: .omitted, time: .standard)
        let head = server.isEmpty ? stage : "\(stage) \(server)"
        return "[\(t)] \(head): \(ok ? "OK" : message)"
    }
}

/// Keeps the sign-in log across screens and app launches.
enum SignInLog {
    private static let key = "MailTrack.signInLog"
    private static let limit = 400

    static func load() -> [SignInEntry] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let list = try? JSONDecoder().decode([SignInEntry].self, from: data) else { return [] }
        return list
    }

    static func append(_ entry: SignInEntry) {
        var list = load()
        list.append(entry)
        if list.count > limit { list = Array(list.suffix(limit)) }
        if let data = try? JSONEncoder().encode(list) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }

    static func text(_ list: [SignInEntry]) -> String {
        list.map(\.line).joined(separator: "\n")
    }
}
