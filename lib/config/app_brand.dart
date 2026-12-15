/// Solvexo POS is ONE product, not a white-label: the app's own identity (name, theme, native splash, launcher icon) is fixed here.
/// The brand COLOURS live in the design system (`AppPalette`, lib/core/design/tokens/palette.dart).
///
/// Branding rule: once the app knows its store, every branded surface (splash, PIN login, owner gate, POS and seller headers)
/// shows THAT store's name and logo exactly as its web storefront does — `StoreBrandingService` fetches and caches them, and
/// `StoreBrandLogo` draws them. [appName] / [posName] are what shows BEFORE a store is known (the pre-login screen, a fresh install)
/// and in anything that is about the product itself (About, licences). The native splash and the app icon always stay Solvexo:
/// they are baked into the binary and cannot change at runtime.
/// (A store's receipt logo/header/footer/tax id still come from its POS settings; the web logo is only the receipt's fallback.)
class AppBrand {
  const AppBrand._();

  static const String appName = 'Solvexo';
  static const String posName = 'Solvexo POS';
  static const String marketplaceName = 'Solvexo';
}
