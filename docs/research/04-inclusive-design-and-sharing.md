# Inclusive design and sharing

> Research report produced on 11 November 2026 by a Claude Opus research agent. The text below is the agent's report as delivered, unedited. Check a claim against its source before relying on it.

# Inclusive cycle tracking and sharing: what the research says about the draft

**How claims are marked:** **[V]** means I read the page itself. **[S]** means I only saw an abstract or search snippet. **[I]** marks my own inference. I could not open these sources: Kosher (403 error), Lowik (captcha), Ragosta, Freed, Levy & Schneier, the IBM PDF, the Martijn PDF, the ANU "ThemTech" thesis (HTTP 500), Søndergaard's papers, and the final Ofcom text. I have not filled any of those gaps from memory.

## 1. HCI research
- **Epstein et al., CHI 2017** [1, V]. Based on 2,000 app reviews, 687 survey responses and 12 interviews. It recommends:
  - gender-neutral labels and iconography, and no assumptions about the gender or orientation of the user or their partners;
  - sex and fertility features that are optional and easy to disable, and a main screen users can rearrange;
  - discreet design by default, and notifications users can change or switch off;
  - sharing only when the user explicitly triggers it;
  - predictions shown as probabilities, with a way for users to record when a prediction was wrong;
  - export for clinicians.
  It also found apps ignore life stages. One user asked for a pregnancy mode so they wouldn't lose their history.
- **Tylstedt et al., 2023** [2, V] reviewed the nine most popular apps. It found them "distinctly feminine coded", with ovulation presented "without informing the user of the margin of error", and long symptom lists that make ordinary variation look medical. It proposes four principles: support lived time, embrace uncertainty, empower the self, design less.
- **Earlier critiques** [S]: Fox & Epstein found apps assume users are women, heterosexual and monogamous [3]. Lupton found heteronormative, fertility-framed design and calls for "queering" these apps [4]. Keyes et al. criticise HCI "women's health" work for treating gender as fixed by the body [5].
- **Newer work** [S]: Facca et al. 2026 [6] looked at six trans and nonbinary people's use and non-use of tracking apps. They balanced autonomy, managing dysphoria, making pain understood, privacy and self-advocacy. Not using an app was a legitimate choice for some of them.

## 2. Language
- **No study tested "bleed" as an app default.**
- **Evidence that people swap words** [S]: Ragosta et al. 2021 [7] found 36% of 1,704 trans and gender-expansive respondents replaced at least one sexual and reproductive health term, against 7% of cisgender sexual-minority women. According to Kosher et al.'s citation of that study, replacements for "period" included "bleeding", "shark week" and "cycle". Kosher et al. 2023 [8] found that trans and nonbinary people's avoidance of standard, feminising words, and their vague or negative euphemisms, revealed dysphoria.
- **So "bleed" is a word people really use, but it is one of several.** It can also misfire:
  - Lowik 2021 [9, S] reports a trans woman describing "bloodless periods".
  - People with suppressed cycles may have a cycle without bleeding.
- **How Clue handles it** [10, V]: Clue avoids gendered nouns ("people with periods") but still says "period". It admits its marketing still says "female health". It offers custom tags (for example dysphoria or testosterone injections) and a "No Period" mode.
- **There is real disagreement** [S]:
  - Gribble et al. 2022 argue that sexed language is essential in perinatal care; Giacomozzi et al. published a rebuttal in 2025 [11].
  - Brighton's NHS trust uses an "additive" approach, keeping gendered terms and adding neutral ones [12].
- **[I]** Letting the user pick the word at setup avoids most of this.

## 3. Specific groups
- **Testosterone** [13, S]:
  - Testosterone is not contraception, and no bleeding does not mean no ovulation.
  - 16–20% of testosterone users believed they were adequately protected.
  - Bleeding can come back or be unpredictable.
  - The app should support a "no bleed expected" state, log spotting without calling it "late", and track doses. It must never imply that suppressed bleeding means no pregnancy risk.
- **PCOS and endometriosis:** Predictions fail when cycles are irregular [1, V]. Phendo, an endometriosis app, was designed with patients and centres pain [14, S]. Clinician export matters most for these groups.
- **Perimenopause:** Healy-Cullen et al. 2026 [15, V abstract] call tracking apps a "cruel optimism" that delivers work and stigma. Design for less effort, and expect skipped or long gaps.
- **Teens:** ACOG says irregular cycles are common in adolescence, with about 90% falling between 21 and 45 days, and treats the menstrual cycle as a "vital sign" [16, S]. The UK Children's Code requires high-privacy defaults, and if parents can monitor a child, the child must see a sign that monitoring is on [17, S].

## 4. Dysphoria-aware design
- Epstein supports discreet defaults and notifications users can change [1].
- NNEDV [18, V] advises:
  - offer a password as an option, not the default, because a lock can alert a controlling person who owns the device;
  - be careful with disguised apps, which have "significant challenges".
- Euki offers a PIN plus a decoy-screen code [19, S].
- **[I]** Notifications should carry no content by default, with text the user writes. Offer a neutral icon and app name.

## 5. Sharing
- **Who people share with and why:** Clue Connect allows partners, friends, siblings or family, but only one person at a time, and never shares mood, energy or pain [20, S]. Martijn et al. 2026 found most respondents saw tracking as a shared responsibility, with privacy as a barrier [21, S].
- **Risks:**
  - Flo's partner feature was framed around men learning about women's hormones, and its developers "minimized" concerns about controlling men [22, V abstract].
  - Refuge [23, V]: cycle-tracking data can be used "as part of sexual abuse or to facilitate forced pregnancy", and "sexual activity with new partners may be monitored" after someone leaves.
  - Levy & Schneier: people close to us know our secrets, can get to our devices and can exercise coercive power, so normal protections fail [24, V abstract].
- **I found no study measuring how often partners misuse cycle apps.**
- **Is "the viewer is never told what's withheld" enough? No [I].**
  - The viewer must be unable to tell withheld data from paused sharing or from days with nothing logged. Otherwise the gaps themselves give it away.
  - The user's own settings screen is the weak point. A partner or parent can demand to see the phone. Freed et al. call this a "UI-bound adversary" [25, S].
  - Add:
    - silent pause and revoke, with no notice to the viewer (Apple Safety Check is the model, though the other person "eventually notices" [26, S]);
    - one-tap "stop all sharing";
    - reminders, shown only to the user, of who sees what;
    - shares that lapse unless renewed;
    - no nudges to share more;
    - extra friction for, or exclusion of, the riskiest categories: sex log, contraception and hormones, fertile window.
  - Sharing means storing data on servers, which exposes it to legal process [27, S].
  - No interface protects someone whose phone or person is controlled. Commission abusability testing with a domestic-abuse specialist organisation. Ofcom's draft guidance recommends abusability testing [28, S], and Refuge asks for survivors to be involved from the design stage [23].

## 6. Dropping pregnancy features
- The critiques target fertility as the default framing, not pregnancy support existing at all [I, from 1, 2, 4].
- Evidence of downsides:
  - Epstein's user whose cycle model broke after pregnancy [1].
  - Weak evidence that queer people conceiving by insemination are poorly served: one doula's account and one study funded by Natural Cycles [S].
  - Trans people can become pregnant [13].
- **[I]** Combined with a sex tracker that has no protection field, leaving pregnancy out could reinforce the false belief that testosterone protects. Add an optional, neutral "protection used?" field, which is also useful for STIs.
- **[I]** Add a "pause predictions" state that doesn't ask why. Asking whether someone wants pregnancy information is not the same as asking their sex or gender.
- **Suggested late-cycle wording [I]:**
  - Notification: "A check-in is ready."
  - In the app: "Your bleed hasn't started. Your recent cycles ran 26–41 days; today is day 43. Timing shifts with stress, illness, travel, sleep, or medication or hormone changes. [More reasons]"
  - Behind "More reasons", include pregnancy where possible, with the note that a test can tell.
  - Leaving pregnancy out entirely could delay care where time matters.

## 7. Opt-in fertile window
- **Regulatory precedents** [S]:
  - Natural Cycles received FDA De Novo clearance in August 2018: 93% effective with typical use, and not for people on hormones that inhibit ovulation [29].
  - It holds an EU Class IIb CE mark [S].
  - The UK ASA ruled in 2018 that calling it "highly accurate" was misleading because the figure came from perfect use, not typical use [30].
- **UK/EU rules:** Logging and predicting cycles is not a medical purpose. Recommending the app "for the control of conception" makes it a medical device, and the manufacturer's whole set of materials defines its intended purpose [31, V]. **[I]** A disclaimer will not rescue marketing that implies contraception.
- **Accuracy** [S]: only 4 of 53 sites and apps predicted the fertile window accurately (Setton 2016). Calendar-based apps remain the most common (Ali et al. 2020) [32].
- **Standard disclaimer:** Clue says its fertile window is an estimate, not birth control and not a backup method [33, S].
- **[I]** A fertile window only makes sense in relation to pregnancy, so the opt-in should say that plainly. Show it as a range with its uncertainty, and hide it or add a caveat when cycles are irregular or testosterone or other hormones are logged.

## Draft choices the research supports
- No pink, flowers or hearts; neutral themes [1, 2].
- Never asking gender, orientation or relationship status, and no assumptions about partners [1, 3, 4].
- Fertility not the default; fertile window off by default and opt-in [1, 2].
- User-renameable terms [7, 8].
- Medication tracker that treats hormone therapy and contraception equally [10].
- No error states for absent or irregular cycles [1, 2, 15].
- A Circle of anyone rather than a "partner", with everything off by default, per-person and per-category switches, and sharing only when explicitly triggered [1, 17, 20, 22].

## Draft choices to reconsider or add
- Make the word for a period a choice at setup, with "period" as one option, rather than fixing "bleed".
- Add a neutral "pause predictions" state, an opt-in for pregnancy information, and the late-cycle wording above.
- Add an optional protection field to the sex tracker, and never imply that suppressed bleeding means no pregnancy risk.
- In place of "normal ranges", show the person's own variability, predictions as ranges, a "prediction was wrong" log, clinician export, and opt-in "when to see a clinician" information [1, 16].
- Strengthen the Circle as in point 5:
  - withheld, paused and empty look the same to the viewer;
  - silent revoke and one-tap stop-all;
  - reminders shown only to the user, and shares that lapse unless renewed;
  - extra friction for high-risk categories;
  - local-first storage;
  - abusability testing with a specialist organisation.
- Add content-free notifications, a neutral icon, an optional (not default) app lock, and consider a decoy screen.
- For teens, comply with the UK Children's Code, including a visible sign whenever sharing is active.
- For the fertile window: show it as a range with uncertainty, suppress it when hormones are logged, include a "not contraception" disclaimer, and make no contraception claims.

## Sources
1. https://pmc.ncbi.nlm.nih.gov/articles/PMC5432133
2. https://www.frontiersin.org/articles/10.3389/fcomp.2023.1166210
3. https://doi.org/10.1007/978-981-15-0614-7_54
4. https://researchprofiles.canberra.edu.au/en/publications/quantified-sex-a-critical-analysis-of-sexual-and-reproductive-sel/
5. https://doi.org/10.1145/3404218
6. https://doi.org/10.1080/13691058.2026.2626360
7. Ragosta et al., Health Equity 5(1):707–717, 2021, doi:10.1089/heq.2021.0022
8. https://ideas.repec.org/a/eee/socmed/v328y2023ics0277953623003313.html
9. Lowik, A.J., International Journal of Transgender Health, 2021 (full text unreached)
10. https://helloclue.com/articles/cycle-a-z/tips-for-using-clue-when-you're-trans ; https://helloclue.com/articles/cycle-a-z/gender-dysphoria-your-cycle
11. doi:10.3389/fgwh.2022.818856 ; doi:10.3389/fgwh.2024.1519979
12. https://www.newstatesman.com/politics/2021/02/why-gender-neutral-healthcare-language-not-threat-women-or-anyone-else
13. https://bcmj.org/articles/risk-pregnancy-contraception-transgender-nonbinary-gender-diverse-and-two-spirit-patients
14. https://people.dbmi.columbia.edu/noemie/papers/18chi.pdf
15. https://researchers.westernsydney.edu.au/en/publications/it-just-adds-more-fuel-to-the-weak-woman-fire-perimenopausal-excu/
16. https://pubmed.ncbi.nlm.nih.gov/26595586/
17. https://ico.org.uk/media/for-organisations/uk-gdpr-guidance-and-resources/childrens-information/childrens-code-guidance-and-resources/age-appropriate-design-a-code-of-practice-for-online-services-2-1.pdf
18. https://techsafety.org/blog/2017/8/30/so-you-wanna-build-an-app-safety-first
19. https://www.ibisreproductivehealth.org/node/1037
20. https://support.helloclue.com/hc/en-us/articles/29049992708509-How-to-share-cycle-data-with-a-partner-friend-or-family-member
21. https://ceur-ws.org/Vol-4266/paper10.pdf
22. https://mro.massey.ac.nz/items/6c2c4e60-2eea-40ec-b04f-641a50bd4e71
23. https://refuge.org.uk/news/key-learnings-from-refuges-tech-summit
24. https://arxiv.org/abs/2006.03907
25. doi:10.1145/3173574.3174241
26. https://www.macrumors.com/2022/06/06/ios-16-safety-check-abusive-relationships/
27. https://www.cam.ac.uk/research/news/menstrual-tracking-app-data-is-a-gold-mine-for-advertisers-that-risks-womens-safety-report
28. https://www.ofcom.org.uk/online-safety/illegal-and-harmful-content/a-safer-life-online-for-women-and-girls
29. https://www.mobihealthnews.com/news/fda-grants-natural-cycles-contraception-app-de-novo-marketing-approval
30. https://techcrunch.com/2018/08/29/contraception-app-natural-cycles-facebook-ad-banned-for-being-misleading
31. https://inquisitiveminds.bristows.com/post/102krlp/to-be-or-not-to-be-a-medical-device-is-your-femtech-software-regulated-as-a-m
32. https://www.progress.org.uk/study-finds-most-fertility-tracker-apps-are-inaccurate/ (Setton 2016)
33. https://support.helloclue.com/hc/en-us/articles/16700925119901-What-s-the-fertile-window
