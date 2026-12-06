# Third-Party Notices and Attribution

Copyright (c) 2026 Brandraft. Owner-authored source code in this repository is licensed under the [MIT License](LICENSE). No trademark rights are granted to the **baker** name or brand mark.

## USDA FoodData Central

The bundled food bank (`packages/BakerNutrition/Sources/BakerNutrition/FoodBank/`) is derived from USDA FoodData Central Foundation, Survey (FNDDS), and SR Legacy releases (CC0 1.0 Public Domain Dedication). Source attribution, identifiers, and data-quality metadata are retained in `sources.json` and `foodbank-manifest.json`.

Credit: U.S. Department of Agriculture, Agricultural Research Service. FoodData Central.

## Open Food Facts

Open Food Facts data is not bundled in this repository. When scanning or typing an unrecognized barcode, the app looks up that product and, if confirmed by the user, stores its nutrition values locally in the user's diary. Open Food Facts data is © Open Food Facts contributors and is made available under the Open Database License (ODbL 1.0, https://opendatacommons.org/licenses/odbl/1-0/); individual contents are under the Database Contents License (DbCL 1.0, https://opendatacommons.org/licenses/dbcl/1-0/). Test fixtures are hand-written and contain no Open Food Facts records.

## Fonts

Bundled fonts (`InstrumentSerif` and `Newsreader`) are licensed under the SIL Open Font License 1.1; full license texts are included in `app/App/Resources/Fonts/`.

## Sample assets and trademarks

- The six sample meal photos in `FixtureAssets.xcassets` (fixture-only, excluded from Release builds) are CC0; attribution is in `app/App/Resources/FOOD-PHOTO-CREDITS.md`.
- Apple owns the Apple Intelligence mark and supplies the unmodified `apple.intelligence` SF Symbol.
- MacroFactor is a trademark of Stronger By Science Technologies LLC and is referenced only for CSV import compatibility.
- The Swift packages have no third-party Swift package dependencies.
