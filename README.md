# Tidy Up!

A colorful hybrid-casual **color-sort puzzle** game for iOS. Sort mixed liquids so every tube holds a single color. Calming, juicy, and built to hook: instant readability, visible progress on every move, satisfying completion payoffs — no timers, no fail states.

- **Stack:** native iOS, SwiftUI + SpriteKit, iOS 17+
- **Bundle ID:** `app.tidyup.game`
- **Monetization:** hybrid ads (AdMob) + IAP (StoreKit 2), all billing through Apple

## Monetization setup (for Henry)

The existing purchase flow has bounded native verification. Live dashboard
configuration, sandbox purchases, consent and signing remain release gates.
Inspect existing dashboard records before creating anything; their current
state has not been verified by this source review.

**App Store Connect — in-app purchases** (verify these exact product IDs):

| Product ID | Type | Price | What it does |
|---|---|---|---|
| `app.tidyup.game.removeads` | Non-consumable | $4.99 | Remove Ads — disables all ads immediately |
| `app.tidyup.game.boosters.magicpour5` | Consumable | $0.99 | Pack of 5 Magic Pour boosters (auto-completes a tube) |

Steps: App Store Connect → your app → Monetization → In-App Purchases → create each product with the exact ID above, matching type and price → submit with the app version. Sandbox testing works in TestFlight with a sandbox Apple ID.

**AdMob checklist** (apps.admob.com):

1. Create an AdMob account and add the **Tidy Up!** app (iOS, bundle `app.tidyup.game`).
2. Create one **Rewarded** ad unit and one **Interstitial** ad unit.
3. In `Game/AdsManager.swift`, replace the two `TODO(Henry)` placeholder IDs in the `#else` (release) branch with your real IDs.
4. In `Info.plist`, replace the `GADApplicationIdentifier` test value with your real AdMob app ID.
5. Verify banking/identity in your AdMob account — Google pays monthly once you cross $100.

**How it behaves:** debug builds use Google's test ad units, except the isolated
UI-test launch which disables ad configuration. Unconfigured release IDs stop
ad loading and fail the production pre-signing check. Gameplay remains available.
Remove Ads disables every ad, and owners can rewind directly. Interstitials
show at most every third level win, never during a new player's first three wins,
never mid-level. Live Google callbacks still require separate validation.

**Privacy:** `PrivacyInfo.xcprivacy` now declares Device ID collected for third-party advertising (no tracking — no IDFA is used). Validate the combined SDK/app privacy report and actual data use before completing App Store privacy answers.

## Play it

Open `ios/App/App.xcodeproj` in Xcode, pick the **App** scheme, and run on a
device or simulator (iPhone, portrait). Native CI currently uses Xcode 16.4.

## Official app icon

The approved three-tube artwork is stored in `artwork/app-icon.png` (1024×1024, opaque RGB PNG). The app's `AppIcon` asset catalog contains all eight iPhone size/scale entries plus the App Store marketing icon. iOS applies its own rounded corners.

To regenerate the catalog from the approved master, install Pillow and run `python scripts/generate_icons.py`. The generator resizes the approved image; it does not redraw or replace the design. A new app build is required for the icon to appear on installed devices and the App Store.

## Project layout

```
ios/App/App/
├── TidyUpApp.swift            # App entry
├── Info.plist
├── PrivacyInfo.xcprivacy      # Declares Device ID for third-party advertising (no tracking)
├── Assets.xcassets/           # AppIcon, AccentColor, LaunchBackground
└── Game/
    ├── Palette.swift          # 10-color candy palette (SwiftUI + SpriteKit)
    ├── Models.swift           # TubeState, pour rules (single source of truth)
    ├── LevelGenerator.swift   # Seeded, guaranteed-solvable level generator
    ├── GameEngine.swift       # Rules/state (ObservableObject), emits GameEvents
    ├── SoundManager.swift     # Runtime-synthesized SFX (no audio assets)
    ├── Haptics.swift          # Taptic accents
    ├── ProgressStore.swift    # Unlocked levels + stars in UserDefaults
    ├── AdsManager.swift       # Google Mobile Ads: rewarded + interstitial, pacing rules
    ├── StoreManager.swift     # StoreKit 2: products, purchase, restore, entitlements
    └── Views/
        ├── ContentView.swift      # Title screen, How to play, Settings gear
        ├── LevelSelectView.swift  # 50 levels, stars, locks, Settings gear
        ├── GameView.swift         # HUD, controls (Undo/Magic/Rewind/Restart), win overlay
        ├── BoardScene.swift       # SpriteKit playfield + animations
        ├── TubeNode.swift         # Glossy tube rendering + procedural textures
        └── SettingsView.swift     # Store: Remove Ads, Magic Pour pack, Restore Purchases
scripts/
├── apple-release.py           # Signing/validation (shared pattern + tidyup bundle)
├── apple-release-test.py      # Release-safety unit tests (runs on PR / ubuntu)
├── generate_project.py        # Regenerates project.pbxproj + App.xcscheme
└── generate_icons.py          # Regenerates the AppIcon set (PIL)
```

## Release pipeline

`.github/workflows/apple-release.yml` mirrors the other OverlordLoader apps:

- **PR:** `release-safety` runs seven release-helper tests and four ad-config
  validator tests on Ubuntu. The separate iOS workflow compiles the production
  Swift rules, builds the actual app, and drives XCTest UI journeys.
- **Manual dispatch** (`workflow_dispatch`, `main` branch only): `signed-release`
  uses `app-store-release-tidyup`. The production advertising configuration must
  pass before signing credentials are accessed. Upload defaults off; this does
  not submit the app for review.

Two deliberate adaptations vs. the sibling apps:

1. `scripts/apple-release.py` `ALLOWED` gains `app.tidyup.game` (one-line allowlist addition — needs Henry's review like any signing change).
2. No Node/Capacitor steps — this is a pure native app, so the workflow goes straight from checkout to `apple-release.py`.

The `app-store-release-tidyup` environment already contains the four required
secret names. Their presence does not establish certificate/profile validity.
Verify the existing profile matches `app.tidyup.game` and team `5U37FQG3VS`
before an authorized signing run; do not replace existing credentials blindly.

## Game design notes

**Addiction formula (built in):** instant readability (level 1 teaches itself in seconds, zero text), visible progress per move, cognitive itch (mixed tubes *feel* wrong), near-completion pressure, low-stakes recovery (unlimited undo, restart, no timers), satisfying closure (star-burst tube completions, confetti level wins).

**Levels:** 50, deterministic per index (seeded RNG — identical on every device, no storage). Generated by reverse-shuffling from the solved state, so every level is solvable by construction. Ramp: 3 colors + 2 spare tubes → 8 colors + 1 spare tube. Stars: 3/2/1 based on moves vs. par.

**Juice tuning (what was tuned and why):**
- Pour = tube tilt toward destination + 3 staggered liquid blobs along a curved path + splash particles + "glug" + landing pop + haptic. The tilt sells the *cause*; the staggered blobs read as a *stream* rather than a teleport.
- Tube completion = star burst (additive gold/white particles) + scale pop + ascending chime arpeggio + success haptic. Completion must feel like a *reward*, not just a state change.
- Level win = full-screen confetti rain (candy color sequence, gravity) + fanfare + delayed overlay so the celebration lands before UI appears.
- Illegal move = quick horizontal shake + dull error buzz. Fast (0.32s) so it never feels punishing.
- Selected tube lifts 16pt with a soft glow — the affordance for "this is the source".
- All sounds are synthesized at runtime (no assets to ship); all textures are procedural.

## Roadmap

- **M2:** themes (tube/liquid visual packs), daily challenge + streaks
- **M3:** boosters (extra tube, undo refill), AdMob rewarded/interstitial, IAP (remove ads, booster packs)
- **M4:** App Store Connect setup (IAP products, age rating, privacy labels), TestFlight, review, ship

## Apple review posture

No sign-in, no external billing or web links, offline puzzle play, and an ad SDK
whose collection and consent behavior require final archive/network review.
Portrait iPhone only. Bounded simulator tests do not certify every device,
StoreKit transport, live ads, or App Store readiness.


## Current launch-review status (December 8, 2026)

The source and manual release workflow are now versioned in this repository. Earlier instructions to create the repository or manually upload a workflow from Muse's separate workspace are superseded. Signing stays manual, upload defaults to off, and no App Store submission has occurred.

Final native run [48046442429](https://github.com/OverlordLoader/Tidyup/actions/runs/48046442429)
at `f5eacbc` passed all 50 generated boards and both actual XCTest journeys:
Magic Pour, Undo, relaunch recovery, win, Next, Levels, final-level touch targets
and the installed icon, plus Settings lookup feedback, alert dismissal and
return. The 2 UI tests passed with 0 failures in 113.020 seconds. This is an
unsigned iPhone 16 Pro simulator build on Xcode 16.4. All nine final PNGs were
opened: the previously low-contrast Levels title and Settings title are now
white and readable. Current scope is recorded in `.ai/CURRENT_TASK.md`.

The broader product direction is unresolved. Muse's October 1 potion-cabinet
mockup was a proposal, not a documented Henry approval. Its richer characters,
recipes and collection/economy screens are not implemented or claimed complete.
The approved app icon and existing 50-level puzzle are preserved.

Privacy declarations must be reconciled with the signed archive and actual
SDK/server behavior. The absence of an ATT prompt does not prove the absence of
tracking or collection. Do not copy a Device-ID-only declaration into App Store
Connect as a complete audit. App-scoped UserDefaults access is declared using
CA92.1. Physical-device, provider purchase/ads, signing and legal acceptance
remain open. Production AdMob placeholders deliberately fail the release gate.
