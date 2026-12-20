# MailTrack — repo handoff

Last updated: 2026-12-20

## Shipped build

- **1.5 (build 2)** — commit `81d8dc4`, run `50672543840` on `soryrdh/MailTrack` (macos-15-intel leg succeeded), artifact `17385265665`, IPA **1,642,227 bytes**, md5 `4f7c3b26fd82dc88e8db80d994bc3a7a`, arm64, bundle `org.iadvocacy.mailtrack`, version 1.5 (2), with the app icon (`Assets.car`, `AppIcon60x60@2x.png`, `CFBundleIconName` in the plist). On `G:\\My Drive\\MailTrack.ipa`, `artifacts/MailTrack-unsigned.ipa` and `artifacts/build-2/MailTrack-unsigned.ipa` (md5 identical). Release `build-2` "MailTrack 1.5 (build 2)" on `soryrdh` (id `490359900`, asset `912335043`), `aloayeigueh-stack` (id `490361808`, asset `912344929`) and `n2dckjj6nn-arch` (id `490361978`, asset `912345846`), asset `MailTrack-unsigned.ipa`; both mirror assets downloaded back with the same md5. **Compile and md5 only: no phone has run it.** The owner tried 1.0 and said: "i input the correct details, it wont login" and asked "add an app icon". This build answers both, not yet tried on a real server or phone.
- **Previous shipped build: 1.0 (build 1)** — commit `87d0790`, run `50667781067`, artifact `17382771633`, IPA **215,347 bytes**, md5 `59f1db25c6716064b647b1a93671f7f0`, release `build-1` (mirror ids `490325511` / `490325637`).
- **Next step:** install `G:\\My Drive\\MailTrack.ipa` (1.5, build 2), sign in with the company address and an app password (server fields fill in as you type; Sign in also tries other servers), read the inbox, send a tracked mail, open it elsewhere with images allowed, check the Opens tab and the notification. If a bug shows, bump `MARKETING_VERSION` 1.5 → 2.0 and `CURRENT_PROJECT_VERSION` 2 → 3 in `project.yml`. Still open in the portfolio handoff: §5 item 3 names NOOK n116 while shipped is n129.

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
- `MailTrack/IMAPClient.swift` — IMAP over TLS 993 (STARTTLS on 143): login,
  SELECT INBOX, UID FETCH headers of the last 50, UID FETCH one message, mark seen.
- `MailTrack/SMTPClient.swift` — SMTP: implicit TLS (465) or STARTTLS (587),
  AUTH PLAIN/LOGIN, dot-stuffed DATA.
- `MailTrack/ServerFinder.swift` — finds servers at sign-in: Mozilla autoconfig
  (`autoconfig.<domain>`, `autoconfig.thunderbird.net/v1.1/<domain>`), MX lookup
  over DNS-over-HTTPS (Cloudflare) mapped to known providers, then common hosts
  (`mail.`, `imap.`/`smtp.`) on IMAP 993/143 and SMTP 465/587 STARTTLS. Tries
  IMAP sign-in then SMTP sign-in per candidate (10 s connect timeout) and saves
  the first full match. If IMAP works but SMTP does not, that account is kept.
- `MailTrack/MIME.swift` — builds multipart/alternative text + HTML with the
  pixel `<tracker>/open/<id>.gif`; parses incoming headers, encoded words,
  quoted-printable/base64 parts, HTML-only bodies (tags stripped).
- `MailTrack/Tracker.swift` — registers sent mails, polls opens.
- `MailTrack/AppModel.swift` — state, Keychain password, local sent log,
  local notifications for new opens, BGAppRefreshTask `com.iadvocacy.mailtrack.refresh`.
- `MailTrack/Views.swift` — Setup (server fields fill as the email is typed;
  "Find servers automatically" button), Inbox, Message, Write, Opens, Settings.
- `MailTrack/Models.swift` — Account (with server guess for common providers),
  MailSummary, MailBody, TrackedMail.
- `MailTrack/Assets.xcassets/AppIcon.appiconset/AppIcon.png` — 1024×1024 opaque
  RGB PNG: white envelope with a green check dot on a blue-to-teal background
  (made with the image generator). `ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon`
  and `CFBundleIconName: AppIcon` in `project.yml`.

## Build

`project.yml` (XcodeGen) → `.github/workflows/ios.yml` (macos-15-intel +
macos-26, unsigned IPA, release `build-<run>` with asset
`MailTrack-unsigned.ipa`). Repo is public on `soryrdh`, so no public window
switch is needed. `scripts/build-public.ps1` waits for the newest run and
downloads the IPA artifact into `artifacts/build-<run>/`.

## Limits not yet solved

- No push from the Worker (APNs needs a paid Apple Developer key). The app polls
  on open, on foreground, and about every 15 minutes in the background when iOS
  allows it.
- Open tracking is an image pixel: blocked images and Apple Mail preloading
  limit it.
- No reply/forward, no attachments, no delete. Password is an app password
  (most providers refuse the account password for mail apps).
- Sign-in cannot be checked here: no Mac and no phone. A mailbox that needs
  OAuth (no password sign-in) will not work.
