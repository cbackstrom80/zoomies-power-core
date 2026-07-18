# Put the Power Core App on Your iPhone

## Fastest route: run directly from Xcode

You can install and test the app on your own iPhone from Xcode. A paid Apple Developer Program membership is not required for personal-device development testing. TestFlight and App Store distribution require program membership.

### You need

- A Mac capable of running the current Xcode release
- Xcode installed from the Mac App Store or Apple Developer site
- Your iPhone and a USB cable for the first connection
- An Apple Account signed into Xcode
- The extracted `PowerCore_iOS_Branded_v3` folder

## 1. Extract the ZIP

1. Download the master ZIP.
2. Double-click it in Finder.
3. Move the resulting `PowerCore_iOS_Branded_v3` folder somewhere permanent, such as:

```text
~/Developer/PowerCore_iOS_Branded_v3
```

Do not run the project from inside the ZIP preview.

## 2. Open the project

1. Launch Xcode.
2. Choose **Open Existing Project**.
3. Open:

```text
PowerCore_iOS_Branded_v3/PowerCore.xcodeproj
```

4. Wait for Xcode to finish indexing.
5. In the left project navigator, click the blue **PowerCore** project icon.

## 3. Add your Apple Account to Xcode

1. In Xcode, open **Xcode > Settings**.
2. Select **Accounts**.
3. Click the `+` button.
4. Choose **Apple Account** and sign in.
5. Close Settings after your account appears.

## 4. Configure signing

1. Select the **PowerCore** project in the navigator.
2. Select the **PowerCore** target under TARGETS.
3. Open **Signing & Capabilities**.
4. Leave **Automatically manage signing** enabled.
5. Choose your Apple Account or **Personal Team** in the **Team** menu.
6. If Xcode says the bundle identifier is unavailable, change it from:

```text
com.powercore.toys.app
```

to something unique, for example:

```text
com.yourname.powercore.prototype
```

7. Wait until the signing status no longer shows a red error.

## 5. Connect and prepare your iPhone

1. Connect the iPhone to the Mac using USB.
2. Unlock the iPhone.
3. Tap **Trust** if the phone asks whether to trust the computer.
4. In Xcode, open the run-destination menu near the top toolbar.
5. Select your iPhone.
6. If Xcode asks to register or prepare the device, allow it to continue.

### Enable Developer Mode

To run development-signed apps, the phone may require Developer Mode:

1. Open **Settings** on the iPhone.
2. Go to **Privacy & Security**.
3. Scroll to **Developer Mode**.
4. Turn it on.
5. Restart when prompted.
6. Unlock the phone and confirm Developer Mode after restart.

If Developer Mode is not shown yet, reconnect the phone to Xcode and attempt one build; iOS commonly exposes the setting after Xcode prepares the device.

## 6. Build and run

1. Confirm the scheme at the top of Xcode says **PowerCore**.
2. Confirm your iPhone is the selected destination.
3. Click the triangular **Run** button, or choose **Product > Run**.
4. Xcode will compile, sign, install, and launch the app.
5. Keep the iPhone unlocked during the first installation.

## 7. First launch

1. Walk through the four Power Core story screens.
2. Tap **Begin Discovery**.
3. Allow Bluetooth access when iOS asks.
4. The app works immediately in demo mode without a physical Core.
5. Use **Start Ride** to run the simulated speed, energy, distance, and mission experience.

## 8. Connect the physical nRF52840 later

The current nRF52840 Motion Project does not yet implement the Power Core BLE service. The app will only discover a toy after the firmware:

- Advertises service UUID `7A0A0001-8B3D-4F6E-9C2A-1E5B6D7F0001`
- Exposes the Device Info characteristic
- Exposes and notifies the Live Status characteristic
- Uses the payloads documented in `FirmwareContract/POWERCORE_BLE_PROTOCOL.md`

The app remains usable as a product prototype while that firmware work is underway.

## Common problems

### Xcode says “Signing requires a development team”

Select the target, open **Signing & Capabilities**, and choose your Personal Team.

### The bundle identifier is already in use

Change it to a unique reverse-domain value, such as `com.cbackstrom.powercore.prototype`.

### The iPhone is not listed

- Unlock it.
- Reconnect the cable.
- Accept the Trust prompt.
- Open **Window > Devices and Simulators** or the current Xcode Device Hub and wait for preparation to finish.

### Developer Mode is missing

Select the iPhone as the Xcode destination and attempt to run once, then check **Settings > Privacy & Security** again.

### The app installs but cannot scan

- Confirm Bluetooth is enabled.
- Confirm you allowed Bluetooth permission.
- Remember that the current firmware does not yet advertise the Power Core service.

### The app opens in demo mode

That is expected. Demo mode is intentional until live nRF52840 telemetry is implemented.

### You see build errors after opening the project

- Update Xcode.
- Confirm the deployment target remains iOS 17 or newer.
- Choose **Product > Clean Build Folder** while holding Option.
- Delete Xcode Derived Data for PowerCore and rebuild.

## Optional: run wirelessly after the first USB pairing

Once the phone is paired with Xcode and both devices are on the same network, use Xcode's device management interface to enable network connection. You can then choose the phone as a run destination without keeping the cable connected.

## Optional: share with Ben and Dylan through TestFlight

Direct Xcode installation is best for your own phone. To distribute builds to testers without connecting each phone to your Mac:

1. Enroll in the Apple Developer Program.
2. Create the app record in App Store Connect.
3. Change the bundle identifier to the registered App ID.
4. In Xcode, choose **Product > Archive**.
5. In Organizer, choose **Distribute App > App Store Connect > Upload**.
6. In App Store Connect, open the app's **TestFlight** tab.
7. Add internal or external testers.
8. Testers install Apple's TestFlight app and accept the invitation.

External TestFlight testing can require Apple's beta review before the build is available to invited external testers.

## Official Apple references

- Running your app on simulated or physical devices
- Enabling Developer Mode on a device
- Programs overview and membership comparison
- Distributing your app for beta testing and releases
- TestFlight overview
