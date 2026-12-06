# baker Privacy Policy

Last updated: 6 December 2026.

Brandraft is the publisher and data controller for **baker**. Your diary stays on this device unless you turn on daily iCloud copies. **baker** stores your profile, body measurements and weight history, goals, meals, corrections, saved foods, workouts, routines, preferences and meal photos locally. You can use food search, manual logging and training without an account. baker has no diary server, advertising, tracking or automatic analytics uploads.

## On-device Apple Intelligence analysis

Apple Intelligence analysis runs on this device. Photos, descriptions and prompts are not uploaded in this mode. Availability depends on your iPhone, iOS version and Apple Intelligence readiness. An Apple analysis failure never automatically sends your data to the cloud scan service.

## Optional baker+ Cloud Scan

When you subscribe to **baker+**, Cloud Scan is selected by default (you can switch to Apple Intelligence anytime in Settings). Before your first Cloud Scan upload, baker asks for your explicit permission and names Anthropic. In Cloud Scan mode, meal photos (along with optional camera depth scale measurements when available) and descriptions you scan are sent to baker’s scan service (hosted on Cloudflare Workers). Like any remote service, Cloudflare receives ordinary network metadata such as your IP address. The service verifies your signed App Store transaction and sends only the meal input, optional physical scale cue, and nutrition-estimation instructions to Anthropic. baker does not store scan content or use it for training. It keeps short-lived request counters for abuse prevention (up to 60 scans a day per subscription). Third-party processors used for baker’s services (Cloudflare and Anthropic) are bound to protect your data under their commercial privacy and retention commitments.

## Barcodes and nutrition labels

Barcodes check your saved foods first. When a product is not saved locally, scanning or typing its barcode sends the barcode number to baker’s food lookup service (hosted on Cloudflare Workers), which checks baker’s food database and falls back to Open Food Facts if not found (or directly to Open Food Facts if no hosted lookup service is configured or available). When you save a newly created or label-scanned barcoded food in the official app with product sharing enabled (you can turn this off on the save form), baker uploads the product name, brand, barcode, serving size and per-100 g nutrition values anonymously to improve baker’s food database; the barcode database stores only a salted one-way hash of your network address or prefix for abuse prevention and never stores your profile, diary, workout or label photo. Nutrition labels are read on this device; temporary label photos are discarded after reading. Foods you confirm are saved locally.

## Optional diagnostics

Diagnostics stay on this device for up to seven days, capped at 200 events, and are excluded from device backups and diary exports. They contain technical stages, safe error codes, app/OS versions and random attempt identifiers, not diary content, photos, account details or tokens. Nothing is sent automatically. If you tap **Send report** in **Settings › Diagnostics**, baker uploads that technical diagnostic report (and any note you type) to baker’s diagnostics endpoint so bugs can be investigated. Uploaded reports are retained in Cloudflare Workers Logs under Cloudflare’s log retention window and may be forwarded to the developer’s issue tracker for bug triage. Avoid including private diary data in any note you type.

## Retention and backups

You control retention. Meals, photos, profile and training records remain locally until you change or remove them, use **Delete all data** in Settings, or remove the installation’s data. Exported backups include diary data and photos, so protect them and delete unwanted copies yourself. System device backups may also contain the diary.

If you turn on daily copies in Settings, baker saves a backup file of the diary and photos to your own iCloud Drive each day and keeps the last seven for each device; Apple stores them under your Apple Account and the publisher cannot access them. Turning copies off stops new ones; delete existing copies in the Files app under **iCloud Drive › baker**. baker does not synchronize the diary between devices. Manage backup copies separately when uninstalling baker. There is no baker server account to delete, and the publisher cannot retrieve your local diary.

## Contact and your choices

For private privacy questions, corrections, or deletion requests about information sent to support, email [support@brandraft.dev](mailto:support@brandraft.dev). For general help or public bug reports, see [SUPPORT.md](SUPPORT.md) (never post personal diary data, backups, or credentials publicly). Depending on your location, you may have rights to access, correct, delete, restrict or object to processing, and to complain to a data protection authority. The publisher cannot access or recover your on-device diary; requests about Anthropic or Open Food Facts processing should also be directed to those providers.

## Third-party privacy information

- Anthropic: https://privacy.anthropic.com/
- Open Food Facts: https://world.openfoodfacts.org/privacy
- Apple device backups: https://support.apple.com/guide/iphone/back-up-iphone-iph3ecf67d29/ios
