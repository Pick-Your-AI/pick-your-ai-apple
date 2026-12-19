# Apple Design Resources & Icon Composer Layer Kit

This directory contains the 1024×1024 vector source layers for the Pick Your AI
application icon, derived directly from the organization brand kit's unmodified mark
geometry (`logo/mark.svg` in `Pick-Your-AI/pick-your-ai-brand-kit`, v1.0.0) and
structured for [Apple Icon Composer](https://developer.apple.com/design/resources/)
and the [Apple App Icons Human Interface Guidelines](https://developer.apple.com/design/human-interface-guidelines/app-icons).

These authoring assets stay outside `Planner.xcodeproj`'s `PBXResourcesBuildPhase`
so they do not increase the runtime `.app` bundle size. Compiled runtime icons
live in [AppIcon.appiconset](../Assets.xcassets/AppIcon.appiconset/Contents.json).

## Grid, concentricity and brand-kit mark layers

All three SVGs share an exact `0 0 1024 1024` canvas scaled `32×` from the brand
kit's `32×32` grid with no pre-masked squircle corners (the system applies
concentric hardware/springboard masking and Liquid Glass edge refraction
automatically):

| Z-order | File | Role & palette token |
| --- | --- | --- |
| 1 (Back) | [01-Tile.svg](IconLayers/01-Tile.svg) | Full-bleed brand teal tile (`#0f766e` / `--color-brand`). |
| 2 | [02-LetterP.svg](IconLayers/02-LetterP.svg) | Unmodified "P" outline path scaled `32×` from `logo/mark.svg` (`#ffffff` / `--color-on-brand`). |
| 3 (Front) | [03-Dot.svg](IconLayers/03-Dot.svg) | Signature amber accent dot (`cx = 736, cy = 704, r = 80`, `#fbbf24` / `--color-brand-dot`). |

## Dual-toolchain compatibility note

Because `native-evidence-rendering` pins Xcode 16.4 (`16F6`) while
`submission-sdk` and `native-simulator` pin Xcode 26.3 (`17C529`), runtime builds
currently compile the universal `1024x1024` Light, Dark and Tinted raster set in
`App/Assets.xcassets/AppIcon.appiconset` (supported by both `actool` 16.4 and
26.3, and automatically elevated with Liquid Glass lighting on iOS/iPadOS 26).
When the development floor moves exclusively to Xcode 26+, import `01`–`03` into
Icon Composer to export a single `.icon` document if per-layer custom refraction
parameters are desired.
