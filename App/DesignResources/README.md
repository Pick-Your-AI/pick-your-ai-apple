# Apple Design Resources & Icon Composer Layer Kit

This directory contains the 1024×1024 vector source layers for the Pick Your AI
application icon, structured directly for [Apple Icon Composer](https://developer.apple.com/design/resources/)
and the [Apple App Icons Human Interface Guidelines](https://developer.apple.com/design/human-interface-guidelines/app-icons).

These authoring assets stay outside `Planner.xcodeproj`'s `PBXResourcesBuildPhase`
so they do not increase the runtime `.app` bundle size. Compiled runtime icons
live in [AppIcon.appiconset](../Assets.xcassets/AppIcon.appiconset/Contents.json).

## Grid, concentricity and Liquid Glass layer stack

All five SVGs share an exact `0 0 1024 1024` canvas with no pre-masked squircle
corners (the system applies concentric hardware/springboard masking and Liquid
Glass edge refraction automatically):

| Z-order | File | Role & Icon Composer material setting |
| --- | --- | --- |
| 1 (Back) | [01-Background.svg](IconLayers/01-Background.svg) | Full-bleed background fill (`#F3FAF9` → `#E0F2EF` Light; `#072221` → `#031212` Dark; `#000000` Tinted). |
| 2 | [02-StackBase.svg](IconLayers/02-StackBase.svg) | Foundation stack plane (`cy = 634`), 824×824 safe zone. Set subtle glass translucency (15%) in Icon Composer. |
| 3 | [03-StackMiddle.svg](IconLayers/03-StackMiddle.svg) | Middleware/evaluation stack plane (`cy = 524`). Set glass translucency (25%) and ambient drop shadow. |
| 4 | [04-StackTop.svg](IconLayers/04-StackTop.svg) | Active configuration stack plane (`cy = 414`). Primary specular highlight layer. |
| 5 (Front) | [05-Sparkle.svg](IconLayers/05-Sparkle.svg) | Signal accent (`cx = 766, cy = 252`), opaque warm amber (`#F59E0B` Light / `#FBBF24` Dark / `100%` luminance Tinted). |

## Dual-toolchain compatibility note

Because `native-evidence-rendering` pins Xcode 16.4 (`16F6`) while
`submission-sdk` and `native-simulator` pin Xcode 26.3 (`17C529`), runtime builds
currently compile the universal `1024x1024` Light, Dark and Tinted raster set in
`App/Assets.xcassets/AppIcon.appiconset` (supported by both `actool` 16.4 and
26.3, and automatically elevated with Liquid Glass lighting on iOS/iPadOS 26).
When the development floor moves exclusively to Xcode 26+, import `01`–`05` into
Icon Composer to export a single `.icon` document if per-layer custom refraction
parameters are desired.
