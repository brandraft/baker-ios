<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset=".github/assets/icon-dark.png">
    <img src=".github/assets/icon-light.png" width="96" height="96" alt="baker app icon">
  </picture>
</p>
<h1 align="center">baker</h1>
<p align="center">An open source food and strength diary for iPhone.</p>
<p align="center">
  <a href="https://apps.apple.com/app/id6784975733">
    <img src="https://toolbox.marketingtools.apple.com/api/v2/badges/download-on-the-app-store/black/en-us" height="44" alt="Download on the App Store">
  </a>
</p>
<p align="center">
  <img src=".github/assets/screenshots.png" width="720" alt="baker screens: today's diary, a photo scan being reviewed, and a workout in progress">
</p>

## What it does

- **Food diary & bundled USDA food bank:** Search ~11,800 foods offline (USDA FoodData Central), pick a portion, or enter calories and macros directly.
- **Barcodes & nutrition labels:** Scan retail barcodes (saved foods first, then Open Food Facts) or read nutrition labels directly on-device into an editable form.
- **Meal photo & description scanning:** Runs offline on supported iPhones via Apple Intelligence, or via an optional hosted scan proxy when configured. Scans estimate foods, portions, and macros directly (using LiDAR depth scale when available), with optional food-bank swaps before saving.
- **Recipes, repeats & imports:** Save cooked-weight recipes, repeat/move/copy meals, and import MacroFactor Food Log CSV exports.
- **Strength training:** Build routines, log sets with rest timers and supersets, and edit workout history offline.
- **Backups:** Export/import `.bakerbackup` archives manually or keep optional daily copies in your own iCloud Drive.

## Repository layout

| Path | Purpose |
| --- | --- |
| `app/` | Xcode project (`Baker.xcodeproj`) and SwiftUI views |
| `packages/BakerCore/` | Screen logic, design system, routing, and local services |
| `packages/BakerLedger/` | On-device JSON diary (`ledger.json`) and `.bakerbackup` archive format |
| `packages/BakerNutrition/` | Bundled USDA food bank, search, and meal perception contract |
| `packages/BakerFoodFacts/` | Barcode lookup client and Open Food Facts fallback |
| `packages/BakerCloud/` | Optional hosted scan and diagnostics client |
| `scripts/` | App icon renderer, iCloud signing validator, and simulator screenshot helper |

## Build and test

Requires Xcode 26.3+ (Xcode 27 for on-device Apple photo analysis) and an iOS Simulator.

```bash
swift test --package-path packages/BakerNutrition
swift test --package-path packages/BakerLedger
swift test --package-path packages/BakerCloud
swift test --package-path packages/BakerFoodFacts
swift test --package-path packages/BakerCore
xcodebuild -project app/Baker.xcodeproj -scheme BakerNative \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

Open `app/Baker.xcodeproj` and select the `BakerNative` scheme to run on Simulator. For a physical device, copy `app/App/Config/Baker.local.xcconfig.template` to `app/App/Config/Baker.local.xcconfig` (gitignored) and set your Apple Developer `DEVELOPMENT_TEAM` and `PRODUCT_BUNDLE_IDENTIFIER`.

Self-hosted builds work with no hosted baker backend required (`BAKER_SCAN_PROXY_URL` is blank by default in `app/App/Config/Baker.xcconfig`; unrecognized barcodes fall back directly to Open Food Facts, while the food diary, bundled USDA food bank, label OCR, and training work offline). Hosted backend services are maintained separately.

## Legal & support

- [Privacy Policy](PRIVACY.md)
- [Terms](TERMS.md)
- [Support](SUPPORT.md)
- [Security](SECURITY.md)
- [Third-Party Notices](THIRD_PARTY_NOTICES.md)

## License

Source code is licensed under the [MIT License](LICENSE). Third-party data, fonts, and marks keep their own licenses; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

The MIT License covers the source code only and does not grant rights to the **baker** app name, brand mark, or app icons as associated with the official Brandraft App Store release.
