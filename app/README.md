# app

The Xcode project (`Baker.xcodeproj`, scheme `BakerNative`) and the SwiftUI screens under `App/`. Screen-facing logic lives in `packages/BakerCore`, which this target compiles directly; the four Foundation packages (`BakerLedger`, `BakerNutrition`, `BakerCloud`, `BakerFoodFacts`) are linked as local Swift packages.

- `App/Features/` — screens by area (Today, Calendar, Meals, Scan, Training, Onboarding, Profile, Settings).
- `App/NativeRootView.swift` — thin root shell delegating Today, Scan, and Settings flows to `NativeRootTodayFlow`, `NativeRootScanFlow`, and `NativeRootSettingsFlow`.
- `App/Services/` — platform adapters, image preprocessing, runtime composition, and `#if DEBUG` helpers.
- `App/Resources/` — fonts (OFL), app icon, `Assets.xcassets`, `InfoPlist.strings`, and `PreviewContent/FixtureAssets.xcassets` (fixture-only meal photos excluded from Release builds).
- `App/Config/` — `Baker.xcconfig` includes the gitignored `Baker.local.xcconfig` for your signing team.
- `UITests/` — simulator interaction tests on offline fixtures (`BakerUITests` scheme, run with `-parallel-testing-enabled NO`).

`App/Features`, `App/Services`, `packages/BakerCore/Sources/BakerCore`, and `UITests` use folder-synchronized groups (`PBXFileSystemSynchronizedRootGroup`), so new Swift files in those directories compile automatically. Top-level files in `App/` and resources in `App/Resources/` still need explicit `project.pbxproj` entries.

Screenshots: `scripts/screenshot.sh <Screen> <out.png> [--theme=light|dark] [--state=...]` or `--matrix <dir> --screens=...` (`--matrix=<dir>` also works). The app reads launch arguments (`-devScreen`, `-theme`, `-state`, `-dynamicType`, `-increaseContrast`, `-reduceTransparency`, `-scrollAnchor`) in DEBUG builds and renders offline fixtures. Keep the default five-second settle and inspect every capture; the first frame can be the loading state. `--no-build` reuses the previous Debug app. Simulator appearance and accessibility preferences are restored on exit.

Strings: edit the English table in `packages/BakerCore/Sources/BakerCore/Localization/BakerStrings.swift`; `LocalizationTests` checks that typed keys resolve.
