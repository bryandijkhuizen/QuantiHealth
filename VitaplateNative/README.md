# Vitaplate Native

iPhone app for logging food: one daily maximum in kcal, three macros and little else. SwiftUI, SwiftData, iOS 17 and later, portrait. The design and the build brief are in `Design/` (`PROMPT.md`, `SCHERMEN.md`, `merk/tokens.json`, `schermen/`).

Generate the Xcode project after adding or removing files:

```sh
ruby Scripts/generate_project.rb
```

Regenerate the color sets after changing `Design/merk/tokens.json`:

```sh
python3 Scripts/generate_colors.py
```

Run the tests:

```sh
bash ../scripts/test_vitaplate_native.sh
```

## Layout

- `VitaplateNative/Rules`: all calculation rules as pure Swift types without UI, covered by unit tests.
- `VitaplateNative/Models`: SwiftData models. Version 1 stores everything on the device.
- `VitaplateNative/UI`: design tokens (`VPTheme`), components (`VP*`) and the app shell with the tab bar.
- `VitaplateNative/Views`: the screens.

Open the component gallery in a debug build with the launch argument `-VPGallery`.
`-VPSampleData` fills an in-memory store with an example day, and `-VPSampleDatabase` replaces Open Food Facts with a stand-in that sends no requests.
`-VPSampleHealth` shows Apple Health as connected with 28 example days without touching HealthKit, and `-VPWelcome` opens the Welcome screen again.

Apple Health needs the HealthKit capability (`Resources/VitaplateNative.entitlements`). All HealthKit code is in `Services/VitaplateHealthKitService.swift`. Build for the simulator with signing left on, otherwise the entitlement is missing and Connect does nothing.

Open Food Facts asks for a contact address in the User-Agent. Set `VPContactEmail` in `Resources/Info.plist` before release.

## Open points

- The bundle identifier `com.bryandijkh.vitaplate` is provisional.
- The font files for Space Grotesk and Inter are not bundled yet, see `VitaplateNative/Resources/Fonts/README.md`.
