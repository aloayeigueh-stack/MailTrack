import SwiftUI
import UIKit

struct RootView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if model.account == nil {
            SetupView()
        } else {
            MainView()
        }
    }
}

struct MainView: View {
    var body: some View {
        TabView {
            InboxView()
                .tabItem { Label("Inbox", systemImage: "tray") }
            ComposeView()
                .tabItem { Label("Write", systemImage: "square.and.pencil") }
            TrackedView()
                .tabItem { Label("Opens", systemImage: "eye") }
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
        }
    }
}

// MARK: - Setup

struct SetupView: View {
    @EnvironmentObject var model: AppModel

    @State private var email = ""
    @State private var displayName = ""
    @State private var password = ""
    @State private var imapHost = ""
    @State private var imapPort = "993"
    @State private var smtpHost = ""
    @State private var smtpPort = "465"
    @State private var startTLS = false
    @State private var busy = false
    @State private var finding = false
    @State private var message: String?
    @State private var info: String?

    private func fill(_ c: ServerCandidate) {
        imapHost = c.imapHost
        imapPort = String(c.imapPort)
        smtpHost = c.smtpHost
        smtpPort = String(c.smtpPort)
        startTLS = c.smtpStartTLS
    }

    private func applyGuess() {
        let addr = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let at = addr.firstIndex(of: "@"), at < addr.index(before: addr.endIndex) else { return }
        let g = Account.guess(email: addr)
        fill(ServerCandidate(imapHost: g.imapHost, imapPort: g.imapPort, smtpHost: g.smtpHost, smtpPort: g.smtpPort, smtpStartTLS: g.smtpStartTLS))
    }

    private func findServers() {
        let addr = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard addr.contains("@") else { return }
        finding = true
        info = nil
        message = nil
        Task {
            let list = await ServerFinder.candidates(for: addr)
            if let first = list.first {
                fill(first)
                info = "Server settings filled. Sign in also tries other common servers if these do not work."
            } else {
                info = "No server settings found. Sign in will still try common server names."
            }
            finding = false
        }
    }

    private func buildAccount() -> Account {
        var acc = Account.guess(email: email.trimmingCharacters(in: .whitespacesAndNewlines))
        acc.displayName = displayName.trimmingCharacters(in: .whitespaces)
        let ih = imapHost.trimmingCharacters(in: .whitespaces)
        let sh = smtpHost.trimmingCharacters(in: .whitespaces)
        if !ih.isEmpty { acc.imapHost = ih }
        acc.imapPort = Int(imapPort.trimmingCharacters(in: .whitespaces)) ?? acc.imapPort
        if !sh.isEmpty { acc.smtpHost = sh }
        acc.smtpPort = Int(smtpPort.trimmingCharacters(in: .whitespaces)) ?? acc.smtpPort
        acc.smtpStartTLS = startTLS
        return acc
    }

    private var canSignIn: Bool {
        email.contains("@") && !password.isEmpty && !busy
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Email address", text: $email)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Your name (shown as sender)", text: $displayName)
                    SecureField("Password or app password", text: $password)
                } header: {
                    Text("Company email")
                } footer: {
                    Text("Many providers (Google Workspace, Microsoft 365, Hostinger) need an app password for mail apps. Turn on two-step sign-in in your mail account, then create one.")
                }

                Section {
                    Button {
                        applyGuess()
                    } label: {
                        Text("Fill servers from my address")
                    }
                    .disabled(!email.contains("@"))
                    Button {
                        findServers()
                    } label: {
                        HStack {
                            if finding { ProgressView() }
                            Text(finding ? "Looking for servers…" : "Find servers automatically")
                        }
                    }
                    .disabled(!email.contains("@") || finding)
                } footer: {
                    Text("Server names are filled as you type. Sign in tries the listed servers first, then other common server names for your domain, so you can leave these fields as they are.")
                }

                Section("Incoming mail (IMAP)") {
                    TextField("IMAP host", text: $imapHost)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("IMAP port", text: $imapPort)
                        .keyboardType(.numberPad)
                }

                Section("Outgoing mail (SMTP)") {
                    TextField("SMTP host", text: $smtpHost)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("SMTP port", text: $smtpPort)
                        .keyboardType(.numberPad)
                    Toggle("Use STARTTLS (usually port 587)", isOn: $startTLS)
                }

                if let m = info {
                    Section {
                        Text(m).foregroundStyle(.secondary).font(.footnote)
                    }
                }

                if let m = message {
                    Section {
                        Text(m).foregroundStyle(.red).font(.footnote)
                        NavigationLink("Open server log") {
                            SignInLogView()
                        }
                    }
                }

                Section {
                    NavigationLink("Server log (sign-in details)") {
                        SignInLogView()
                    }
                } footer: {
                    Text("Shows every server the app tried and the full error text from each try. Open it and tap Copy if sign-in fails.")
                }

                Section {
                    Button {
                        signIn()
                    } label: {
                        HStack {
                            if busy { ProgressView() }
                            Text(busy ? "Signing in… trying servers" : "Sign in")
                        }
                    }
                    .disabled(!canSignIn)
                } footer: {
                    if busy {
                        Text("Sign in tries your listed servers and other common servers for your domain. This can take up to a minute.")
                    }
                }
            }
            .navigationTitle("MailTrack")
            .onChange(of: email) { _, _ in
                applyGuess()
            }
        }
    }

    private func signIn() {
        message = nil
        info = nil
        busy = true
        let acc = buildAccount()
        let pw = password
        Task {
            do {
                try await model.signIn(account: acc, password: pw)
            } catch {
                message = error.localizedDescription
            }
            busy = false
        }
    }
}

// MARK: - Server log

struct SignInLogView: View {
    @EnvironmentObject var model: AppModel
    @State private var copied = false

    var body: some View {
        List {
            if model.signInLog.isEmpty {
                Text("No sign-in tries yet. Tap Sign in and the log will fill here.")
                    .foregroundStyle(.secondary)
            }
            ForEach(model.signInLog) { e in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(e.server.isEmpty ? e.stage : "\(e.stage) — \(e.server)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(e.ok ? "OK" : "FAILED")
                            .font(.caption).bold()
                            .foregroundStyle(e.ok ? Color.green : Color.red)
                    }
                    Text(e.message)
                        .font(.footnote)
                        .foregroundStyle(e.ok ? Color.primary : Color.red)
                        .textSelection(.enabled)
                    Text(e.time, format: .dateTime.hour().minute().second())
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
            }
        }
        .navigationTitle("Server log")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    UIPasteboard.general.string = SignInLog.text(model.signInLog)
                    copied = true
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .disabled(model.signInLog.isEmpty)
            }
            ToolbarItem(placement: .topBarLeading) {
                Button("Clear") {
                    model.clearSignInLog()
                    copied = false
                }
                .disabled(model.signInLog.isEmpty)
            }
        }
    }
}

// MARK: - Inbox

struct InboxView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        NavigationStack {
            List {
                if let err = model.errorMessage {
                    Section {
                        Text(err).foregroundStyle(.red).font(.footnote)
                    }
                }
                ForEach(model.inbox) { item in
                    NavigationLink(value: item.uid) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(displayName(item.from))
                                    .font(.subheadline)
                                    .fontWeight(item.seen ? .regular : .bold)
                                    .lineLimit(1)
                                Spacer()
                                Text(AppModel.timeString(item.date))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Text(item.subject)
                                .font(.subheadline)
                                .foregroundStyle(item.seen ? .secondary : .primary)
                                .lineLimit(2)
                        }
                    }
                }
                if model.inbox.isEmpty && model.inboxLoaded && !model.loadingInbox {
                    Text("No messages in the inbox.")
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Inbox")
            .navigationDestination(for: Int.self) { uid in
                MessageView(uid: uid)
            }
            .refreshable {
                await model.loadInbox(force: true)
            }
            .overlay {
                if model.loadingInbox && model.inbox.isEmpty {
                    ProgressView()
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await model.loadInbox(force: true) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .task {
                await model.loadInbox(force: false)
            }
        }
    }

    private func displayName(_ from: String) -> String {
        if let i = from.firstIndex(of: "<") {
            let name = from[..<i].trimmingCharacters(in: CharacterSet(charactersIn: " \""))
            if !name.isEmpty { return name }
        }
        return from
    }
}

struct MessageView: View {
    @EnvironmentObject var model: AppModel
    let uid: Int
    @State private var loaded: MailBody?
    @State private var errorText: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if let b = loaded {
                    Text(b.subject).font(.title3).bold()
                    Text("From: \(b.from)").font(.caption).foregroundStyle(.secondary)
                    Text("To: \(b.to)").font(.caption).foregroundStyle(.secondary)
                    Text(AppModel.timeString(b.date)).font(.caption).foregroundStyle(.secondary)
                    Divider()
                    Text(b.text).font(.body).textSelection(.enabled)
                } else if let e = errorText {
                    Text(e).foregroundStyle(.red)
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.top, 40)
                }
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Message")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do {
                loaded = try await model.message(uid: uid)
            } catch {
                errorText = error.localizedDescription
            }
        }
    }
}

// MARK: - Compose

struct ComposeView: View {
    @EnvironmentObject var model: AppModel

    @State private var to = ""
    @State private var subject = ""
    @State private var bodyText = ""
    @State private var sending = false
    @State private var alertText: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("To") {
                    TextField("name@company.com (separate with commas)", text: $to)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Section("Subject") {
                    TextField("Subject", text: $subject)
                }
                Section("Message") {
                    TextEditor(text: $bodyText)
                        .frame(minHeight: 220)
                }
                Section {
                    Button {
                        send()
                    } label: {
                        HStack {
                            if sending { ProgressView() }
                            Text(sending ? "Sending…" : "Send with open tracking")
                        }
                    }
                    .disabled(sending || to.trimmingCharacters(in: .whitespaces).isEmpty)
                } footer: {
                    Text("A tiny hidden image is added to the email. When the receiver opens it, the Opens tab and a notification show it. If the receiver's mail app blocks images, the open is not seen.")
                }
            }
            .navigationTitle("Write")
            .alert(alertText ?? "", isPresented: Binding(get: { alertText != nil }, set: { if !$0 { alertText = nil } })) {
                Button("OK", role: .cancel) {}
            }
        }
    }

    private func send() {
        sending = true
        Task {
            let err = await model.send(to: to, subject: subject, body: bodyText)
            sending = false
            if let err = err {
                alertText = err
            } else {
                to = ""
                subject = ""
                bodyText = ""
                alertText = "Sent. When the receiver opens it, the open appears in the Opens tab and you get a notification."
            }
        }
    }
}

// MARK: - Opens

struct TrackedView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        NavigationStack {
            List {
                if let err = model.errorMessage {
                    Section {
                        Text(err).foregroundStyle(.red).font(.footnote)
                    }
                }
                if model.tracked.isEmpty {
                    Text("No tracked emails yet. Send one from the Write tab.")
                        .foregroundStyle(.secondary)
                }
                ForEach(model.tracked) { m in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(m.subject).font(.subheadline).bold()
                        Text("To: \(m.to)").font(.caption).foregroundStyle(.secondary)
                        Text("Sent \(AppModel.timeString(m.date))").font(.caption).foregroundStyle(.secondary)
                        if let last = m.opens.last {
                            Label(
                                "Opened \(m.opens.count) time\(m.opens.count == 1 ? "" : "s") — last \(AppModel.timeString(last.date))",
                                systemImage: "checkmark.circle.fill"
                            )
                            .font(.caption)
                            .foregroundStyle(.green)
                        } else {
                            Label("Not opened yet", systemImage: "circle")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("Opens")
            .refreshable {
                await model.refreshTracker()
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await model.refreshTracker() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .task {
                await model.refreshTracker()
            }
        }
    }
}

// MARK: - Settings

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @State private var trackerURL = ""
    @State private var note: String?
    @State private var confirmSignOut = false

    private var version: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(v) (\(b))"
    }

    var body: some View {
        NavigationStack {
            Form {
                if let acc = model.account {
                    Section("Account") {
                        LabeledContent("Email", value: acc.email)
                        LabeledContent("IMAP", value: "\(acc.imapHost):\(acc.imapPort)")
                        LabeledContent("SMTP", value: "\(acc.smtpHost):\(acc.smtpPort)\(acc.smtpStartTLS ? " STARTTLS" : "")")
                    }
                }
                Section {
                    TextField("Tracker address", text: $trackerURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    Button("Save tracker address") {
                        model.updateTrackerURL(trackerURL)
                        note = "Saved."
                        Task { await model.refreshTracker() }
                    }
                } header: {
                    Text("Open tracker")
                } footer: {
                    Text("The Cloudflare Worker that records opens. Only change this if you deploy your own copy.")
                }
                Section {
                    Button("Refresh opens now") {
                        Task { await model.refreshTracker() }
                    }
                    Button("Sign out", role: .destructive) {
                        confirmSignOut = true
                    }
                }
                if let n = note {
                    Section {
                        Text(n).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section("About") {
                    LabeledContent("Version", value: version)
                    NavigationLink("Sign-in server log") {
                        SignInLogView()
                    }
                    Text("Notifications are checked while the app is open, when you come back to it, and about every 15 minutes in the background when iOS allows it.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
            .onAppear {
                trackerURL = model.account?.trackerURL ?? TrackerClient.defaultBase
            }
            .confirmationDialog("Sign out of MailTrack?", isPresented: $confirmSignOut, titleVisibility: .visible) {
                Button("Sign out", role: .destructive) {
                    model.signOut()
                }
                Button("Cancel", role: .cancel) {}
            }
        }
    }
}
