# App Intents and code signing: why Shortcuts can't run Shotkeeper's actions (gathered 2026-11-30)

The question: on Parag's Mac (macOS 27.0.1 26A434, Shortcuts 10.0), both App Intents, Search in Shotkeeper and Find
Screenshots, fail with "Shortcuts couldn't communicate with the app" (`LNConnectionErrorDomain` 1200). What does
`linkd`'s `requiresValidatedBundle` check need, and which signing option makes the actions run for an app distributed
outside the App Store?

Every source was read on 2026-11-30. Labels:
- **Source** means quoted or paraphrased from the cited source.
- **Inferred** means a conclusion drawn from the sources that none of them states.
- **Silent** means no primary source was found.
- **Must test** means only a real Mac can answer it.

## Answer in short
- **`linkd` only accepts an app whose code signature carries a Team ID.** A Team ID exists only in signatures made with
  an Apple-issued certificate. Shotkeeper 0.4.0 is signed with the self-signed "Shotkeeper Release" certificate, so
  its signature has no Team ID, and `linkd` rejects every action. Apple documents none of this (**silent**). The
  evidence is about a dozen independent projects with the same log lines (section 2), Apple's own `codesign` source
  (section 3), and the signature of the released 0.4.0 (section 1).
- **Nothing in Shotkeeper's code, Info.plist or metadata causes this.** `LSUIElement`, missing entitlements and the old
  copy in the Trash don't explain the rejection (section 5).
- **Recommended option: (a) Developer ID Application plus notarization.** It costs 99 USD a year. It is the only
  option Apple allows for distribution, and the only one that also passes Gatekeeper. Installed copies keep
  auto-updating, because Sparkle trusts the EdDSA key, not the certificate. Each user gets a one-time round of keychain
  and privacy prompts on the first update after the switch (section 6).
- Optional step before paying, at no cost: one real-Mac check with a free Apple Development certificate (section 7).
  It confirms that a Team ID alone makes the actions run on macOS 27.0.1.

## Sources

Apple:
- [A1] TN3127 "Inside Code Signing: Requirements" (revised 2024-04-02):
  https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements
- [A2] TN3125 "Inside Code Signing: Provisioning Profiles":
  https://developer.apple.com/documentation/technotes/tn3125-inside-code-signing-provisioning-profiles
- [A3] Developer Forums thread 712555, Quinn "The Eskimo!" (Apple DTS), Aug 2022: https://developer.apple.com/forums/thread/712555
- [A4] Developer Forums thread 705932, Quinn (Apple DTS), May 2022: https://developer.apple.com/forums/thread/705932
- [A5] Developer Forums thread 740680, Quinn (Apple DTS), Nov 2023: https://developer.apple.com/forums/thread/740680
- [A6] Account Help, "Certificate types": https://developer.apple.com/help/account/reference/certificate-types/
- [A7] Account Help, "Supported capabilities (macOS)": https://developer.apple.com/help/account/reference/supported-capabilities-macos
- [A8] "Enrolling in the Apple Developer Program": https://developer.apple.com/programs/enroll/
- [A9] "Notarizing macOS software before distribution":
  https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution
- [A10] "Resolving common notarization issues":
  https://developer.apple.com/documentation/security/resolving-common-notarization-issues
- [A11] "Customizing the notarization workflow":
  https://developer.apple.com/documentation/security/customizing-the-notarization-workflow
- [A12] Apple's open-source Security framework (`apple-oss-distributions/Security`, import Security-61901.0.87.0.1,
  commit `db15acbe`), `OSX/libsecurity_codesigning/lib/CodeSigner.cpp` (`getTeamIDFromSigner`) and `signer.cpp`
  (`considerTeamID`): https://github.com/apple-oss-distributions/Security

Apple doc pages were read through their JSON form (`https://developer.apple.com/tutorials/data/documentation/<path>.json`),
as in [spotlight-shortcuts-ocr.md](spotlight-shortcuts-ocr.md).

Projects that hit the same rejection (GitHub; the logs quoted are theirs). Each entry gives the year, which signing
the project tried, and what happened:
- [G1] johnallen3d/credits PR 1 (2026-11-21), https://github.com/johnallen3d/credits/pull/1 : ad hoc rejected;
  **an Apple Development signature ran an intent.**
- [G2] v2macapp/v2mac issue 3 (macOS 26.5, 2026-11), https://github.com/v2macapp/v2mac/issues/3 : the same
  `LNConnectionErrorDomain Code=1200`; **fixed by signing releases with "an Apple team certificate"**, which the
  maintainer tested.
- [G3] thaw-app/Thaw PR 1484 (macOS 27.2), https://github.com/thaw-app/Thaw/pull/1484 : an ad-hoc build was rejected
  on every launch; **"The team-signed release on the same Mac was accepted."** Thaw is a menu-bar app
  (`INFOPLIST_KEY_LSUIElement = YES` in its `Thaw.xcodeproj`).
- [G4] Okabe-Junya/sokki PR 13 (ADR 10, 2026-11-08), https://github.com/Okabe-Junya/sokki/pull/13 : **self-signed**
  releases were rejected, and the project dropped App Intents until it has a Developer ID.
- [G5] Carbonateb/airpods-mode README, https://github.com/Carbonateb/airpods-mode : ad hoc rejected. It claims "A
  free Apple ID is enough" (Apple Development), with no test record.
- [G6] rubycatco/plinth PR 9, https://github.com/rubycatco/plinth/pull/9 : actions listed in Shortcuts and addable, but
  running them fails with ad hoc.
- [G7] Dtem4ik/meniscus PR 16 (macOS 27), https://github.com/Dtem4ik/meniscus/pull/16 : ad hoc rejected; workaround is
  Run Shell Script with a CLI.
- [G8] inequitas/performancemonitor release v1.3.1 (2026-10-02),
  https://github.com/inequitas/performancemonitor/releases/tag/v1.3.1 : actions removed ("found … but refused to
  connect").
- [G9] camille-hdl/cmdbaby PR 128 (2026-10), https://github.com/camille-hdl/cmdbaby/pull/128 : ad hoc rejected; signs
  with Apple Development; the owner's manual test of the actions passed.
- [G10] alexandre-wayss/brisa PR 12, https://github.com/alexandre-wayss/brisa/pull/12 : ad hoc rejected (Focus filter
  too); ad-hoc builds leave out `Metadata.appintents`, so they don't list actions that can't run.
- [G11] actuallyhrishikesh/ai-leaderboard-widget PR 8, https://github.com/actuallyhrishikesh/ai-leaderboard-widget/pull/8 :
  the full line is `Failed to generate bundleIdentity: Not a platform binary, checking teamId...` then
  `Unable to get teamId from <bundle id>`.
- [G12] scastiel/kado PR 96, https://github.com/scastiel/kado/pull/96 : the same rejection on iOS 26.x simulators
  (ad hoc); it went away once re-signed with Apple Development.
- [G13] imk8e/yap PR 1, ardia-browser/ardia PR 443, eyenpi/spriglet PR 8, malclement/TkTracker PR 7,
  kevbu/fadeaway issue 3 : the same `Unable to get teamId` / `requiresValidatedBundle` pair, ad hoc.

Sparkle:
- [S1] Sparkle 2.10.1 source (tag `2.10.1`): `Sparkle/SUUpdateValidator.m`, `Autoupdate/SUPlainInstaller.m`,
  https://github.com/sparkle-project/Sparkle. The rest of Sparkle is in [auto-update.md](auto-update.md).

Repo and release facts (observed 2026-11-30):
- [R1] `App/project.yml`: `CODE_SIGN_IDENTITY: "-"`, `DEVELOPMENT_TEAM: ""`, `ENABLE_HARDENED_RUNTIME: NO`,
  `LSUIElement: true`, `ENABLE_APP_SANDBOX: NO`, no `.entitlements` file.
- [R2] The published `Shotkeeper-0.4.0.zip`, unpacked and its Mach-O signature parsed on the Linux box (a Python
  reader of the `LC_CODE_SIGNATURE` blobs). Main executable: CodeDirectory flags `0x0` (no Hardened Runtime, not ad
  hoc), identifier `dev.shotkeeper.Shotkeeper`, **no Team ID**, no entitlements blob. The CMS signature names
  "Shotkeeper Release". The Sparkle helpers have flags `0x10000` (runtime) and also no Team ID. `Downloader.xpc`
  carries an empty entitlements dict. `Contents/Resources/Metadata.appintents/extract.actionsdata` is present.
- [R3] `scripts/sign-app.sh`, `.github/workflows/release.yml` (`RELEASE_CERT_SHA1`), `scripts/import-signing-cert.sh`
  (expects exactly one "Shotkeeper Release" identity).
- [R4] `git diff v0.4.0 origin/main -- App Sources Package.swift scripts .github` is empty: main builds the same app
  as 0.4.0.

---

## 1. Reading Parag's log

| Line | Meaning |
|---|---|
| `BackgroundShortcutRunner: Selecting legacy mac connection for dev.shotkeeper.Shotkeeper` | Shortcuts reaches the app through an Apple event, not through an extension. |
| `linkd: Attempting connection to dev.shotkeeper.Shotkeeper with pid 795` / `Shotkeeper: (AppIntents) Received handleAppleEvent:withReplyEvent:` | The **running** copy got the event. The intent was found and routed. |
| `linkd: (LinkMetadata) Failed to generate bundleIdentity:` | In [G11] the full text continues "Not a platform binary, checking teamId..." followed by "Unable to get teamId from …". |
| `linkd: [MediatorService] Rejecting invalid client due to requiresValidatedBundle: … connection from pid 795 on mach service named com.apple.linkd.mediator` | `linkd` refuses the app's own call back into it. |
| `Shotkeeper: (AppIntents) Unable to get remoteObjectProxy, error: NSCocoaErrorDomain Code=4097` | Shotkeeper's side of that refused XPC connection. Shortcuts then reports error 1200. [G2] shows the same chain: `Unable to get teamId` → `requiresValidatedBundle` → `LNConnectionErrorDomain Code=1200 "AppleEvents communication failed."` |

**Inferred:** `bundleIdentity` for a non-Apple app is built from the signature's Team ID. 0.4.0 has none [R2], so the
identity can't be built and the mediator refuses the client. The function names are Apple-internal (**silent**: no
Apple documentation of `linkd`, `requiresValidatedBundle` or `bundleIdentity` was found; searches of
developer.apple.com docs and forums found no App Intents page that names a signing requirement).

## 2. What `requiresValidatedBundle` needs: a Team ID (evidence)
- **Ad hoc fails:** [G1] [G2] [G3] [G5]–[G13], on macOS 26.5, 27 and 27.2, and on iOS 26.x simulators.
- **Self-signed fails:** [G4] ("rejects a self-signed or ad-hoc app with `requiresValidatedBundle`"), and Shotkeeper
  0.4.0 itself [R2] plus Parag's log.
- **Apple-issued certificates work:**
  - Apple Development: [G1] "Signed with an Apple Development identity, `ToWatchListIntent` ran."
  - Apple Development: [G9], the owner's manual test.
  - Apple Development: [G12], iOS simulator.
  - A team-signed release: [G3] "The team-signed release on the same Mac was accepted."
  - "an Apple team certificate": [G2] "I tested it here: 'Get Connection Status' now returns the status instead of
    the error."
- **Not shown by any source:**
  - Whether a **free Personal Team** Apple Development certificate is enough. [G5] says so without a test; [G1] and
    [G9] don't say which kind of team they used.
  - Whether `linkd` accepts an Apple Development signature on a Mac other than the developer's.
- **Notarization is not what `linkd` checks (inferred):** [G1] ran an intent from an Apple Development build, and
  Apple Development code can't be notarized [A9] [A10].

## 3. Why a self-signed certificate can never carry a Team ID (option d)
- The Team ID is a field Apple writes into certificates it issues: "the leaf certificate's Organization Unit field
  … In a Developer ID certificate, this is where you'll find the Team ID" [A1].
- Apple's `codesign` takes the Team ID only from Apple-issued certificates. From `CodeSigner.cpp`
  (`getTeamIDFromSigner`) [A12]: "We check for Apple signage since we do not extract team IDs from non-Apple signed
  certificates." So an OU field in the self-signed "Shotkeeper Release" certificate is ignored, which matches the
  missing Team ID in [R2].
- `signer.cpp` (`considerTeamID`) [A12] does accept an *explicit* team identifier string when the certificate gives
  none. Nothing then ties that string to Apple, and any developer could type any team's ID. TN3127 makes the same
  point about Apple's markers: "There's nothing to stop a malicious CA from issuing certificates with these OIDs", which
  is why requirements scope them with `anchor apple generic` [A1].
  - Whether `linkd` would accept such a string is **silent**, and this research does not propose testing it.
  - Even if it worked, it would be a forged identity in the shipped app: it impersonates a team or invents one, and
    Apple could close it in any update. It also falls under AGENTS.md "No workarounds".
- Entitlements can't help either. A self-signed app can only claim unrestricted entitlements. Restricted ones "must be
  authorized by a provisioning profile" [A2], and profiles only come from Apple teams. No App Intents entitlement
  exists: the macOS capabilities table has no Siri or App Intents row [A7].

## 4. The options, ranked

| Rank | Option | Do the actions run? | Distribution | Gatekeeper on first install | Cost |
|---|---|---|---|---|---|
| 1 | **(a) Developer ID Application + notarization** | Yes: the team-signed releases in [G2] [G3]; Team ID present by construction [A1] | Apple's purpose for it: "Sign a Mac app before distributing it outside the Mac App Store" [A6] | **Passes**: "only Developer ID signed code can pass Gatekeeper" [A3] | 99 USD per membership year [A8] |
| 2 | (b) Apple Development, free Personal Team | Probably: Apple Development ran in [G1] [G9]; free team **not shown** (§2) | **Not allowed**: a free "Apple Developer" account means "developers can't distribute apps" [A7]; the certificate is for use "during development" [A6] | Must still be bypassed [A3] | Free, but the certificate expires after about a year ("My tests suggest that this certificate is valid for a year" [A4]) |
| 3 | (c) Ad hoc ("Sign to Run Locally") | **No** ([G1]–[G13]) | Allowed | Must be bypassed | Free; worse than today: the DR is a cdhash, so the keychain and privacy prompts come back on every update [A1] |
| 4 | (d) Self-signed, with any OU field or entitlements | **No** (Parag's log, [G4]); no Team ID can come from it (§3) | Allowed | Must be bypassed | Today's setup |

### (a) Developer ID Application + notarization: details
- **Team ID and DR.** Developer ID code gets a DR keyed on the team, not on one certificate:
  `anchor apple generic and … certificate leaf[subject.OU] = <TeamID>` [A1]. A renewed or replacement Developer ID
  certificate of the same team still satisfies it. That is an improvement on today's self-signed DR, which pins the one
  certificate (`certificate leaf = H"…"`; auto-update research [A8] there).
- **Notarization requirements** [A9]:
  - "Use a 'Developer ID' application … certificate … (Don't use a Mac Distribution, ad hoc, Apple Developer, or local
    development certificate.)"
  - "Enable the Hardened Runtime capability"
  - "Include a secure timestamp" (`codesign --timestamp`; only `timestamp.apple.com`, internet required [A10])
  - no `get-task-allow`
  - Submit with `notarytool submit … --wait`, then `stapler staple` [A11]. Credentials: an app-specific password ("you
    must create an app-specific password for `notarytool`") or a keychain profile [A11].
  - Signing is done by the Account Holder [A9]. An individual enrollee is the Account Holder [A6].
- **Enrolment** [A8]: "an Apple Account with two-factor authentication turned on". Use your legal name; "Your name will
  be displayed as the seller name of your apps on the App Store".
- **Hardened Runtime for Shotkeeper.** Today the app has it off on purpose: a non-Team-ID signature might stop Sparkle
  loading under Library Validation (auto-update research [S1]; `scripts/sign-app.sh`). With Developer ID, the app,
  Sparkle and its helpers all carry the same Team ID, so Library Validation allows Sparkle (inferred). The app
  launches the local model server as a separate executable (`Process` in `Runtime/LocalModelRuntime.swift`,
  `Platform/ManagedProcess.swift`). The parent's runtime flags don't apply to a separate executable, so no extra
  entitlement is expected (inferred). **Must test** the first notarized build: launch, local runtime, Vision OCR,
  Keychain, Sparkle "Check for Updates".
- **What changes in the repo** (for the implementation ticket, not done here):
  - `scripts/sign-app.sh`: add `--timestamp` and `-o runtime` for the app. Its "app must have Hardened Runtime off"
    check flips. Its DR-shape check expects `certificate leaf`, which a Developer ID DR also contains.
  - `scripts/import-signing-cert.sh` and `release.yml`: the identity name and `RELEASE_CERT_SHA1` change.
  - A notarize-and-staple step goes after signing and before the zip.
  - `App/project.yml`: `ENABLE_HARDENED_RUNTIME`.
- **Key rotation becomes possible.** Sparkle can rotate the EdDSA key only for Developer ID-signed apps (auto-update
  research [S1]).

### (b) Apple Development from a free Personal Team: details
- **Team ID:** a Personal Team is a team ("you can use any Apple ID as a free (as in beer) Personal Team" [A5]).
  Apple Development DRs check a WWDR-issued leaf [A1], and [G5] signs with a free certificate. Whether `codesign` writes
  a Team ID for a Personal Team certificate is **silent** in Apple's docs. Must test: `codesign -dv` shows
  `TeamIdentifier=` (section 7).
- **Profiles and expiry:**
  - "most macOS programs don't need a profile and if there's no profile then the only thing that could expire is the
    signing identity's certificate. My tests suggest that this certificate is valid for a year." Personal Team
    *profiles* expire after 7 days [A4].
  - "A Mac app that uses no restricted entitlements doesn't need a provisioning profile" [A2], and Shotkeeper uses
    none [R2].
  - **Silent:** whether `linkd` still accepts a signature after its Apple Development certificate expires.
- **Outside Xcode:** the identity is "created by Xcode when you use your free account" [A3]. Once it is in the
  keychain, `codesign -s <SHA-1>` can use it like any identity, as [G1] [G5] [G9] do from shell scripts.
- **Stability:** the Apple Development DR pins the leaf's common name, `certificate leaf[subject.CN] = "Apple
  Development: …"` [A1]. Whether the CN survives a yearly renewal is **silent**; if it changes, every privacy grant
  resets.
- **Why it isn't a distribution option:** Apple says a free account means "developers can't distribute apps" [A7].
  Quinn ranks it above a non-Apple identity only because "the code signing subsystem will then set up your designated
  requirement (DR) correctly" [A3], and Gatekeeper still blocks it. **Use it only for the diagnosis in section 7.**

## 5. Causes in Shotkeeper itself (option e): none found
- **Entitlements.** None is required for App Intents. There is no capability row [A7]. The fixed projects in [G1]
  [G2] [G3] [G9] changed only the signature. The `taskgated-helper: Disallowing … no eligible provisioning profiles
  found` line at launch is about restricted entitlements needing a profile [A2]. Shotkeeper's executable has no
  entitlements at all [R2], and Parag sees the same line for other apps. So it is unrelated noise (inferred).
- **`LSUIElement`.** Thaw is an `LSUIElement` menu-bar app, and its team-signed build is accepted [G3]. The log also
  shows the event reaching Shotkeeper (§1).
- **App Intents metadata.** `Metadata.appintents/extract.actionsdata` is in the 0.4.0 bundle [R2]. The actions are
  listed and routed (§1); the failure comes after routing.
- **Stale 0.1.0 registration in `~/.Trash`.** `linkd` connected to the running pid (§1), so the Trash copy didn't take
  part in this failure (inferred). It could still be chosen when Shotkeeper is *not* running and an intent has to
  launch it (**silent**). Cheap hygiene: empty the Trash, or run
  `/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u
  ~/.Trash/<name>.app` (no sudo needed for the user's own registration; inferred).
- **A side effect to check after the fix: `linkd` may quit an app it launched.** [G3] watched `linkd` cold-launch an app
  for an intent and send `aevt,quit` after an "Idle grace period". Thaw says a team-signed build "when linkd did
  launch it … still quits again about 30 seconds later". **Inferred:** if Find Screenshots (background) launches a
  Shotkeeper that wasn't running, Shotkeeper may quit soon after, and folder watching stops with it. **Must test**
  after signing: quit Shotkeeper, run Find Screenshots, check that it is still running two minutes later.
- **Until a Team ID exists:**
  - [G10] leaves out the App Intents metadata in builds without a team, so Shortcuts never lists actions that can't
    run.
  - [G2] and [G7] offer "Run Shell Script" with a CLI instead.
  - These are product choices for Parag, not fixes.

## 6. What changing the signing identity does to existing installs (option a, also b)
- **Sparkle keeps updating installed copies.** It accepts an update if "old and new Ed(DSA) public keys are the same
  and valid (it allows change of Code Signing identity)" (`SUUpdateValidator.m` comment; code
  `if (passedDSACheck || passedCodeSigning) return YES;`) [S1].
  - The 0.4.0 → Developer ID update is checked against 0.4.0's `SUPublicEDKey`, which doesn't change. So
    `passedDSACheck` is true, even though `passedCodeSigning` fails (the old DR pins the self-signed certificate).
  - The new app must still be validly signed ("…the app is also signed with Code Signing, which is corrupted. The
    update will be rejected." otherwise), and signed at all ("Don't allow removal of code signing") [S1]. A Developer
    ID signature meets both.
  - **Do not change the EdDSA key in the same release.** Changing both at once breaks the chain (auto-update research
    §1).
- **One-time install-path change on that update.** `SUPlainInstaller.m` [S1] compares the Team ID of the running
  installer (`Autoupdate`) with the new bundle's. The installer that runs is the old app's (inferred), so the IDs are
  nil vs the team: `_canPerformSafeAtomicSwap = NO`, logged as "Skipping atomic rename/swap and gatekeeper scan
  because Autoupdate is not signed with same identity as the new update". The install still goes ahead, just without
  the atomic swap (inferred from the code). From the next update on, both sides carry the team.
- **Keychain and privacy prompts come back once.** The DR changes from the self-signed `certificate leaf = H"…"` to the
  Developer ID DR, and macOS checks later versions against the DR it recorded [A1]. TN3127's own example for a
  DR-changing switch (Apple Development ↔ Developer ID): "the system will display a prompt when the new app accesses
  the microphone" [A1]. For Shotkeeper (inferred):
  - one keychain dialog per stored secret (Clairic token, OpenRouter key, custom-endpoint key);
  - the Desktop (Files & Folders) prompt again;
  - possibly launch at login. Login Items behaviour is **silent**, as in auto-update research.

  After that, Developer ID updates keep the same DR, so prompts stop [A1] [A5].
- **Gatekeeper and App Management.** Sparkle strips quarantine from updates (auto-update research §1). New
  downloads of a notarized build pass Gatekeeper with no "Open Anyway" step [A3]. Once notarized, App Management
  protects the app, and Sparkle's helpers, signed by the same team, may update it (auto-update research [A11] [A12];
  inferred).
- **Same bundle ID.** `dev.shotkeeper.Shotkeeper` doesn't change, so settings, index and LaunchServices identity stay.
  Shortcuts that users already built refer to the app by bundle ID (inferred; **silent**).

## 7. Cheapest real-Mac experiment
This settles the one open point: whether a Team ID alone, here from a free Apple Development certificate, makes
`linkd` accept Shotkeeper on macOS 27.0.1. It costs nothing and doesn't touch the installed app.

Parag, once (needs Xcode, about 5 minutes):
1. Xcode → Settings → Accounts → add the Apple ID → Manage Certificates → **+** → Apple Development [G5].
2. If `security find-identity -v -p codesigning` then shows "0 valid identities", install Apple's WWDR G3 intermediate
   from https://www.apple.com/certificateauthority/ ([G5] gotcha).

Mac agent (no Xcode, no sudo):
1. `security find-identity -v -p codesigning`, and note the SHA-1 of "Apple Development: …".
2. Copy the app: `ditto /Applications/Shotkeeper.app "$TMPDIR/sk-team/Shotkeeper.app"`. Main builds the same code
   [R4]; the CI artifact `Shotkeeper-unsigned` works as well.
3. Re-sign the copy: `scripts/sign-app.sh <SHA-1> "$TMPDIR/sk-team/Shotkeeper.app"`. codesign may ask Parag once to
   allow use of the key.
4. Run `codesign -dv "$TMPDIR/sk-team/Shotkeeper.app" 2>&1 | grep TeamIdentifier`. It must not say `not set`. This
   also answers the Personal Team question in §4(b).
5. Find a shortcut: `shortcuts list`, and pick one that holds a Shotkeeper action. If none exists, Parag makes one with
   Find Screenshots (about a minute); the agent can't create shortcuts.
6. Quit the installed Shotkeeper. `open "$TMPDIR/sk-team/Shotkeeper.app"`, wait a few seconds, then
   `shortcuts run "<name>"`, and note the exit status.
   - The copy shares the bundle ID, so it uses the real settings and index.
   - It may raise keychain dialogs. Click "Allow" (not "Always Allow") or Deny; the actions don't need the tokens.
7. Read the log: `/usr/bin/log show --last 5m --predicate 'process == "linkd" OR process == "BackgroundShortcutRunner"
   OR process == "Shotkeeper"' | grep -E 'teamId|bundleIdentity|requiresValidatedBundle|1200|4097'`.
8. Clean up: quit the copy, run `lsregister -u "$TMPDIR/sk-team/Shotkeeper.app"` (full path of `lsregister` in §5),
   delete `$TMPDIR/sk-team`, and reopen `/Applications/Shotkeeper.app`.

Reading the result:
- **Pass** (the shortcut returns and no `requiresValidatedBundle` appears): the Team ID was the whole cause. Go ahead
  with (a).
- **Fail with `requiresValidatedBundle`:** the Personal Team certificate wasn't enough (check step 4), or `linkd` needs
  more than a Team ID. Report the full linkd lines before paying.
- **Fail with a different error:** look again at §5.

This doesn't prove a Developer ID build runs on *other users'* Macs. [G2] and [G3] cover that for released apps. The
first Developer ID release should be checked once with the same steps 5–7 (on the installed app) before the README
announces the actions.
