# Privacy track record and technical approaches

> Research report produced on 11 November 2026 by a Claude Opus research agent. The text below is the agent's report as delivered, unedited. Check a claim against its source before relying on it.

**Cycle-tracking app privacy: research report (as of 11 Nov 2026)**

How each claim is marked: **[V]** checked against the cited source. **[S]** taken from a secondary or vendor source only. **[I]** my inference. **[U]** could not confirm.
These sources were unreachable: CourtListener (403), Mozilla Foundation pages (403), the ICO 2024 page (404), Consumer Reports (paywall), and the Flo Anonymous Mode whitepaper (not retrieved).

## A. Track record

- **FTC v Flo (order finalised June 2021).** Flo shared users' health data with the analytics arms of Facebook and Google despite promising not to. The order requires affirmative consent before sharing, deletion requests to recipients, and notice to users. Two commissioners said Flo should also have been charged under the Health Breach Notification Rule (HBNR). [V] https://www.ftc.gov/system/files/documents/cases/flo_health_analysis.pdf
- **FTC v Premom (2023).** Second-ever HBNR case. $100k civil penalty plus $100k to states, and a ban on sharing health data for advertising. [V] https://www.ftc.gov/node/81002. Whether the court approved it: [U].
- **Glow (California AG, 2020).** $250k penalty and privacy-by-design obligations. No breach was involved. [V] https://www.wilmerhale.com/en/insights/blogs/wilmerhale-privacy-and-cybersecurity-law/20200929-california-settles-with-glow-app-over-alleged-privacy-and-security-violations
- **Ovia.** 2019 reporting that employers received aggregated data. I found no regulator action. [S]
- **Frasco v Flo, N.D. Cal. (the class action).**
  - Settlements total $59.5M: Google $48M, Flo $8M, Flurry $3.5M. Preliminary approval was granted 22 Apr 2026. [S] https://settlementinsight.com/flo-app-lawsuit
  - A jury found Meta liable under California's wiretap law (CIPA) on 1 Aug 2025, and Meta's post-trial motions were denied. [V] https://therecord.media/judge-rejects-meta-attempt-overturn-flo-privacy-lawsuit
  - Plaintiffs asked for a judgment of about $1.1B covering about 222k California members. The same tracker says that at the 29 Oct 2026 hearing the court took final approval under advisement and denied the judgment motion pending a claims procedure. [U] Single tracker site citing MLex, with inconsistent dates.
- **UK and EU.**
  - The ICO began reviewing period apps in Sept 2023. [V] https://ico.org.uk/about-the-ico/media-centre/news-and-blogs/2023/09/ico-to-review-period-and-fertility-tracking-apps
  - In Feb 2024 it reportedly found "no serious compliance issues". [S] ITPro only.
  - Bits of Freedom filed a GDPR Article 9 complaint against Flo with the Dutch regulator (AP) in May 2026. [V] https://www.bitsoffreedom.nl/wp-content/uploads/2026/05/20260528-concept-klacht-bitsoffreedom-flo-ap-final.pdf
  - In Aug 2026 the AP warned users about period apps and said it may investigate. [V] https://nltimes.nl/2026/08/04/dutch-privacy-agency-warns-risks-period-tracking-apps
- **After Dobbs.**
  - Clue said GDPR protects its users and that it would refuse US requests. [V, company statement] https://helloclue.com/articles/abortion/clue-s-response-to-roe-vs-wade
  - Stardust advertised end-to-end encryption. TechCrunch found phone numbers going to Mixpanel and no end-to-end encryption, and the claims were withdrawn. [V] https://techcrunch.com/2022/06/27/stardust-period-tracker-phone-number
  - The Nebraska prosecution used Facebook messages, not period-app data. [V] https://techcrunch.com/2023/07/11/teen-and-mom-plead-guilty-to-abortion-charges-based-on-facebook-data
- **Independent assessments.**
  - Privacy International (2019) found Maya and MIA sending data to Facebook as soon as the app opened, before consent. [S] https://thenextweb.com/news/period-tracker-apps-caught-sharing-sensitive-health-data-with-facebook
  - Mozilla 2022: 18 of 25 products got its warning label, and Euki was the only "Best Of". [S]
  - Mozilla, July 2026, based on network-traffic testing: Euki 10, Clue 8, Flo 7, Period Calendar 6, Spot On 5, Stardust 2. Euki was marked down only for trackers in its in-app browser. Stardust sent reproductive data to RudderStack. [S] https://cyberinsider.com/mozilla-study-ranks-euki-as-the-most-private-period-tracker/
  - Consumer Reports rated Drip, Euki and Periodical best. [S]
- **Law to know (not legal advice).**
  - **GDPR / UK GDPR:** health data is special category, so you need explicit consent. [V, AP article above]
  - **Washington's My Health My Data Act:** [V] https://app.leg.wa.gov/RCW/default.aspx?cite=19.373.030
    - Covers reproductive and sexual health information.
    - Consent cannot come from general terms of use.
    - Sharing needs consent separate from collection consent.
    - Private right of action.
    - Applies to anyone targeting Washington consumers. The small-business compliance date has already passed.
  - **FTC HBNR:** covers health apps, and an unauthorised disclosure counts as a breach. Notice is due within 60 days. Encrypted data generally falls outside the rule. Penalty up to $53,088 per violation. [V] https://www.ftc.gov/business-guidance/resources/complying-ftcs-health-breach-notification-rule-0
  - **New York health privacy bill:** vetoed Dec 2025. A revised bill passed in June 2026, and whether it was signed is [U].

## B. How the "private" apps work

- **Euki:** data on the device, no account, a PIN that cannot be recovered, a decoy screen, and scheduled auto-delete. No backup. [S, Mozilla]
- **Drip:** open source, and data stays on the phone. [V] https://dripapp.org. At-rest encryption and the password feature: [U].
- **Periodical (Android):** open source, backup to a memory card. [V] https://f-droid.org/packages/de.arnowelzel.android.periodical/
- **Apple Health:**
  - On the device, Health data is locked 10 minutes after the device locks.
  - iCloud sync is end-to-end encrypted with keys on the user's trusted devices. [V] https://support.apple.com/guide/security/sec88be9900f/web
  - Sharing with another person is end-to-end encrypted (iOS 15 or later). When you stop sharing, the recipient's device deletes the history it received. [V] https://www.apple.com/legal/privacy/data/en/health-app/
  - Whether Cycle Tracking data can be shared this way: [U].
- **Clue:** account on servers in Germany and Ireland. Clue Connect shares with one person only, shows cycle phases only, and needs a Plus subscription. [V] https://support.helloclue.com/hc/en-us/articles/14582034397597
- **Flo Anonymous Mode:** requests travel through a Cloudflare relay (Oblivious HTTP), so Flo cannot link data to a name or email. Data cannot be recovered on a new phone. [V] https://flo.health/privacy-portal/anonymous-mode-faq. This separates identity from data; it is not end-to-end encryption, and Flo still processes the health data. [I]
- **Natural Cycles:** "Go Anonymous" turns off Partner View. [V] https://help.naturalcycles.com/hc/en-us/articles/20116990594333-What-is-Go-Anonymous
- **The gap:** Apple is the only one with documented end-to-end encrypted sharing. The others treat anonymity and sharing as a trade-off, and users of the local-only apps lose their data when they change phones. Your design targets that gap. [I]

## C. Design guidance

1. **Key model (all [I]).**
   - **Option (a), per-category keys:** each category is encrypted under a key that is wrapped to each viewer's public key (HPKE, or libsodium `crypto_box_seal`, as Ente does: https://ente.io/architecture). Revoking means deleting that viewer's wrapped keys and rotating to a new key for the remaining viewers, as Keybase does when a member is removed: https://book.keybase.io/docs/teams/clkr.
   - **Option (b), per-viewer blobs (recommended):** cycle data is tiny, so encrypt each viewer's filtered view directly to that viewer. There is no shared group key. Revoking means you stop uploading and delete their blob. Switching off a category means leaving it out.
   - **MLS (RFC 9420)** is built for many-writer groups and is overkill here. The ts-mls README itself asks for an independent security review. [V]
2. **What revocation can honestly promise.**
   - Comparable products admit the same limit:
     - 1Password: removal "isn't cryptographically enforced", keys are not changed, and a member who kept the key can decrypt future data. [V] https://agilebits.github.io/security-design/leopard.html
     - Bitwarden: offline clients keep a read-only copy for a while after removal. [V] https://bitwarden.com/help/remove-users/
   - So promise this [I]:
     - Within a minute, the server deletes the viewer's keys and blobs and refuses their fetches.
     - New data uses fresh keys.
     - The viewer's app deletes what it already has on its next check, but that cannot be guaranteed (screenshots, modified clients).
   - Enforce it on the server at fetch time. Push cannot do it, because WebKit allows no silent push: every push must show a notification. [V] https://webkit.org/blog/16535/meet-declarative-web-push/
3. **The server is trusted in two ways.**
   - It serves the JavaScript that holds the keys, so one malicious deploy can steal them. WAICT (Cloudflare, Mozilla and others) is early-stage and gives detection, not prevention. [V] https://blog.cloudflare.com/improving-the-trustworthiness-of-javascript-on-the-web/
   - 1Password admits a server could hand out false public keys. [V] Verify viewers outside the server, for example a key fingerprint in the invite link's URL fragment, or a QR code exchanged in person. [I]
4. **Metadata leaks the cycle.** The operator can see when the bleed category's ciphertext changes, and the timing alone reveals the cycle. Sync on a fixed schedule as one padded blob, and encrypt category names. [I]
5. **Weaknesses of a PWA.**
   - **Storage and eviction:** Safari deletes script-written data after 7 days of browser use with no interaction. Home Screen apps get the same quota, and `persist()` is granted by heuristics such as being installed to the Home Screen. [V] https://developer.mozilla.org/en-US/docs/Web/API/Storage_API/Storage_quotas_and_eviction_criteria and https://webkit.org/blog/14403/updates-to-storage-policy/
   - **Install before first use:** a Safari tab and the Home Screen app have separate storage, so prompt users to install before they log anything. [S] https://web.dev/articles/storage-for-the-web
   - **Platform risk:** Apple briefly removed EU Home Screen web apps in iOS 17.4 (Feb 2024), then reversed. [V] https://www.macrumors.com/2024/02/15/ios-17-4-web-apps-removed-apple/
   - **No Secure Enclave:** WebCrypto keys are software keys, and "non-extractable" only stops JavaScript from exporting them. [I] X25519 and Ed25519 are now available in all major browser engines. [S] https://blogs.igalia.com/jfernandez/?p=1913
   - **Biometric lock:** use WebAuthn with user verification. The PRF extension can derive the key that unlocks local data, so the lock protects the data itself, not just the screen.
     - Support: iOS and macOS Safari 18+, Android Chrome, and Windows Hello only since Feb 2026.
     - iOS 18.0–18.3 had data-loss bugs, and losing the passkey means losing the data.
     - [S, vendor source] https://www.corbado.com/blog/passkeys-prf-webauthn
     - Keep a passcode with Argon2id as the fallback.
   - **Push on iOS:** only for Home Screen apps, and permission must be requested from a user tap. [V] https://webkit.org/blog/13878/web-push-for-web-apps-on-ios-and-ipados/

## Do's and don'ts

**Do**
- Make zero third-party requests, ever: no analytics SDKs, CDN fonts, error reporters or in-app browser. The failures above came from exactly these: Maya calling Facebook at launch, Flo's device ID reaching AppsFlyer, and Euki's in-app browser.
- Encrypt everything on the client before the server holds it.
- Get separate, specific consent for each share.
- Offer an encrypted export and recovery-code backup, and state plainly that there is no other recovery.
- Prompt for Home Screen install before the first entry, and call `persist()`.
- Show a "who sees what" list, and verify each viewer outside the server.
- Use generic notification text that the user chooses.

**Don't**
- Don't say "end-to-end encrypted" or "anonymous" loosely (Stardust).
- Don't promise that revocation erases what a viewer has already seen.
- Don't rely on push or on deletion by the viewer's app to enforce revocation.
- Don't make a passkey the only key.
- Don't leave category names or update timing visible to the server.
- Don't use MLS for a one-writer design.
