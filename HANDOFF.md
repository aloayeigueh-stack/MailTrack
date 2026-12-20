# MailTrack — repo handoff

Last updated: 2026-12-20

## Shipped build

- **1.0 (build 1)** — commit `87d0790`, run `50667781067` on `soryrdh/MailTrack` (macos-15-intel leg succeeded), artifact `17382771633`, IPA **215,347 bytes**, md5 `59f1db25c6716064b647b1a93671f7f0`, arm64, bundle `org.iadvocacy.mailtrack`, version 1.0 (1). On `G:\\My Drive\\MailTrack.ipa` and `artifacts/MailTrack-unsigned.ipa` (md5 identical). Release `build-1` on `soryrdh`, `aloayeigueh-stack` (id `490325511`) and `n2dckjj6nn-arch` (id `490325637`), asset `MailTrack-unsigned.ipa`. **Compile and md5 only: no phone has run it.**
- **Next step:** install the IPA, sign in with the company address and an app password, read the inbox, send a tracked mail, open it on another address with images allowed, check the Opens tab and the notification. Next version 1.5 (build 2).

## What it is

An iPhone app (SwiftUI, iOS 17, no third-party packages) to sign in to a company
domain mailbox over IMAP/SMTP, read the inbox, send email, and get a local
notification when a sent email is opened. Bundle id `org.iadvocacy.mailtrack`,
display name MailTrack.

## Tracker Worker

- Cloudflare Worker `mailtrack-tracker`, deployed at
  `https://mailtrack-tracker.iadvocay.workers.dev`, binding `DB` → D1
  `mailtrack` (id `8736fc58-4464-4eaa-ae76-df45eec0c9ac`, account
  `9568e14859981d3691b01ca9bf197609`). Source: `worker/worker.js`,
  `worker/wrangler.jsonc`. Deploy from `worker/` with
  `wrangler deploy --outdir "$TEMP/mt-wr"` (the in-project `.wrangler/tmp`
  gave "Access is denied" on this PC; `no_bundle: true` is set).
- Tables are created on first request: `mails(id, device, to_addr, subject,
  sent_at)` and `opens(id, mail_id, at, ua)`.
- Routes: `POST /api/sent`, `GET /open/<id>.gif`, `GET /api/opens?device=`,
  `GET /api/health`. Checked live with curl on 2026-12-20.

## App

- `MailTrack/NetStream.swift` — CFStream socket with line/exact reads and TLS.
- `MailTrack/IMAPClient.swift` — IMAP over TLS 993: login, SELECT INBOX,
  UID FETCH headers of the last 50, UID FETCH one message, mark seen.
- `MailTrack/SMTPClient.swift` — SMTP: implicit TLS (465) or STARTTLS (587),
  AUTH PLAIN/LOGIN, dot-stuffed DATA.
- `MailTrack/MIME.swift` — builds multipart/alternative text + HTML with the
  pixel `<tracker>/open/<id>.gif`; parses incoming headers, encoded words,
  quoted-printable/base64 parts, HTML-only bodies (tags stripped).
- `MailTrack/Tracker.swift` — registers sent mails, polls opens.
- `MailTrack/AppModel.swift` — state, Keychain password, local sent log,
  local notifications for new opens, BGAppRefreshTask `com.iadvocacy.mailtrack.refresh`.
- `MailTrack/Views.swift` — Setup, Inbox, Message, Write, Opens, Settings.
- `MailTrack/Models.swift` — Account (with server guess for common providers),
  MailSummary, MailBody, TrackedMail.

## Build

`project.yml` (XcodeGen) → `.github/workflows/ios.yml` (macos-15-intel +
macos-26, unsigned IPA, release `build-<run>` with asset
`MailTrack-unsigned.ipa`). Repo is public on `soryrdh`, so no public window
switch is needed.

## Limits not yet solved

- No push from the Worker (APNs needs a paid Apple Developer key). The app polls
  on open, on foreground, and about every 15 minutes in the background when iOS
  allows it.
- Open tracking is an image pixel: blocked images and Apple Mail preloading
  limit it.
- No reply/forward, no attachments, no delete. Password is an app password
  (most providers refuse the account password for mail apps).
