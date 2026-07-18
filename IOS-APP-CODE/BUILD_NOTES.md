# Build Notes and Validation

## Validated here

- Every Swift file was parsed with the Swift frontend for syntax errors.
- The generated Xcode project file passed `plutil -lint`.
- Every asset-catalog JSON file was generated programmatically.
- The app icon is a 1024 x 1024 PNG.
- The project includes a shared `PowerCore` scheme.
- The project uses an explicit Info.plist with Bluetooth descriptions and branded launch assets.

## Not possible to validate in this environment

This environment does not contain Apple's iOS SDK or Xcode, so I could not perform a full `xcodebuild` compile, code-sign the target, run an iOS simulator, or install on a physical iPhone.

The first full type-check and runtime validation must therefore occur in Xcode on your Mac. The phone-install guide includes the exact process and troubleshooting steps.

## Expected first-run state

- Story onboarding is shown once.
- The app enters demo mode without hardware.
- Start Ride creates simulated telemetry.
- Connect Core scans only for the custom service UUID.
- No physical device will appear until the nRF52840 firmware implements the BLE contract.
