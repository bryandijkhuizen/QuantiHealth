# Fonts

Both families are bundled under the SIL Open Font License 1.1; the licence texts sit next to the files.

- `SpaceGrotesk-Variable.ttf`: Space Grotesk, variable weight, from github.com/floriankarsten/space-grotesk. The design uses weight 600, which has no static file, so `VPTextStyle` sets the weight axis.
- `Inter-Regular.otf`, `Inter-Medium.otf`, `Inter-SemiBold.otf`: Inter 3.19, from github.com/rsms/inter.

After adding or removing a file, list it under `UIAppFonts` in `Info.plist` and run `ruby Scripts/generate_project.rb`.
