# Competitive landscape

> Research report produced on 11 November 2026 by a Claude Sonnet research agent. The text below is the agent's report as delivered, unedited. Check a claim against its source before relying on it.

**Coverage note:** Many primary pages (Clue help, Mozilla, Apple support) returned 403 or were truncated, so several claims rest on search snippets. Periodical and Read Your Body returned nothing usable. Floriva and similar "comparison" sites are competitor SEO pages and I excluded them.

**Comparison (as far as verified)**

| App | Positioning / pregnancy focus | Sharing | Business model, platform, data | Scale |
|---|---|---|---|---|
| Flo | Mass-market, cycle plus pregnancy/TTC modes, heavy content | "Flo for Partners": one "partner" via pairing code, read-only calendar and insights. Partner notified on mode switch. Basic access is free ([help](https://help.flo.health/hc/en-us/articles/19872048333972-What-data-will-be-shared-with-my-partner), [free](https://help.flo.health/hc/en-us/articles/20524949465876-Do-I-need-to-have-a-subscription-to-access-Flo-for-Partners)) | Freemium with Premium subscription. Native, cloud. Anonymous Mode exists. FTC 2021 and $8M 2025 settlements ([Mozilla coverage](https://cyberinsider.com/mozilla-study-ranks-euki-as-the-most-private-period-tracker/)) | About 80M MAU (secondary sources, no primary found) |
| Clue | Science-led, deliberately gender-neutral, Pregnancy mode exists | Clue Connect: ONE person at a time, one-way only, invite code, recipient needs an account, Clue Plus only ([help](https://support.helloclue.com/hc/en-us/articles/14582034397597-How-can-I-share-my-cycle-with-someone-using-Clue-Connect)) | Freemium, Clue Plus, price varies by region. Native, German company | Not verified |
| Apple Cycle Tracking | Built into Health, includes pregnancy log, iOS 27 adds perimenopause detection ([MacRumors](https://macrumors.com/2026/06/08/ios-27-adds-perimenopause-and-menopause-tracking)) | Health Sharing: choose topics per person, including individual Cycle Tracking toggles, to multiple people ([guide](https://nerdschalk.com/share-health-data-iphone/)) | Free, iOS only, local, encrypted | Not verified |
| Stardust | Astrology/"moon" brand, young users | Friends via cycle code, compatibility scores, plus Partner Mode via text invite ([FAQ](https://app-human.stardust.app/faq)). Paywall boundary unverified | Subscription "Stardust Super". Mozilla scored it 2/10 for sending symptom data to RudderStack ([ppc.land](https://ppc.land/mozilla-rates-stardust-2-of-10-over-symptom-data-sent-to-third-parties/)). Earlier E2EE claims were retracted ([TechCrunch](https://techcrunch.com/2022/06/27/stardust-period-tracker-phone-number)) | Not verified |
| Natural Cycles | FDA-cleared contraception and TTC. Fertility-first, the opposite of our aim | "Partner View" shares fertility insights ([site](https://www.naturalcycles.com/nc-birth-control)) | Subscription (price not found). Needs temperature or wearable data. Sixth FDA clearance July 2026 ([FemTech Insider](https://femtechinsider.com/natural-cycles-receives-sixth-fda-clearance-for-ai-powered-fertility-algorithm/)) | Not verified |
| Ovia | Cycle and pregnancy, with an employer-benefit channel | Add a spouse, partner or friend to share daily updates ([App Store](https://apps.apple.com/app/570244389)). Scoping not found | Labcorp-owned. Aggregated data may reach employers for plan-sponsored users (second-hand, via Washington Post) | Not verified |
| Glow / Eve | Legacy fertility/pregnancy-family brand | Not checked | Still updated Aug 2026 ([AppFollow](https://apps.appfollow.io/ios/glow-eve-period-tracker/1002275138?country=ee)). About 2.5M Android installs (aggregator) | Low |
| Euki | Sexual and reproductive health, explicitly for queer, trans and gender non-conforming people | None found, and none appears to exist | Free, non-profit, open source. Local storage, no account, PIN and decoy screen, auto-delete. Mozilla July 2026: 10/10 ([ibis](https://www.ibisreproductivehealth.org/node/1037), [Mozilla review](https://www.mozillafoundation.org/en/privacynotincluded/period-tracker)) | Not verified |
| Drip | Feminist, open source, symptothermal fertility awareness | None found | GPL, local-only, password and export, on F-Droid and iOS ([App Store](https://apps.apple.com/us/app/drip/id1584564949)). Rated 4.2 from 48 ratings | Small |
| Spot On (Planned Parenthood) | Plain cycle tracker, no account needed | None found | Core features did not share data. Mozilla found the in-app browser leaks to Google and Microsoft, score 5/10. Storage claims conflict ([Tom's Guide](https://www.tomsguide.com/us/period-tracker-app-flaws-summercon,news-30369.html)) | Not verified |
| Moody Month | Hormone/mood forecasts, programmes, journaling | None found | US $7.99 monthly, $36.99 yearly, $109.99 lifetime. Wearable integrations ([App Store](https://apps.apple.com/us/app/id1414905792?l=en-us)) | Not verified |
| Periodical, Read Your Body | Not found | Not found | Not found | Unverified |

Newer privacy-first entrants (sCycle, Azallea, Hush, Simple Cycle) are on-device and iOS-only, with no sharing mentioned ([App Store](https://apps.apple.com/app/id6770386399)). Gloz appears only in press-release pages, which I'd treat as marketing. I found no dedicated queer or trans-focused tracker launched in 2026.

**Synthesis**

- **Table stakes (inferred from listings):** period start and end logging; flow, symptoms, mood and sex logging; calendar with predicted period; reminders; PIN or biometric lock; export or delete data; Apple Health or wearable import.
- **Onboarding (partly inferred):** I could not verify the onboarding flows themselves. Apple's setup asks for last period dates and typical lengths ([Apple](https://support.apple.com/120356)). Flo and Clue lean on goal or mode questions, which in practice means a pregnancy or TTC choice. Your cycle-first, no-mode design avoids that question.
- **Predictions:** Flo widens its fertile window to about 14 days when it cannot predict cycle length reliably ([Flo](https://flo.health/flo-accuracy)). Clue shows predicted days, and its advanced predictions sit in Clue Plus. I did not verify how either app shows a range versus a single day. Showing a range, with honesty about uncertainty, is the better pattern for irregular cycles.
- **Home screen and tap counts:** Not verified from sources.
- **Sharing is the clearest gap.**
  - Flo and Clue allow one partner.
  - Clue's sharing is one-way and paywalled.
  - Flo's partner label is built into the product.
  - Stardust has a friends list, but it is gamified and runs on a leaky app.
  - Apple is the only one with multi-person, per-category sharing, but it is iOS-only and not cycle-specific.
- **Privacy gap:** Only Euki, Drip and the small on-device apps are truly local, and none offers sharing. Mozilla rated the big apps worse (Clue 8, Flo 7, Stardust 2). The market is split between "private with no sharing" and "shared but cloud-hosted."
- **Inclusion gap:** Euki and Clue are inclusive in tone, and Clue is the only mainstream tracker built to be gender-neutral. Flo, Ovia, Glow and Natural Cycles still centre pregnancy or fertility. I found no tracker pairing gender-neutral design with granular multi-person sharing.
- **Already doing your plan:** None fully. Apple is the closest on sharing granularity, and Euki the closest on privacy and inclusion.
- **Web/PWA:** I found no mainstream web-first tracker, so this is a distinct form factor. It brings a storage-persistence risk, not researched, since browsers can evict local data.
- **Design risk (inference):** On-device-first plus sharing with multiple people needs an end-to-end encrypted sync or relay. No competitor demonstrates this, and Stardust's retracted E2EE claims show how easy it is to get wrong.
- **Not verified:** Clue and Natural Cycles scale; current pricing for Flo, Clue and Natural Cycles; Ovia and Glow sharing scope; Periodical and Read Your Body.
