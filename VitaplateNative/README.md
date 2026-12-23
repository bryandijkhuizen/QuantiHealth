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
`-VPSampleAccount` shows a connected account with a plan proposal waiting, without a server (add `-VPSampleAccountOff` for the card before connecting), `-VitaplateAPIBaseURL https://…` points a debug build at another server.
`-VPSampleHealth` shows Apple Health as connected with 28 example days without touching HealthKit, and `-VPWelcome` opens the Welcome screen again.

Apple Health needs the HealthKit capability (`Resources/VitaplateNative.entitlements`). All HealthKit code is in `Services/VitaplateHealthKitService.swift`. Build for the simulator with signing left on, otherwise the entitlement is missing and Connect does nothing.

Open Food Facts asks for a contact address in the User-Agent. The TestFlight workflow takes it from the GitHub secret `VITAPLATE_CONTACT_EMAIL` and passes it as the build setting `VP_CONTACT_EMAIL`. Do not put the address in the repo. Local builds send none.

## Screen texts

The texts are English and live in `Resources/Localizable.xcstrings`. Xcode fills the catalog when you build in the app. After a build from the command line, run `Scripts/sync_strings.sh <derived data folder>`.

## Scan label

`Views/Scan/ScanLabelScreen.swift` takes a photo, `Services/LabelReader.swift` reads its text on the device and `Rules/LabelRule.swift` picks the values per 100 out of it. Dutch, English, German and French labels. The camera part only runs on a real iPhone; the simulator shows the state without a camera.

## Account and assistant

- `Rules/SyncRule.swift` decides what is sent: the plan when it changed, and each day whose entries differ from what was sent last. A day that became empty is cleared on the server.
- `Services/VitaplateAccount.swift` signs in, keeps the session in the keychain and talks to the server behind `VitaplateServing`.
- A proposal never changes the plan by itself. 'Use this plan' saves it on the iPhone from today and then tells the server; a proposal below the resting energy cannot be used.
- `Rules/LiveRule.swift` covers the open connection (`GET /vita/events`) the app keeps while it is in front: the server says when a proposal, the shared profile or Quantivita's body values changed, and the app syncs that part at once. It reconnects after 2, 4, 8 … seconds, a minute at most.
- `Rules/ProfileShareRule.swift` decides what goes to the shared Vita profile and what is taken from it. Vitaplate sends weight, height, birth year and sex only when they were typed here, and takes a fact that another Vita app set later. A newer weight from Quantivita is taken like one from Apple Health and is not shared on. A first About you is filled in from another Vita app, then Quantivita, then Apple Health, and offers Sign in with Apple while it is still empty. Height, birth year and sex that were filled in from Quantivita and left alone keep following Quantivita; once typed here they are Vitaplate's own. In a profile that was there before the account, facts without a moment (typed before sharing existed) give way to Quantivita too. How active someone is stays in Vitaplate. A shared sex of 'other' is left alone, because the formula needs female or male.
- The server side is `services/quantivita-mcp/server/src/nutrition.js` with the MCP tools `get_nutrition_plan`, `validate_nutrition_plan`, `propose_nutrition_plan` and `get_food_log`.

## Privacy

- Everything logged stays on the device, and in Apple Health after Connect. Without an account nothing goes to a server.
- The account is optional: 'Sign in with Apple' under Plan, the shared Vita login of the Quantivita server. Once connected, the plan and the logged days go to that server so an assistant linked there over MCP can read them and propose a plan. 'Disconnect' removes them from the server; the iPhone keeps everything. The shared profile stays on the server while Quantivita or another Vita app uses the account.
- A search term or a barcode goes to Open Food Facts. A label photo is read on the device and not kept.
- `Resources/PrivacyInfo.xcprivacy` declares no tracking, no collected data and the use of UserDefaults (reason CA92.1).
- Usage texts for the camera and Apple Health are in `Resources/Info.plist`.

## Before TestFlight

These steps need the owner of the Apple account and are not done yet:

1. Run the TestFlight workflow once for `vitaplate-native` with `bootstrap_signing` on. It registers the bundle identifier `com.bryandijkh.vitaplate` with HealthKit and makes the signing assets.
2. Create the app in App Store Connect and answer the privacy questions with the points above.
3. Set the GitHub secret `VITAPLATE_CONTACT_EMAIL`.
4. Run the workflow again, or push the tag `vitaplate-native-ios-v<version>`, to upload a build.
5. Test on an iPhone what the simulator cannot show: the camera for barcodes and labels, the light, and reading weight and energy from Apple Health.

## Open points

- The tab bar and the number inputs stop growing at the larger text sizes, so they keep fitting the screen. All other text follows Dynamic Type.
- Screens that are pushed have a back arrow where the design shows Cancel.
