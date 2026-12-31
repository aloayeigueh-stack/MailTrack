import Foundation
import CoreFoundation

/// Builds outgoing email (plain text + HTML with the tracking pixel) and
/// parses incoming email into readable text. No third-party code.
enum MIME {
    // MARK: Outgoing

    static func buildMessage(fromName: String, fromAddress: String, to: [String], subject: String, body: String, trackingID: String, trackerBase: String, attachments: [MailAttachment] = [], richHTML: String? = nil, messageID: String? = nil) -> String {
        let fromHeader: String
        let cleanName = fromName.trimmingCharacters(in: .whitespaces)
        if cleanName.isEmpty {
            fromHeader = fromAddress
        } else {
            let ascii = cleanName.unicodeScalars.allSatisfy { $0.value >= 32 && $0.value < 127 }
            if ascii {
                // A display name with a comma, bracket or dot must be quoted.
                let safe = cleanName.replacingOccurrences(of: "\\", with: "").replacingOccurrences(of: "\"", with: "'")
                let simple = safe.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || " ._-'".unicodeScalars.contains($0) }
                fromHeader = (simple ? safe : "\"\(safe)\"") + " <\(fromAddress)>"
            } else {
                fromHeader = "\(encodeHeader(cleanName)) <\(fromAddress)>"
            }
        }
        let domain = fromAddress.split(separator: "@").last.map(String.init) ?? "mailtrack.local"
        let mid: String
        if let given = messageID, !given.isEmpty {
            mid = given
        } else {
            mid = "<\(UUID().uuidString)@\(domain)>"
        }
        // The Write screen formats the words the user highlighted. richHTML is
        // that body with plain inline spans (family, size, bold, italic only).
        // No colors, no extra images or links, so it adds no spam points.
        let htmlBody: String
        if let rich = richHTML, !rich.isEmpty {
            htmlBody = rich
        } else {
            htmlBody = escapeHTML(body)
                .replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\n", with: "<br>\n")
        }
        let base = trackerBase.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        let pixel = "<img src=\"\(base)/open/\(trackingID).gif\" width=\"1\" height=\"1\" alt=\"\" style=\"border:0;width:1px;height:1px;display:block\">"
        let style = "font-family:-apple-system,Helvetica,Arial,sans-serif;font-size:15px;line-height:1.45;color:#111"
        let html = "<!doctype html><html><body style=\"\(style)\"><div>\(htmlBody)</div>\(pixel)</body></html>"
        let htmlQP = qpEncode(html)
        let textQP = qpEncode(body)

        let cleanSubject = subject.trimmingCharacters(in: .whitespacesAndNewlines)
        let subjectText = cleanSubject.isEmpty ? "(no subject)" : cleanSubject
        var m = ""
        m += "From: \(fromHeader)\r\n"
        m += "To: \(to.joined(separator: ", "))\r\n"
        m += "Reply-To: \(fromAddress)\r\n"
        m += "Subject: \(encodeHeader(subjectText))\r\n"
        m += "Date: \(rfc2822(Date()))\r\n"
        m += "Message-ID: \(mid)\r\n"
        m += "MIME-Version: 1.0\r\n"
        if attachments.isEmpty {
            // One text/html part. With no multipart boundary there is no
            // "--mt-..." line anywhere in the mail, so nothing like that can
            // show in the message. The HTML has the text as plain words (no
            // links, no colours, no hidden text) and the tracking pixel.
            m += "Content-Type: text/html; charset=UTF-8\r\n"
            m += "Content-Transfer-Encoding: quoted-printable\r\n"
            m += "\r\n"
            m += htmlQP
            return m
        }
        // Mail with an attachment: the standard multipart/mixed layout that
        // every mail app sends. The first part is multipart/alternative (the
        // text, then the HTML with the tracking pixel) so the pixel tracks the
        // open and the mail still has a plain-text part (no HTML-only spam
        // score); the files follow it.
        let altBoundary = "----=_Part_text_" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let boundary = "----=_Part_mixed_" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        m += "Content-Type: multipart/mixed; boundary=\"\(boundary)\"\r\n"
        m += "\r\n"
        m += "--\(boundary)\r\n"
        m += "Content-Type: multipart/alternative; boundary=\"\(altBoundary)\"\r\n"
        m += "\r\n"
        m += "--\(altBoundary)\r\n"
        m += "Content-Type: text/plain; charset=UTF-8\r\n"
        m += "Content-Transfer-Encoding: quoted-printable\r\n"
        m += "\r\n"
        m += textQP + "\r\n"
        m += "--\(altBoundary)\r\n"
        m += "Content-Type: text/html; charset=UTF-8\r\n"
        m += "Content-Transfer-Encoding: quoted-printable\r\n"
        m += "\r\n"
        m += htmlQP + "\r\n"
        m += "--\(altBoundary)--\r\n"
        for a in attachments {
            let safe = asciiFileName(a.name)
            m += "\r\n--\(boundary)\r\n"
            m += "Content-Type: \(a.mimeType); name=\"\(safe)\"\r\n"
            m += "Content-Transfer-Encoding: base64\r\n"
            m += "Content-Disposition: attachment; \(dispositionName(a.name, safe))\r\n"
            m += "\r\n"
            m += base64Wrap(a.data)
        }
        m += "\r\n--\(boundary)--\r\n"
        return m
    }

    /// File name with only plain ASCII characters, safe inside a quoted header value.
    private static func asciiFileName(_ s: String) -> String {
        let clean = s.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\"", with: "'")
        let out = clean.unicodeScalars.map { v -> String in
            (v.value >= 32 && v.value < 127) ? String(v) : "_"
        }
        let joined = out.joined()
        return joined.isEmpty ? "attachment" : joined
    }

    /// filename="..." for ASCII names; also RFC 2231 filename* when the name has other characters.
    private static func dispositionName(_ raw: String, _ safe: String) -> String {
        let ascii = raw.unicodeScalars.allSatisfy { $0.value >= 32 && $0.value < 127 }
        if ascii && raw == safe { return "filename=\"\(safe)\"" }
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let enc = raw.addingPercentEncoding(withAllowedCharacters: allowed) ?? safe
        return "filename=\"\(safe)\"; filename*=UTF-8''\(enc)"
    }
    static func base64Wrap(_ data: Data) -> String {
        let b64 = data.base64EncodedString()
        if b64.isEmpty { return "" }
        var out = ""
        var i = b64.startIndex
        while i < b64.endIndex {
            let j = b64.index(i, offsetBy: 76, limitedBy: b64.endIndex) ?? b64.endIndex
            out += b64[i..<j] + "\r\n"
            i = j
        }
        return String(out.dropLast(2))
    }

    /// Quoted-printable (RFC 2045). Some mail apps, including Apple Mail with iCloud,
    /// show base64 text bodies as garbage symbols. Quoted-printable text shows correctly.
    static func qpEncode(_ s: String) -> String {
        let unified = s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var out: [String] = []
        for line in unified.components(separatedBy: "\n") {
            let bytes = Array(line.utf8)
            var cur = ""
            for (i, b) in bytes.enumerated() {
                let last = i == bytes.count - 1
                var piece: String
                if b == 0x3D {
                    piece = "=3D"
                } else if b == 0x09 || b == 0x20 {
                    piece = last ? String(format: "=%02X", b) : String(UnicodeScalar(b))
                } else if b >= 0x21 && b <= 0x7E {
                    piece = String(UnicodeScalar(b))
                } else {
                    piece = String(format: "=%02X", b)
                }
                if cur.count + piece.count > 75 {
                    // A space or tab must not sit at the end of a soft-broken line.
                    if piece == " " { piece = "=20" } else if piece == "\t" { piece = "=09" }
                    out.append(cur + "=")
                    cur = ""
                }
                cur += piece
            }
            out.append(cur)
        }
        return out.joined(separator: "\r\n")
    }

    static func encodeHeader(_ s: String) -> String {
        let clean = s.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
        let ascii = clean.unicodeScalars.allSatisfy { $0.value >= 32 && $0.value < 127 }
        if ascii {
            // A header line longer than 998 characters is a spam signal. Fold long
            // plain subjects at a space; short ones stay on one line.
            if clean.count <= 900 { return clean }
            var out: [String] = []
            var line = ""
            for word in clean.split(separator: " ", omittingEmptySubsequences: false) {
                let w = String(word)
                if line.isEmpty { line = w }
                else if line.count + 1 + w.count > 78 { out.append(line); line = w }
                else { line += " " + w }
            }
            out.append(line)
            return out.joined(separator: "\r\n ")
        }
        // RFC 2047: each encoded word must be at most 75 characters. Split the
        // base64 into words of 60 characters (a multiple of 4, so each word is
        // valid base64) and fold between them. This fixes long non-ASCII subjects
        // and display names, which some filters mark as broken headers.
        let b64 = Data(clean.utf8).base64EncodedString()
        var words: [String] = []
        var i = b64.startIndex
        while i < b64.endIndex {
            let j = b64.index(i, offsetBy: 60, limitedBy: b64.endIndex) ?? b64.endIndex
            words.append("=?UTF-8?B?\(b64[i..<j])?=")
            i = j
        }
        return words.joined(separator: "\r\n ")
    }

    static func escapeHTML(_ s: String) -> String {
        var o = s
        o = o.replacingOccurrences(of: "&", with: "&amp;")
        o = o.replacingOccurrences(of: "<", with: "&lt;")
        o = o.replacingOccurrences(of: ">", with: "&gt;")
        o = o.replacingOccurrences(of: "\"", with: "&quot;")
        return o
    }

    private static func rfc2822(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        return f.string(from: date)
    }

    // MARK: Incoming

    static func parse(_ raw: Data) -> MailBody {
        let sep = Data([0x0D, 0x0A, 0x0D, 0x0A])
        var raw = raw
        // Some servers keep a stored mail with LF line endings only. Put CRLF back
        // so the header block and the MIME parts split correctly.
        if raw.range(of: sep) == nil, raw.range(of: Data([0x0A, 0x0A])) != nil {
            let s = String(data: raw, encoding: .isoLatin1) ?? ""
            let fixed = s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: "\r\n")
            raw = Data(fixed.data(using: .isoLatin1) ?? Data())
        }
        let headData: Data
        let bodyData: Data
        if let r = raw.range(of: sep) {
            headData = raw.subdata(in: raw.startIndex..<r.lowerBound)
            bodyData = raw.subdata(in: r.upperBound..<raw.endIndex)
        } else {
            headData = raw
            bodyData = Data()
        }
        let headers = parseHeaderBlockData(headData)
        let subject = decodeHeader(headers["subject"] ?? "").trimmingCharacters(in: .whitespaces)
        let from = decodeHeader(headers["from"] ?? "")
        let to = decodeHeader(headers["to"] ?? "")
        let date = parseDate(headers["date"] ?? "") ?? Date()
        let messageID = headers["message-id"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        var plain = ""
        var html = ""
        var attachments: [MailAttachment] = []
        var inlineParts: [MailInlinePart] = []
        collect(headers: headers, body: bodyData, plain: &plain, html: &html, attachments: &attachments, inlineParts: &inlineParts)
        // Some senders put a full HTML design inside a text/plain part.
        var plainText = plain.trimmingCharacters(in: .newlines)
        if html.isEmpty && looksLikeHTML(plain) {
            html = plain
            plainText = ""
        }
        if !html.isEmpty {
            html = sanitizeHTML(html)
        }
        let text: String
        if !plainText.isEmpty {
            text = plainText
        } else if !html.isEmpty {
            text = stripHTML(html)
        } else {
            text = "(This message has no readable text.)"
        }
        return MailBody(subject: subject.isEmpty ? "(no subject)" : subject, from: from, to: to, date: date, text: text, html: html.isEmpty ? nil : html, inlineParts: inlineParts, attachments: attachments, messageID: messageID)
    }

    static func parseHeaderBlock(_ text: String) -> [String: String] {
        parseHeaderBlockData(Data(text.utf8))
    }

    static func parseHeaderBlockData(_ data: Data) -> [String: String] {
        let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
        let unified = text.replacingOccurrences(of: "\r\n", with: "\n")
        var headers: [String: String] = [:]
        var currentKey: String? = nil
        var currentValue = ""
        func flush() {
            if let k = currentKey { headers[k] = currentValue.trimmingCharacters(in: .whitespaces) }
            currentKey = nil
            currentValue = ""
        }
        for line in unified.components(separatedBy: "\n") {
            if line.hasPrefix(" ") || line.hasPrefix("\t") {
                currentValue += " " + line.trimmingCharacters(in: .whitespaces)
            } else {
                flush()
                if let colon = line.firstIndex(of: ":") {
                    currentKey = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                    currentValue = String(line[line.index(after: colon)...])
                }
            }
        }
        flush()
        return headers
    }

    private static func collect(headers: [String: String], body: Data, plain: inout String, html: inout String, attachments: inout [MailAttachment], inlineParts: inout [MailInlinePart]) {
        let ctRaw = headers["content-type"] ?? "text/plain"
        let ct = ctRaw.lowercased()
        let cte = (headers["content-transfer-encoding"] ?? "").lowercased().trimmingCharacters(in: .whitespaces)
        let disp = (headers["content-disposition"] ?? "").lowercased()
        if ct.contains("multipart/") {
            let boundary = headerParam(ctRaw, "boundary")
            if boundary.isEmpty { return }
            let parts = splitParts(body: body, boundary: boundary)
            for p in parts {
                let sep = Data([0x0D, 0x0A, 0x0D, 0x0A])
                var headData = Data()
                var partBody = p
                if let r = p.range(of: sep) {
                    headData = p.subdata(in: p.startIndex..<r.lowerBound)
                    partBody = p.subdata(in: r.upperBound..<p.endIndex)
                }
                let ph = parseHeaderBlockData(headData)
                collect(headers: ph, body: partBody, plain: &plain, html: &html, attachments: &attachments, inlineParts: &inlineParts)
            }
            return
        }
        // An attached file (from a sent mail or a received mail) is kept with its name and bytes.
        let fileName = partFileName(headers)
        let isText = ct.contains("text/plain") || ct.contains("text/html")
        let mime = (ctRaw.split(separator: ";").first.map(String.init) ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        let isAttachment = disp.contains("attachment") || (!isText && !fileName.isEmpty && !disp.contains("inline"))
        // An inline image with a Content-ID is not a file: it is part of the HTML (cid:...).
        let contentID = (headers["content-id"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "<>"))
        if !contentID.isEmpty && !isAttachment && !isText {
            inlineParts.append(MailInlinePart(
                contentID: contentID,
                mimeType: mime.isEmpty ? "application/octet-stream" : mime,
                data: decodePartData(body: body, cte: cte)
            ))
            return
        }
        if isAttachment {
            attachments.append(MailAttachment(
                name: fileName.isEmpty ? "attachment" : fileName,
                mimeType: mime.isEmpty ? "application/octet-stream" : mime,
                data: decodePartData(body: body, cte: cte)
            ))
            return
        }
        let decoded = decodeText(decodePartData(body: body, cte: cte), charset: headerParam(ctRaw, "charset"))
        if ct.contains("text/plain") {
            if plain.isEmpty { plain = decoded }
        } else if ct.contains("text/html") {
            if html.isEmpty { html = decoded }
        }
    }

    /// File name of a MIME part: filename=, filename*= (RFC 2231) or name=.
    private static func partFileName(_ headers: [String: String]) -> String {
        let disp = headers["content-disposition"] ?? ""
        let ct = headers["content-type"] ?? ""
        var name = headerParam(disp, "filename")
        if name.isEmpty { name = headerParam(ct, "name") }
        if name.isEmpty {
            // RFC 2231: filename*=UTF-8''percent%20encoded
            for piece in disp.components(separatedBy: ";") {
                let t = piece.trimmingCharacters(in: .whitespaces)
                if t.lowercased().hasPrefix("filename*=") {
                    var v = String(t.dropFirst("filename*=".count))
                    if let q = v.lastIndex(of: "'") { v = String(v[v.index(after: q)...]) }
                    name = v.removingPercentEncoding ?? v
                    break
                }
            }
        }
        return name
    }

    private static func headerParam(_ value: String, _ name: String) -> String {
        for piece in value.components(separatedBy: ";") {
            let t = piece.trimmingCharacters(in: .whitespaces)
            if t.lowercased().hasPrefix(name.lowercased() + "=") {
                var v = String(t.dropFirst(name.count + 1)).trimmingCharacters(in: .whitespaces)
                if v.hasPrefix("\"") { v = String(v.dropFirst()) }
                if v.hasSuffix("\"") { v = String(v.dropLast()) }
                return v
            }
        }
        return ""
    }

    private static func splitParts(body: Data, boundary: String) -> [Data] {
        let text = String(data: body, encoding: .isoLatin1) ?? ""
        let marker = "--" + boundary
        let segments = text.components(separatedBy: marker)
        var out: [Data] = []
        for (i, seg) in segments.enumerated() {
            if i == 0 { continue }
            if seg.hasPrefix("--") { break }
            var s = seg
            if s.hasPrefix("\r\n") { s = String(s.dropFirst(2)) }
            else if s.hasPrefix("\n") { s = String(s.dropFirst(1)) }
            if s.hasSuffix("\r\n") { s = String(s.dropLast(2)) }
            out.append(s.data(using: .isoLatin1) ?? Data())
        }
        return out
    }

    static func decodeHeader(_ s: String) -> String {
        guard s.contains("=?") else { return s }
        var out = ""
        var rest = s[...]
        while let start = rest.range(of: "=?") {
            out += rest[..<start.lowerBound]
            let after = rest[start.upperBound...]
            if let end = after.range(of: "?=") {
                let word = after[..<end.lowerBound]
                let parts = word.split(separator: "?", maxSplits: 2, omittingEmptySubsequences: false)
                if parts.count == 3 {
                    let enc = parts[1].uppercased()
                    let payload = String(parts[2])
                    if enc == "B", let d = Data(base64Encoded: payload, options: .ignoreUnknownCharacters) {
                        out += String(data: d, encoding: .utf8) ?? String(data: d, encoding: .isoLatin1) ?? payload
                    } else if enc == "Q" {
                        out += decodeQuotedPrintable(payload.replacingOccurrences(of: "_", with: " "))
                    } else {
                        out += String(rest[start.lowerBound..<end.upperBound])
                    }
                    var tail = after[end.upperBound...]
                    if tail.hasPrefix("=?") {
                        while let f = tail.first, f == " " || f == "\t" { tail = tail.dropFirst() }
                    }
                    rest = tail
                } else {
                    out += "=?"
                    rest = after
                }
            } else {
                out += "=?"
                rest = after
            }
        }
        out += rest
        return out
    }

    static func decodeQuotedPrintable(_ s: String) -> String {
        let d = decodeQuotedPrintableData(s)
        return String(data: d, encoding: .utf8) ?? String(data: d, encoding: .isoLatin1) ?? ""
    }

    /// Quoted-printable to raw bytes (used for attached files that may not be text).
    static func decodeQuotedPrintableData(_ s: String) -> Data {
        let bytes = [UInt8](s.utf8)
        var out = [UInt8]()
        var i = 0
        while i < bytes.count {
            let c = bytes[i]
            if c == 0x3D {
                if i + 2 < bytes.count, bytes[i + 1] == 0x0D, bytes[i + 2] == 0x0A { i += 3; continue }
                if i + 1 < bytes.count, bytes[i + 1] == 0x0A { i += 2; continue }
                if i + 2 < bytes.count, let v = hexValue(bytes[i + 1]), let w = hexValue(bytes[i + 2]) {
                    out.append(v * 16 + w)
                    i += 3
                    continue
                }
            }
            out.append(c)
            i += 1
        }
        return Data(out)
    }

    private static func hexValue(_ b: UInt8) -> UInt8? {
        switch b {
        case 0x30...0x39: return b - 0x30
        case 0x41...0x46: return b - 0x41 + 10
        case 0x61...0x66: return b - 0x61 + 10
        default: return nil
        }
    }

    // MARK: Incoming HTML

    /// Decodes the bytes of a MIME part according to its Content-Transfer-Encoding.
    private static func decodePartData(body: Data, cte: String) -> Data {
        if cte.contains("base64") {
            if let d = Data(base64Encoded: body.asText, options: .ignoreUnknownCharacters), !d.isEmpty {
                return d
            }
            return body
        } else if cte.contains("quoted-printable") {
            return decodeQuotedPrintableData(body.asText)
        }
        return body
    }

    /// Turns the bytes of a text part into a String, using the charset from
    /// Content-Type (UTF-8, ISO-8859-1, windows-1252, UTF-16 and any other
    /// name that the system knows), with UTF-8 and Latin-1 as fallbacks.
    static func decodeText(_ data: Data, charset rawCharset: String) -> String {
        let cs = rawCharset.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            .lowercased()
        if cs.isEmpty || cs == "utf-8" || cs == "utf8" || cs == "us-ascii" || cs == "ascii" {
            return fallbackText(data)
        }
        // Byte order mark for UTF-16.
        let bom = [UInt8](data.prefix(2))
        if bom.count == 2 && bom[0] == 0xFF && bom[1] == 0xFE, let s = String(data: data, encoding: .utf16LittleEndian) {
            return String(s.dropFirst())
        }
        if bom.count == 2 && bom[0] == 0xFE && bom[1] == 0xFF, let s = String(data: data, encoding: .utf16BigEndian) {
            return String(s.dropFirst())
        }
        if cs == "utf-16" || cs == "utf16" || cs == "utf-16le" || cs == "unicode" {
            if let s = String(data: data, encoding: .utf16) { return s }
            if let s = String(data: data, encoding: .utf16LittleEndian) { return s }
            return fallbackText(data)
        }
        if cs == "utf-16be" {
            if let s = String(data: data, encoding: .utf16BigEndian) { return s }
            return fallbackText(data)
        }
        if cs == "iso-8859-1" || cs == "iso8859-1" || cs == "latin1" || cs == "latin-1" {
            if let s = String(data: data, encoding: .isoLatin1) { return s }
            return fallbackText(data)
        }
        if cs == "windows-1252" || cs == "cp1252" || cs == "win-1252" {
            if let s = String(data: data, encoding: .windowsCP1252) { return s }
        }
        // Any other charset name: let CoreFoundation map the IANA name.
        let cfEnc = CFStringConvertIANACharSetNameToEncoding(cs as CFString)
        if cfEnc != kCFStringEncodingInvalidId {
            let enc = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cfEnc))
            if let s = String(data: data, encoding: enc) { return s }
        }
        return fallbackText(data)
    }

    private static func fallbackText(_ data: Data) -> String {
        String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
    }

    /// True when a text looks like an HTML page or design, not plain words.
    static func looksLikeHTML(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return false }
        let lower = t.lowercased()
        let tags = ["<!doctype html", "<html", "<head", "<body", "<table", "<div", "<p>", "<br", "<span", "<meta", "<style", "<center", "<font"]
        for tag in tags where lower.contains(tag) { return true }
        return false
    }

    /// Regex replace helper for the HTML cleaner.
    private static func regexReplace(_ s: String, pattern: String, template: String) -> String {
        guard let rx = try? NSRegularExpression(pattern: pattern, options: []) else { return s }
        let range = NSRange(location: 0, length: (s as NSString).length)
        return rx.stringByReplacingMatches(in: s, options: [], range: range, withTemplate: template)
    }

    /// Removes active content from incoming HTML: scripts, frames, forms, meta
    /// and base tags, event handlers (on...=) and javascript:/vbscript: links.
    /// Styles and layout stay, so the design still shows.
    static func sanitizeHTML(_ raw: String) -> String {
        var s = raw
        s = regexReplace(s, pattern: "(?is)<(script|iframe|frame|frameset|object|embed|applet|form|textarea|select|option|button|noscript|template)[^>]*>.*?</\\1\\s*>", template: "")
        s = regexReplace(s, pattern: "(?is)</?(script|iframe|frame|frameset|object|embed|applet|form|input|textarea|select|option|button|meta|base|link|noscript|template)[^>]*>", template: "")
        s = regexReplace(s, pattern: "(?is)\\son[a-z0-9_-]+\\s*=\\s*\"[^\"]*\"", template: "")
        s = regexReplace(s, pattern: "(?is)\\son[a-z0-9_-]+\\s*=\\s*'[^']*'", template: "")
        s = regexReplace(s, pattern: "(?is)\\son[a-z0-9_-]+\\s*=\\s*[^\\s>]+", template: "")
        s = regexReplace(s, pattern: "(?i)j\\s*a\\s*v\\s*a\\s*script\\s*:", template: "")
        s = regexReplace(s, pattern: "(?i)vbscript\\s*:", template: "")
        return s
    }

    /// True when the HTML points at images on the internet (http or https).
    static func hasRemoteImages(_ html: String) -> Bool {
        let s = html.lowercased()
        return s.contains("src=\"http://") || s.contains("src=\"https://")
            || s.contains("src='http://") || s.contains("src='https://")
            || s.contains("url(http://") || s.contains("url(https://")
            || s.contains("url('http://") || s.contains("url('https://")
            || s.contains("url(\"http://") || s.contains("url(\"https://")
    }

    /// Replaces cid: references in the HTML with data: URIs from the inline parts.
    private static func replaceCIDReferences(_ s: String, map: [String: String]) -> String {
        guard let rx = try? NSRegularExpression(pattern: "(?i)cid:([^\"')\\s>]+)", options: []) else { return s }
        let ns = s as NSString
        let matches = rx.matches(in: s, options: [], range: NSRange(location: 0, length: ns.length))
        if matches.isEmpty { return s }
        var out = s
        for m in matches.reversed() {
            let key = ns.substring(with: m.range(at: 1))
            let decoded = key.removingPercentEncoding ?? key
            let norm = decoded.trimmingCharacters(in: CharacterSet(charactersIn: "<>")).lowercased()
            if let uri = map[norm], let full = Range(m.range, in: out) {
                out.replaceSubrange(full, with: uri)
            }
        }
        return out
    }

    /// Makes the HTML ready for the web view: cid: images become data: images,
    /// remote images are blocked unless allowed, and the page gets a viewport
    /// and light/dark colours.
    static func renderHTMLDocument(_ html: String, inlineParts: [MailInlinePart], allowRemoteImages: Bool) -> String {
        var body = html
        if !inlineParts.isEmpty {
            var map: [String: String] = [:]
            for p in inlineParts {
                let cid = p.contentID.trimmingCharacters(in: CharacterSet(charactersIn: "<>")).lowercased()
                let mime = p.mimeType.isEmpty ? "application/octet-stream" : p.mimeType
                map[cid] = "data:\(mime);base64,\(p.data.base64EncodedString())"
            }
            body = replaceCIDReferences(body, map: map)
        }
        if !allowRemoteImages {
            let pixel = "data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7"
            body = regexReplace(body, pattern: "(?i)(src\\s*=\\s*)([\"'])\\s*https?://[^\"']*\\2", template: "$1$2\(pixel)$2")
            body = regexReplace(body, pattern: "(?i)url\\(\\s*[\"']?\\s*https?://[^)]*\\)", template: "none")
            body = regexReplace(body, pattern: "(?i)\\ssrcset\\s*=\\s*(\"[^\"]*\"|'[^']*')", template: "")
        }
        let head = "<meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width, initial-scale=1, maximum-scale=5\"><style>"
            + ":root{color-scheme:light dark}"
            + "html,body{margin:0;padding:0}"
            + "body{font-family:-apple-system,Helvetica,Arial,sans-serif;font-size:15px;line-height:1.45;color:#111;background:#fff;padding:12px;word-wrap:break-word;overflow-wrap:anywhere;-webkit-text-size-adjust:100%}"
            + "@media (prefers-color-scheme:dark){body{color:#eee;background:#151515}a{color:#6cb4ff}}"
            + "img{max-width:100%;height:auto}table{max-width:100%}"
            + "</style>"
        return "<!doctype html><html><head>\(head)</head><body>\(body)</body></html>"
    }

    static func stripHTML(_ html: String) -> String {
        var s = html
        s = s.replacingOccurrences(of: "(?is)<(script|style)[^>]*>.*?</\\1>", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "(?i)<br\\s*/?>", with: "\n", options: .regularExpression)
        s = s.replacingOccurrences(of: "(?i)</(p|div|tr|li|h[1-6]|blockquote)>", with: "\n", options: .regularExpression)
        s = s.replacingOccurrences(of: "(?i)<li[^>]*>", with: "• ", options: .regularExpression)
        s = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        let entities: [(String, String)] = [
            ("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"),
            ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"), ("&mdash;", "—"), ("&ndash;", "–"),
        ]
        for (a, b) in entities { s = s.replacingOccurrences(of: a, with: b) }
        s = s.replacingOccurrences(of: "\\n{3,}", with: "\n\n", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func parseDate(_ s: String) -> Date? {
        let text = s.trimmingCharacters(in: .whitespaces)
        if text.isEmpty { return nil }
        let formats = [
            "EEE, d MMM yyyy HH:mm:ss Z",
            "d MMM yyyy HH:mm:ss Z",
            "EEE, d MMM yyyy HH:mm Z",
            "d MMM yyyy HH:mm Z",
            "EEE, d MMM yy HH:mm:ss Z",
            "dd-MMM-yyyy HH:mm:ss Z",
        ]
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        for fmt in formats {
            f.dateFormat = fmt
            if let d = f.date(from: text) { return d }
        }
        return nil
    }
}
