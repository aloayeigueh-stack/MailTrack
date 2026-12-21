import Foundation

/// One possible IMAP + SMTP server combination.
struct ServerCandidate: Hashable {
    var imapHost: String
    var imapPort: Int
    var smtpHost: String
    var smtpPort: Int
    var smtpStartTLS: Bool
}

/// Finds mail servers for an address without asking the user:
/// Mozilla autoconfig, MX records over DNS-over-HTTPS, and common host names.
/// Sign-in then tries each candidate until one accepts the mailbox.
enum ServerFinder {
    private struct Provider {
        let suffix: String
        let imap: String
        let smtp: String
        let smtpPort: Int
        let startTLS: Bool
    }

    /// Mail hosts of well-known providers. Matched against the domain's MX
    /// record, so a company domain hosted at any of them is found.
    private static let providers: [Provider] = [
        Provider(suffix: "google.com", imap: "imap.gmail.com", smtp: "smtp.gmail.com", smtpPort: 465, startTLS: false),
        Provider(suffix: "googlemail.com", imap: "imap.gmail.com", smtp: "smtp.gmail.com", smtpPort: 465, startTLS: false),
        Provider(suffix: "outlook.com", imap: "outlook.office365.com", smtp: "smtp.office365.com", smtpPort: 587, startTLS: true),
        Provider(suffix: "protection.outlook.com", imap: "outlook.office365.com", smtp: "smtp.office365.com", smtpPort: 587, startTLS: true),
        Provider(suffix: "hotmail.com", imap: "outlook.office365.com", smtp: "smtp.office365.com", smtpPort: 587, startTLS: true),
        Provider(suffix: "yahoodns.net", imap: "imap.mail.yahoo.com", smtp: "smtp.mail.yahoo.com", smtpPort: 465, startTLS: false),
        Provider(suffix: "zoho.com", imap: "imap.zoho.com", smtp: "smtp.zoho.com", smtpPort: 465, startTLS: false),
        Provider(suffix: "zohomail.com", imap: "imap.zoho.com", smtp: "smtp.zoho.com", smtpPort: 465, startTLS: false),
        Provider(suffix: "hostinger.com", imap: "imap.hostinger.com", smtp: "smtp.hostinger.com", smtpPort: 465, startTLS: false),
        Provider(suffix: "secureserver.net", imap: "imap.secureserver.net", smtp: "smtpout.secureserver.net", smtpPort: 465, startTLS: false),
        Provider(suffix: "privateemail.com", imap: "mail.privateemail.com", smtp: "mail.privateemail.com", smtpPort: 465, startTLS: false),
        Provider(suffix: "ionos.com", imap: "imap.ionos.com", smtp: "smtp.ionos.com", smtpPort: 465, startTLS: false),
        Provider(suffix: "kundenserver.de", imap: "imap.ionos.com", smtp: "smtp.ionos.com", smtpPort: 465, startTLS: false),
        Provider(suffix: "one.com", imap: "imap.one.com", smtp: "send.one.com", smtpPort: 465, startTLS: false),
        Provider(suffix: "ovh.net", imap: "ssl0.ovh.net", smtp: "ssl0.ovh.net", smtpPort: 465, startTLS: false),
        Provider(suffix: "gandi.net", imap: "mail.gandi.net", smtp: "mail.gandi.net", smtpPort: 465, startTLS: false),
        Provider(suffix: "messagingengine.com", imap: "imap.fastmail.com", smtp: "smtp.fastmail.com", smtpPort: 465, startTLS: false),
        Provider(suffix: "titan.email", imap: "imap.titan.email", smtp: "smtp.titan.email", smtpPort: 465, startTLS: false),
        Provider(suffix: "icloud.com", imap: "imap.mail.me.com", smtp: "smtp.mail.me.com", smtpPort: 587, startTLS: true),
        Provider(suffix: "mail.me.com", imap: "imap.mail.me.com", smtp: "smtp.mail.me.com", smtpPort: 587, startTLS: true),
    ]

    /// Ordered list of server settings to try for an email address.
    static func candidates(for rawEmail: String) async -> [ServerCandidate] {
        let email = rawEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        let domain = email.split(separator: "@").last.map { String($0).lowercased() } ?? ""
        guard !domain.isEmpty, domain.contains(".") else { return [] }
        var out: [ServerCandidate] = []

        // 1. Built-in provider presets for this domain (Gmail, Outlook, ...).
        let g = Account.guess(email: email)
        out.append(ServerCandidate(
            imapHost: g.imapHost, imapPort: g.imapPort,
            smtpHost: g.smtpHost, smtpPort: g.smtpPort, smtpStartTLS: g.smtpStartTLS
        ))

        // 2. Mozilla autoconfig published by the mail provider.
        if let auto = await autoConfig(email: email, domain: domain) {
            out.append(auto)
        }

        // 3. The mail provider that handles the domain's MX records.
        //    Also add the port 587 STARTTLS outgoing fallback.
        if let mx = await mxProvider(domain: domain) {
            out.append(mx)
            if !mx.smtpStartTLS {
                out.append(ServerCandidate(
                    imapHost: mx.imapHost, imapPort: mx.imapPort,
                    smtpHost: mx.smtpHost, smtpPort: 587, smtpStartTLS: true
                ))
            }
        }

        // 4. Common host names for this domain.
        let pairs: [(imapHost: String, smtpHost: String)] = [
            ("mail.\(domain)", "mail.\(domain)"),
            ("imap.\(domain)", "smtp.\(domain)"),
            ("imap.\(domain)", "mail.\(domain)"),
            ("mail.\(domain)", "smtp.\(domain)"),
        ]
        for p in pairs {
            out.append(ServerCandidate(imapHost: p.imapHost, imapPort: 993, smtpHost: p.smtpHost, smtpPort: 465, smtpStartTLS: false))
            out.append(ServerCandidate(imapHost: p.imapHost, imapPort: 993, smtpHost: p.smtpHost, smtpPort: 587, smtpStartTLS: true))
        }
        out.append(ServerCandidate(imapHost: "mail.\(domain)", imapPort: 143, smtpHost: "mail.\(domain)", smtpPort: 587, smtpStartTLS: true))
        out.append(ServerCandidate(imapHost: "imap.\(domain)", imapPort: 143, smtpHost: "smtp.\(domain)", smtpPort: 587, smtpStartTLS: true))

        // 5. Hostinger Email (and Titan Email, the other Hostinger mail product)
        //    as a last fallback, for domains whose MX records we could not read.
        //    Hostinger: imap.hostinger.com 993 SSL, smtp.hostinger.com 465 SSL,
        //    or 587 STARTTLS. Titan: imap.titan.email 993, smtp.titan.email 465.
        out.append(ServerCandidate(imapHost: "imap.hostinger.com", imapPort: 993, smtpHost: "smtp.hostinger.com", smtpPort: 465, smtpStartTLS: false))
        out.append(ServerCandidate(imapHost: "imap.hostinger.com", imapPort: 993, smtpHost: "smtp.hostinger.com", smtpPort: 587, smtpStartTLS: true))
        out.append(ServerCandidate(imapHost: "imap.titan.email", imapPort: 993, smtpHost: "smtp.titan.email", smtpPort: 465, smtpStartTLS: false))

        return unique(out)
    }

    static func unique(_ list: [ServerCandidate]) -> [ServerCandidate] {
        var seen = Set<ServerCandidate>()
        return list.filter { seen.insert($0).inserted }
    }

    /// Tries each candidate with the given password: IMAP sign-in first, then
    /// SMTP sign-in. Returns the first full match. If IMAP works somewhere but
    /// SMTP does not, that account is returned so mail can still be read.
    static func signIn(preferred: Account, entered: ServerCandidate?, candidates: [ServerCandidate], password: String, onAttempt: ((SignInEntry) -> Void)? = nil) async throws -> Account {
        var list: [ServerCandidate] = []
        if let e = entered { list.append(e) }
        list.append(contentsOf: candidates)
        list = unique(list)

        func log(_ stage: String, _ server: String, ok: Bool, _ message: String) {
            onAttempt?(SignInEntry(time: Date(), stage: stage, server: server, ok: ok, message: message))
        }

        log("Settings to try", "", ok: true, "\(list.count) server settings")

        var lastIMAP = ""
        var lastSMTP = ""
        var imapWorking: Account? = nil

        for c in list {
            var cfg = preferred
            cfg.imapHost = c.imapHost
            cfg.imapPort = c.imapPort
            cfg.smtpHost = c.smtpHost
            cfg.smtpPort = c.smtpPort
            cfg.smtpStartTLS = c.smtpStartTLS
            let test = cfg
            let imapLabel = "\(c.imapHost) port \(c.imapPort)\(c.imapPort == 143 ? " STARTTLS" : "")"
            let smtpLabel = "\(c.smtpHost) port \(c.smtpPort)\(c.smtpStartTLS ? " STARTTLS" : "")"

            do {
                _ = try await Task.detached(priority: .userInitiated) {
                    try MailService.testInbox(test, password: password, timeout: 10)
                }.value
                log("Incoming mail (IMAP)", imapLabel, ok: true, "OK")
            } catch {
                lastIMAP = error.localizedDescription
                log("Incoming mail (IMAP)", imapLabel, ok: false, lastIMAP)
                continue
            }

            do {
                try await Task.detached(priority: .userInitiated) {
                    try SMTP.test(account: test, password: password, timeout: 10)
                }.value
                log("Outgoing mail (SMTP)", smtpLabel, ok: true, "OK")
                log("Result", "", ok: true, "Signed in. IMAP \(imapLabel); SMTP \(smtpLabel)")
                return test
            } catch {
                lastSMTP = error.localizedDescription
                log("Outgoing mail (SMTP)", smtpLabel, ok: false, lastSMTP)
                if imapWorking == nil { imapWorking = test }
            }
        }

        if let acc = imapWorking {
            log("Result", "", ok: true, "Signed in for incoming mail only: IMAP \(acc.imapHost) port \(acc.imapPort). Outgoing mail (SMTP) failed on all settings.")
            return acc
        }

        var parts: [String] = []
        if !lastIMAP.isEmpty { parts.append("Incoming mail (IMAP): \(lastIMAP)") }
        if !lastSMTP.isEmpty { parts.append("Outgoing mail (SMTP): \(lastSMTP)") }
        let summary = "Sign-in failed on every server setting tried. " + parts.joined(separator: " ")
        log("Result", "", ok: false, summary)
        throw MailError.auth(summary)
    }

    // MARK: - Autoconfig

    private static func autoConfig(email: String, domain: String) async -> ServerCandidate? {
        let encoded = email.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? email
        let urls = [
            "https://autoconfig.\(domain)/mail/config-v1.1.xml?emailaddress=\(encoded)",
            "https://autoconfig.thunderbird.net/v1.1/\(domain)",
        ]
        for u in urls {
            guard let url = URL(string: u) else { continue }
            var req = URLRequest(url: url)
            req.timeoutInterval = 8
            guard let (data, resp) = try? await URLSession.shared.data(for: req),
                  let http = resp as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  data.count < 300_000 else { continue }
            let parser = AutoConfigParser()
            let xp = XMLParser(data: data)
            xp.delegate = parser
            _ = xp.parse()
            if let c = parser.candidate() { return c }
        }
        return nil
    }

    // MARK: - MX lookup

    private static func mxProvider(domain: String) async -> ServerCandidate? {
        var comps = URLComponents(string: "https://cloudflare-dns.com/dns-query")
        comps?.queryItems = [
            URLQueryItem(name: "name", value: domain),
            URLQueryItem(name: "type", value: "MX"),
        ]
        guard let url = comps?.url else { return nil }
        var req = URLRequest(url: url)
        req.setValue("application/dns-json", forHTTPHeaderField: "accept")
        req.timeoutInterval = 8
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let answers = obj["Answer"] as? [[String: Any]] else { return nil }

        for a in answers {
            guard let d = a["data"] as? String else { continue }
            let host = (d.split(separator: " ").last.map(String.init) ?? d)
                .trimmingCharacters(in: CharacterSet(charactersIn: "."))
                .lowercased()
            if host.isEmpty { continue }
            for p in providers where host == p.suffix || host.hasSuffix("." + p.suffix) {
                return ServerCandidate(
                    imapHost: p.imap, imapPort: 993,
                    smtpHost: p.smtp, smtpPort: p.smtpPort, smtpStartTLS: p.startTLS
                )
            }
        }
        return nil
    }
}

/// Reads Thunderbird/Mozilla autoconfig XML into one server candidate.
private final class AutoConfigParser: NSObject, XMLParserDelegate {
    private var serverKind: String? = nil
    private var hostname = ""
    private var port: Int? = nil
    private var socket = ""
    private var text = ""
    private var imap: (host: String, port: Int?, ssl: Bool)? = nil
    private var smtp: (host: String, port: Int?, ssl: Bool)? = nil

    private func localName(_ name: String) -> String {
        if let i = name.lastIndex(of: ":") {
            return String(name[name.index(after: i)...]).lowercased()
        }
        return name.lowercased()
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let name = localName(elementName)
        text = ""
        if name == "incomingserver" {
            serverKind = "imap"
            hostname = ""
            port = nil
            socket = ""
        } else if name == "outgoingserver" {
            serverKind = "smtp"
            hostname = ""
            port = nil
            socket = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let name = localName(elementName)
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if serverKind != nil {
            switch name {
            case "hostname":
                hostname = value
            case "port":
                port = Int(value)
            case "sockettype":
                socket = value.uppercased()
            case "incomingserver":
                if !hostname.isEmpty {
                    imap = (hostname, port, socket.isEmpty || socket.contains("SSL"))
                }
                serverKind = nil
            case "outgoingserver":
                if !hostname.isEmpty {
                    smtp = (hostname, port, socket.isEmpty || socket.contains("SSL"))
                }
                serverKind = nil
            default:
                break
            }
        }
        text = ""
    }

    func candidate() -> ServerCandidate? {
        guard let i = imap, let s = smtp else { return nil }
        let imapPort = i.port ?? (i.ssl ? 993 : 143)
        let smtpPort = s.port ?? (s.ssl ? 465 : 587)
        let startTLS = !s.ssl && smtpPort != 465
        return ServerCandidate(
            imapHost: i.host, imapPort: imapPort,
            smtpHost: s.host, smtpPort: smtpPort, smtpStartTLS: startTLS
        )
    }
}
