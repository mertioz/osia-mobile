# Production review completion — 22 October 2026

This is a factual preparation record, not a submission or policy approval.
Android public APK/AAB22 remain sourced from9f88381. The iOS-only dependency
correction is908c858; any replacement IPA requires separate signed metadata
and device acceptance. No Windows or macOS Desktop work is included.

## Console and support facts

- Apple production0.9.5 draft has build22 attached and manual release selected.
  EN/FR descriptions and subtitles are saved. Content rights, age questionnaire,
  review contact/access and final authentic iOS assets are unfinished.
- Apple case103005087756: receipt only. No substantive policy answer observed.
- Google case6-9050000041393: Stanley reports expert-team investigation and
  requests no newer submission until the access issue is resolved. This is a
  human response, distinct from the earlier automated suggestion.
- Google production22 is saved, not submitted. Managed publishing is disabled;
  approval would therefore permit automatic publication. The initial inventory
  had12 pending changes, including177 countries/regions and rest-of-world,
  a historical closed-test tester-list change, listing and policy changes.
  Do not indiscriminately send all changes without reviewing that exact list.
- EN-US and FR-FR Play text is saved in draft with PC requirement, WAN paths,
  voluntary reports, MLKit/manual pairing and provider terms/costs. July18
  screenshots and the older FGS clip are historical, not final22 evidence.
- Apple's price was configured at0 in the USD base and all comparable prices;
  public availability is prepared for175countries/regions after release, with
  future territories included. Mac/AppleSilicon and VisionPro opt-ins were
  disabled because they are outside this validated mobile release scope.
  This does not restart macOS Desktop development or publish an app.
- Existing internal TestFlight tester/device history is genuine but refers to
  build16. The operator declined contacting that tester; no message was sent.
  Build22 has no observed physical installation. Do not count invitations as tests.

## Native behavior and Apple policy assessment

`ChatScreen` renders native Flutter widgets and structured PC events. It does
not stream a desktop framebuffer. `WebSocketService` sends structured commands
through LAN, WebRTC or encrypted relay; `production_capabilities.json` enables
all three. QR scanning, microphone, file selection and local notifications use
native mobile facilities. Links open an external browser. PC owns execution,
models and durable conversations. Mobile also exposes provider configuration
and account-connection controls; disclose those, not just chat screenshots.

**Assessment, not an Apple ruling:** the absence of desktop video streaming
supports treating OSIA as a native companion API client. However, its dependence
on specific PC software leaves4.2.3 and the scope of4.2.7 material. If Apple
classifies it under4.2.7, WAN access, native capabilities and mobile account
controls require explicit resolution. The existing Apple case asks about this
classification. Do not assert an exemption, conceal Internet relay, disable WAN
for review, or make the synthetic local review screen look like full access.

[Apple guidelines](https://developer.apple.com/app-store/review/guidelines/).

## Age/content facts requiring final evidence

The Apple wizard defines messaging as communication between users and UGC as
wide distribution. OSIA's private AI chat is neither a social feed nor messaging
between OSIA users. There is no in-app unrestricted web browser, ad placement,
parental-control feature or age-assurance mechanism in this candidate.
The content-frequency pages cannot truthfully be completed from the absence
of bundled adult material: configured AI responses also count. The wizard was
cancelled without saving a fabricated rating. Play's existing18+ audience is
an audience declaration, not proof that the IARC responses are correct.
The existing July7 IARC result is PEGI3/USKallages/IARC3+ in several regions,
and10+ in Brazil/NorthAmerica. Its summary mentions online content and mild
offensive language. This older assessment must be reconciled with current
configurable AI behavior; it must not be described as an18+ content rating.
The console says completing a new IARC questionnaire accepts IARC terms;
no new questionnaire or agreement was submitted during this audit.

The response-report feature is verified, but it alone does not prove prevention
of prohibited generation. No provider-independent content-prevention validation
was found in this audit; safeguards of one provider do not prove every selectable
configuration. Resolve and document the actual supported behavior before
declaring full AI-content compliance. No semantic tool router, second runtime
or arbitrary loop/turn ceiling is proposed as a store workaround.

[Apple expressly includes AI responses in age-rating assessment](https://developer.apple.com/news/?id=ks775ehf).
[Google AI-content requirements](https://support.google.com/googleplay/android-developer/answer/14094294?hl=en).

## Reconciliation against shipped22

| Flow | Actual candidate evidence | Store declaration consequence |
|---|---|---|
| PC pairing and chat | Structured authenticated PC transports; canonical history on PC | Own-PC prerequisite and network metadata disclosed; do not claim standalone AI/cloud hosting |
| Android QR | mobile_scanner7.4.0 and GoogleMLKit; camera only on explicit scan, manual alternative | MLKit device IDs, diagnostics and interactions included in draft Data Safety |
| iOS QR | Native Apple scanner, no AndroidMLKit processing | Do not copy AndroidSDK collection to iOS |
| Voluntary report | Explicit editable text/category/details; no auto-send or history/credentials attached; private inbox30days | CustomerSupport on Apple; optional other user content on Play; actual deletion-request route |
| Fonts | Bundled Inter weights, runtime HTTP font fetching disabled, OFL retained | No Google Fonts runtime collection claim |
| Audio/files | Explicit user action, OS permissions/document picker, PC-selected services | Explain transfer to own PC and configured services; do not claim content never leaves user's devices |
| Notifications | Local notifications and opt-in remoteMessaging FGS | No Firebase push-account invention; actual FGS and persistent notification disclosed |
| Accounts | No OSIA registration/subscription/IAP; PC-managed external provider credentials/account connections | OSIA account-deletion UI not invented; external-service terms/access/costs remain distinct |

Actual APK permissions were reread with AndroidSDK aapt2: Internet, multicast,
foregroundService/remoteMessaging, notifications, recordAudio, camera, vibrate,
network state, internal non-exported receiver permission, Bluetooth(maxAPI30),
and modifyAudioSettings. No location, broad-storage or advertising-ID permission
was observed. Native source and merged APK differ by dependency-added normal
permissions; use the actual APK for the final inventory.

The signed IPA22 contains12 PrivacyInfo.xcprivacy manifests. They declare no
tracking/collected SDK data and documented required-reason API categories;
this is not proof that OSIA reports/network infrastructure collect nothing.
The IPA also contains unused DKCamera location selectors despite no Dart
location request. ITMS-90683 requires the iOS correction described in the main
readiness report. The new verifier must pass before replacement upload.

Android22/local upload certificate4b6b58… and Play signing certificate62e6dd…
remain different. Preserve channel identities and disclose cross-channel update
limits. Apple bundle/team/version remain space.osia.app/N9NG7B76U8/0.9.5.

## Isolated review environment: design, not deployed or validated

The real PC runtime must run in a fresh owner-authorized VM or dedicated machine
with its own OS user, home, config, browser profile and synthetic documents.
It must have no host folders, clipboard/drive sharing, personal browser sessions,
operator credentials, cloud drives or private-LAN access. Tools remain genuinely
available inside that guest; isolation is an OS/network boundary, not a model
relevance classifier or mock execution. Install a pinned authentic PC release
or record the exact canonical source/build; never copy the operator's config.

Use only a specifically authorized, zero-cost provider project or a genuinely
supported local model with enough hardware. A persistent personal API key or
personal ChatGPT session is unsuitable. No paid inference or new cloud purchase
is authorized. A service's advertised free tier is not a validated cost cap.

Before exposure, verify fresh identity, empty credential/history stores, denied
host/private-network access, actual browser/files/tool behavior on synthetic
data, real streamed model response and ToolAttempt/ActionTruth, Stop/reconnect,
and retained state after reboot. Test with an independently networked phone.
Only then prepare a dedicated pairing credential, duration, reset/revocation
procedure and reviewer instructions for operator approval. Keep secrets out of
Git, screenshots and public asset URLs. Retain the environment throughout review.
Apple's answer must also resolve whether developer-hosted review access is
acceptable for the applicable classification.

The existing host's low free RAM/disk and WindowsHome/WSL arrangement are not
evidence of a safe available review VM. A normal Windows user or shared WSL
instance does not by itself establish isolation from the operator's PC. No VM,
public endpoint, new pairing credential or external access was created.
Workers/R2 cannot substitute for the actual PC runtime. CI runners are not a
continuous review PC; a fake provider or synthetic Mobile screen is inadequate.

## Independent iPhone path

The first viable path is an explicitly authorized person with a physical iPhone
and a separate PC test setup. Existing-tester outreach was declined. Do not
create new privileged AppStoreConnect users solely to avoid external beta review.
External TestFlight uses a separate beta review and does not replace production.

BrowserStack officially offers TestFlight on physical iPhones14and newer,
but requires Apple sign-in on the hosted device. Its documented free AppLive
trial is30minutes total with1minute per device, insufficient evidence of a full
lifecycle/pairing acceptance session. An uploaded re-signed IPA can help find UI
bugs but is not unchanged TestFlight signing/Keychain upgrade evidence. SauceLabs
also offers physical devices, with trial session/settings restrictions and
signing/instrumentation conditions. No existing authorized device-cloud account
was found in the narrowly searched correspondence; absence of email is not proof
no account exists. No account, trial contract, login transfer or purchase occurred.

[BrowserStack TestFlight](https://www.browserstack.com/docs/app-live/app-source/testflight),
[trial limits](https://www.browserstack.com/support/faq/plans-pricing/plans/what-do-i-get-with-a-free-trial),
[SauceLabs trial restrictions](https://docs.saucelabs.com/mobile-apps/mobile-faq/),
[Apple internal testing](https://developer.apple.com/help/app-store-connect/test-a-beta-version/add-internal-testers).

Physical acceptance must record device/iOS/build, installation and update,
pairing/Keychain/settings, real provider/tool turn, rendering, Stop, background,
network changes and app restart, microphone and permission denial, attachments,
QR/manual pairing and editable report/no automatic send. Separate PASS/FAIL/
NOT_TESTED. Capture EN/FR screens and video only with synthetic test content;
never show pairing secrets. Simulator/CI/upload success cannot fill these rows.

## Final submission checkpoint contents

Present exact signed artifacts/source/hash/build, price/countries, manual versus
automatic publication, all pending changes, final age/privacy/content declarations,
authentic device assets, functioning reviewer access and retention duration,
independent iOS evidence, support outcomes and unresolved risks. Obtain one
explicit authorization for the actual Apple and Google review sends only after
the package is ready. Record each resulting submission receipt/status. Approval
and public listing verification remain later facts; store links stay disabled.
