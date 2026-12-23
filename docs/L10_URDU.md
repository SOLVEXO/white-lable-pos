# L10 — Urdu

* Language is a DEVICE preference (Settings → Language: English / اردو), saved locally, kept across sign-out. Urdu switches the app to right-to-left (GetMaterialApp locale `ur_PK` + `flutter_localizations` delegates). Digits: Western 0-9 by default; "Urdu digits" switch (۰-۹) is offered only with Urdu (`localDigits()` helper).
* Strings: GetX `.tr` with the English text as the key (`lib/app/l10n/app_translations.dart`). A missing Urdu entry shows English. ~50 core till words are translated; screens adopt `.tr` as they are touched.
* Receipts: `ReceiptLabels.urdu` is used by raster (image) printing, which shapes Urdu with the platform engine and the bundled font — no printer code page needed.
* Font: Noto Nastaliq Urdu (variable), `assets/app_fonts/noto_nastaliq/`, licence SIL OFL 1.1 (`OFL.txt` next to the font, declared in pubspec assets; copyright The Noto Project Authors, https://github.com/notofonts/nastaliq). Registered as family "Noto Nastaliq Urdu" (also the raster printer's fallback family).
