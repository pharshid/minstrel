# Libron bundled typeface

Unmodified standard desktop/e-reader TrueType faces from Nico Verbruggen's Libron v0.33 release (December 5, 2026). This is the ordinary `Libron.zip` asset, not the Kobo, web, CrossPoint or alternate variant.

Upstream: https://github.com/nicoverbruggen/libron/releases/tag/v0.33

Upstream ZIP SHA-256: `ba1d39c9446804acf4ddca95fb6b0a1580b92bad65f3a06552429ed53f458ac4`.

License: SIL Open Font License 1.1; the unchanged tagged upstream license is `OFL.txt`. No font files have been modified or renamed. `build.py` verifies the four font and license digests, copies them into the application bundle, and registers the faces through `UIAppFonts`. Application code selects the explicit PostScript names to preserve bold and italic traits on iOS 8.
