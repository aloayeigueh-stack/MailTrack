import Foundation

struct IMAPLine {
    let text: String
    let literal: Data?
}

/// A small IMAP client over implicit TLS (port 993): login, read the inbox,
/// read one message, find the Sent mailbox.
final class IMAPSession {
    private let host: String
    private let port: Int
    private let connectTimeout: TimeInterval
    private var sock: LineSocket?
    private var tagN = 0

    init(host: String, port: Int, timeout: TimeInterval = 30) {
        self.host = host
        self.port = port
        self.connectTimeout = timeout
    }

    func open() throws {
        // Port 993 is implicit TLS. Port 143 starts plain and switches with STARTTLS.
        let useStartTLS = port == 143
        let s = try LineSocket(host: host, port: port, implicitTLS: !useStartTLS, timeout: connectTimeout)
        sock = s
        let greeting = try s.readLine()
        guard greeting.hasPrefix("* OK") || greeting.hasPrefix("* PREAUTH") else {
            throw MailError.protocolError("The IMAP server refused the connection: \(greeting)")
        }
        if useStartTLS {
            let tag = nextTag()
            try s.write("\(tag) STARTTLS\r\n")
            let answer = try s.readLine()
            guard answer.hasPrefix(tag + " OK") else {
                throw MailError.protocolError("The IMAP server did not accept STARTTLS: \(answer)")
            }
            s.startTLS()
        }
    }

    func close() {
        if sock != nil {
            _ = try? send("LOGOUT")
        }
        sock?.close()
        sock = nil
    }

    private func quote(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    private func nextTag() -> String {
        tagN += 1
        return "mt\(tagN)"
    }

    private func send(_ command: String) throws -> [IMAPLine] {
        guard let s = sock else { throw MailError.connection("Not connected.") }
        let tag = nextTag()
        try s.write("\(tag) \(command)\r\n")
        var lines: [IMAPLine] = []
        let deadline = Date().addingTimeInterval(180)
        while true {
            let remaining = max(1, deadline.timeIntervalSinceNow)
            let lineText = try s.readLine(timeout: remaining)
            var literal: Data? = nil
            if let n = IMAPSession.literalSize(atEndOf: lineText) {
                literal = try s.readExact(n, timeout: max(5, deadline.timeIntervalSinceNow))
            }
            lines.append(IMAPLine(text: lineText, literal: literal))
            if lineText.hasPrefix(tag + " ") { break }
            if Date() > deadline { throw MailError.connection("The IMAP server took too long.") }
        }
        let last = lines.last?.text ?? ""
        // The tagged answer is "<tag> OK ...", "<tag> NO ..." or "<tag> BAD ...".
        // Take the status word after the tag and the space; do not count into it.
        let rest = last.hasPrefix(tag + " ") ? String(last.dropFirst(tag.count + 1)) : ""
        let status = String(rest.prefix(while: { $0 != " " }))
        if status != "OK" {
            let msg = String(rest.dropFirst(min(rest.count, status.count))).trimmingCharacters(in: .whitespaces)
            let upper = command.uppercased()
            if upper.hasPrefix("LOGIN") || upper.hasPrefix("AUTHENTICATE") {
                throw MailError.auth("Sign-in failed: \(msg) Check your email and password. Many providers need an app password for mail apps.")
            }
            throw MailError.protocolError("The mail server said: \(msg)")
        }
        return lines
    }

    static func literalSize(atEndOf line: String) -> Int? {
        guard line.hasSuffix("}") else { return nil }
        guard let open = line.lastIndex(of: "{") else { return nil }
        let inner = line[line.index(after: open)..<line.index(before: line.endIndex)]
        let digits = inner.hasSuffix("+") ? String(inner.dropLast()) : String(inner)
        guard let n = Int(digits), n >= 0 else { return nil }
        return n
    }

    func login(email: String, password: String) throws {
        _ = try send("LOGIN \(quote(email)) \(quote(password))")
    }

    func select(_ mailbox: String) throws -> (exists: Int, uidNext: Int?) {
        let lines = try send("SELECT \(quote(mailbox))")
        var exists = 0
        var uidNext: Int? = nil
        for l in lines {
            if let m = IMAPSession.groups(#"\* (\d+) EXISTS"#, l.text), let n = Int(m[0]) { exists = n }
            if let m = IMAPSession.groups(#"\[UIDNEXT (\d+)\]"#, l.text), let n = Int(m[0]) { uidNext = n }
        }
        return (exists, uidNext)
    }

    func fetchSummaries(limit: Int = 50) throws -> [MailSummary] {
        let sel = try select("INBOX")
        if sel.exists == 0 { return [] }
        let next = sel.uidNext ?? sel.exists + 1
        let start = max(1, next - limit)
        let lines = try send("UID FETCH \(start):* (UID FLAGS INTERNALDATE BODY.PEEK[HEADER.FIELDS (FROM TO SUBJECT DATE)])")
        var out: [MailSummary] = []
        for l in lines {
            guard l.text.range(of: #"^\* \d+ FETCH \("#, options: .regularExpression) != nil else { continue }
            guard let uidG = IMAPSession.groups(#"\bUID (\d+)"#, l.text), let uid = Int(uidG[0]) else { continue }
            let seen = l.text.contains("\\Seen")
            let headerText = l.literal.map { String(data: $0, encoding: .utf8) ?? String(data: $0, encoding: .isoLatin1) ?? "" } ?? ""
            let headers = MIME.parseHeaderBlock(headerText)
            let from = MIME.decodeHeader(headers["from"] ?? "")
            let to = MIME.decodeHeader(headers["to"] ?? "")
            let subject = MIME.decodeHeader(headers["subject"] ?? "")
            var date = Date()
            if let d = MIME.parseDate(headers["date"] ?? "") {
                date = d
            } else if let idG = IMAPSession.groups(#"INTERNALDATE "([^"]+)""#, l.text), let d = MIME.parseDate(idG[0]) {
                date = d
            }
            out.append(MailSummary(
                uid: uid,
                from: from,
                to: to,
                subject: subject.isEmpty ? "(no subject)" : subject,
                date: date,
                seen: seen
            ))
        }
        return out.sorted { $0.uid > $1.uid }
    }

    func fetchMessage(uid: Int) throws -> MailBody {
        _ = try select("INBOX")
        let lines = try send("UID FETCH \(uid) (BODY.PEEK[])")
        var raw: Data? = nil
        for l in lines {
            if l.text.contains("FETCH (") && l.literal != nil {
                raw = l.literal
                break
            }
        }
        guard let data = raw else { throw MailError.protocolError("The message could not be loaded.") }
        _ = try? send("UID STORE \(uid) +FLAGS (\\Seen)")
        return MIME.parse(data)
    }

    static func groups(_ pattern: String, _ text: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = text as NSString
        guard let m = re.firstMatch(in: text, options: [], range: NSRange(location: 0, length: ns.length)) else { return nil }
        var out: [String] = []
        for i in 1..<m.numberOfRanges {
            let r = m.range(at: i)
            if r.location == NSNotFound || r.location + r.length > ns.length {
                out.append("")
            } else {
                out.append(ns.substring(with: r))
            }
        }
        return out
    }
}

/// Entry points the app calls from a background task.
enum MailService {
    static func testInbox(_ acc: Account, password: String, timeout: TimeInterval = 30) throws -> Int {
        let s = IMAPSession(host: acc.imapHost, port: acc.imapPort, timeout: timeout)
        try s.open()
        defer { s.close() }
        try s.login(email: acc.email, password: password)
        let sel = try s.select("INBOX")
        return sel.exists
    }

    static func fetchInbox(_ acc: Account, password: String) throws -> [MailSummary] {
        let s = IMAPSession(host: acc.imapHost, port: acc.imapPort)
        try s.open()
        defer { s.close() }
        try s.login(email: acc.email, password: password)
        return try s.fetchSummaries(limit: 50)
    }

    static func fetchMessage(_ acc: Account, password: String, uid: Int) throws -> MailBody {
        let s = IMAPSession(host: acc.imapHost, port: acc.imapPort)
        try s.open()
        defer { s.close() }
        try s.login(email: acc.email, password: password)
        return try s.fetchMessage(uid: uid)
    }
}
