# Contributing

Open a branch, keep all five Swift package test suites and the Xcode build green, and open a pull request describing the change and the checks you ran.

```bash
swift test --package-path packages/BakerNutrition
swift test --package-path packages/BakerLedger
swift test --package-path packages/BakerCloud
swift test --package-path packages/BakerFoodFacts
swift test --package-path packages/BakerCore
xcodebuild -project app/Baker.xcodeproj -scheme BakerNative \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

- Use your own signing team for device builds via the gitignored `app/App/Config/Baker.local.xcconfig`.
- Keep personal meal photos, diagnostic exports, backups, and credentials out of git.
- Do not bundle or redistribute Open Food Facts data in this repository without satisfying ODbL attribution and share-alike terms.
- Contributions are accepted under the repository's [MIT License](LICENSE).
