# Pawlaroid for iOS

SwiftUI app for the Pawlaroid photo backup server (`gcrevell/pawlaroid-server`). See the README for how to build and test a change.

## Things that are easy to get wrong

- Colors, and the views shared with gcrevell's other iOS apps (`Callout`, `FormField`, `Pill`, `Card`, `SegmentedPicker` and the rest), come from the `SatelliteNebula` package in gcrevell/theme. Change them there, then bump the version `project.pbxproj` pins.
- The project uses a synchronized folder group, so files added under `Pawlaroid/` are picked up without editing `project.pbxproj`.
- This repo is public. Keep personal domains, hostnames and team IDs out of it, which is why the bundle ID is `com.pawlaroid.Pawlaroid`.
- Don't set `DEVELOPMENT_TEAM` in the project. The team is picked in Xcode.
- `scripts/testflight`, `ExportOptions.plist` and the TestFlight action in `t3.json` are copied from gcrevell/ios-template and shared with the other iOS apps. Change them there, then copy them here; put what only Pawlaroid needs in `scripts/testflight.conf`. `template-sync <repo> --ios` reports a copy that differs.
- It targets iOS 27.0, so it builds with both the release Xcode and Xcode-beta on this Mac. Raise `IPHONEOS_DEPLOYMENT_TARGET` only when an API needs it, and then the README's requirements too.
