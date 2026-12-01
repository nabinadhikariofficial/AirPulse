# AirHaptics

AirHaptics turns a Fitbit Air into a wrist alert for Apple Shortcuts. It provides a three-pulse low-battery alert and a two-pulse charging-complete alert by default. You can also run a short vibration, choose a custom pattern, or read the Fitbit battery in a Shortcut. The app uses local Bluetooth and stores your device keys in the iPhone Keychain.

The source is based on [Pebble at ac1b90f](https://github.com/medpar/pebble/tree/ac1b90fc08f923efe0d5f2d3621119f7835fea35). The independent project has no affiliation with Google, Fitbit, or Apple. The simulator and unsigned iPhone builds were verified with Xcode 27.2. Shortcuts registration and locked-phone delivery still require the device checks below.

## Build and install

Install full Xcode with iOS platform support. The deployment target is iOS 18. Use a release of Xcode that supports the iOS version on your phone. If needed, point the current terminal at full Xcode.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodebuild -version
```

The scripts automatically use the workspace-local Miniconda environment when it exists. They also accept `CMAKE_BIN` and `PYTHON_BIN` overrides. To reproduce the development setup from the repository root:

```sh
conda create --prefix ./.private/conda/airpulse -c defaults --override-channels python=3.12 cmake pip
./.private/conda/airpulse/bin/python -m pip install mitmproxy==12.2.3
./scripts/prepare-native.sh
```

CMake 3.25+, Git and curl are sufficient to prepare and build the app. The Python additions support the upstream offline tests. The preparation script fetches Golden Gate at its pinned revision and verifies the Mbed TLS archive checksum. It applies the same NIP cleanup patch as Pebble.

1. Add your Apple Account in Xcode → Settings → Accounts.
2. Connect the iPhone over USB, unlock it and trust the Mac. In Xcode select the device to start pairing.
3. On iPhone, go to Settings → Privacy & Security → Developer Mode, enable it, restart, then confirm and unlock. [Apple Developer Mode instructions](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device)
4. Generate the Xcode project. Set a stable, unique bundle identifier if Xcode reports that the default is unavailable.

   ```sh
   AIR_BUNDLE_ID=com.yourname.airhaptics ./scripts/generate-xcode.sh device
   open .private/ios-project/AirHaptics.xcodeproj
   ```

5. In Signing & Capabilities for the AirHaptics target, enable automatic signing and select your Personal Team. Select the AirHaptics scheme and your iPhone, then choose Product → Run. For a command-line build set `AIR_DEVELOPMENT_TEAM` and run `./scripts/build-ios.sh`. Keep the same bundle ID and team across reinstalls so the app retains access to its data.
6. Launch AirHaptics once, then configure the band. Disconnect the debugger for background testing.

Apple’s free Personal Team permits testing on personal devices. Provisioning profiles expire after seven days, so rebuild and reinstall before relying on the next alert. Apple also limits free teams to 10 App IDs and three devices per platform, with seven-day registration periods. Capabilities and distribution options are limited. AirHaptics uses the Bluetooth usage description and `bluetooth-central` background mode in its Info.plist. The app target contains the App Intents. It uses the default Keychain access group and local notifications without push, HealthKit, App Groups or other optional entitlements. [Apple developer account limits](https://developer.apple.com/help/account/basics/about-your-developer-account)

### Simulator

Install an iOS Simulator runtime in **Xcode → Settings → Components**. Generate and open the simulator project, select an iPhone simulator next to the AirHaptics scheme, then press **⌘R**. [Install a simulator runtime](https://developer.apple.com/documentation/Xcode/downloading-and-installing-additional-xcode-components)

```sh
./scripts/generate-xcode.sh simulator
open .private/simulator-project/AirHaptics.xcodeproj
```

For a command-line run, start an iPhone simulator first.

```sh
./scripts/build-simulator.sh
xcrun simctl install booted .private/simulator-project/Debug-iphonesimulator/AirHaptics.app
xcrun simctl launch booted com.airpulse.airhaptics
```

Simulator mode uses a mock band and separate configuration. Tests and previews never require Bluetooth or real Fitbit keys. If the built app is in a different output directory, use Xcode Product → Run with an iPhone Simulator selected.

## Connect your Fitbit Air

1. Keep your Air paired in Google Health. Obtain the key JSON for the Fitbit Air you own using Pebble’s documented procedure. The upstream one-time setup requires access to your own Google Health session. AirHaptics itself uses the resulting file offline. [Pebble’s device-key setup and import format](https://github.com/medpar/pebble/blob/ac1b90fc08f923efe0d5f2d3621119f7835fea35/README.md#keys-and-the-handshake) · [Pebble’s retrieval and cleanup record](https://github.com/medpar/pebble/blob/ac1b90fc08f923efe0d5f2d3621119f7835fea35/docs/RESEARCH.md#live-device-key-retrieval-and-third-cleanup--2026-10-13)
2. Transfer the JSON locally and save it under **On My iPhone** in Files. Keep a protected copy for reinstall or reconfiguration. Keep the file out of the repository, iCloud Drive and diagnostic exports.
3. In **AirHaptics → Settings**, tap **Discover Nearby Fitbit Air**, grant Bluetooth permission and select your band. Tap **Import Device Keys** and choose the JSON. The importer reads the file into the device-only Keychain and leaves the original file under your control. Remove the temporary transfer copy when you have verified the connection.
4. Tap **Check Connection**, then **Home → Test Vibration**. If the band intensity is **Off**, change it using Google Health or explicitly opt into the temporary override in AirHaptics.

## Configure battery automations

Create each automation in **Shortcuts → Automation → + → Battery Level**. Select **Run Immediately**. AirHaptics provides the actions. iOS provides no supported third-party API to install your personal automations. The Open Shortcuts button uses Apple’s documented URL. [Open Shortcuts from another app](https://support.apple.com/guide/shortcuts/apda283236d7/ios)

| Alert | Battery Level trigger | Actions after the trigger |
| --- | --- | --- |
| Low Battery Alert | **Equals 25%** | Add **Get Battery State**, select **Is Connected to Charger**, then add **If**. Run **Low Battery Alert** in **Otherwise**, when the phone is unplugged. |
| Charging Complete Alert | **Equals 85%** | Add **Get Battery State**, select **Is Charging**, then add **If**. Run **Charging Complete Alert** when the result is true. |

The charging-state checks run when Shortcuts executes the automation. Try a nearby temporary threshold with the phone locked first. If the battery-state action is unavailable or unreliable in that state, set a directional trigger. **Falls Below 25%** requires a reading under 25%, commonly 24% on a one-point change. **Rises Above 85%** requires a reading over 85%, commonly 86%. For directional crossing into 25% or 85% in whole percentages, **Falls Below 26%** and **Rises Above 84%** are alternatives. That crossing can overshoot the intended value if iOS reports a larger jump. If your iOS version shows **Allow Running When Locked** for a called shortcut, enable it there. [Battery Level trigger semantics](https://support.apple.com/guide/shortcuts/setting-triggers-apde31e9638b/ios) · [Get Battery State](https://support.apple.com/en-us/101583) · [Apple automation settings](https://support.apple.com/guide/shortcuts/add-automations-apdfbdbd7123/ios)

AirHaptics’ Automations screen stores your preferred thresholds for its guide. Edit the actual triggers separately in Shortcuts. Pattern changes in AirHaptics apply the next time the matching alert action runs.

### Actions in Shortcuts

| Action | Output |
| --- | --- |
| **Vibrate Fitbit Air** | Boolean. Choose a pattern, enter Custom pulse count and gap, or supply a saved pattern name. Leaving all pattern inputs blank uses the app default. An optional label appears only in the phone fallback. |
| **Low Battery Alert** | Boolean. Uses your low-battery pattern, initially Triple. |
| **Charging Complete Alert** | Boolean. Uses your charging-complete pattern, initially Double. |
| **Get Fitbit Battery Level** | Integer 0–100. A failed read surfaces a Shortcut error. |
| **Check Fitbit Connection** | Text. Reports current Bluetooth status and authenticated reachability or a setup failure. |
| **Test Fitbit Vibration** | Boolean. Requests one pulse. |

A successful vibration result means the band accepted the settings writes and returned the original intensity on read-back. The firmware supplies no independent motor feedback. Enable **Phone notification on unconfirmed vibration**, then grant notifications in Settings. You can override the fallback per generic action. If iOS never runs the action, AirHaptics cannot send a fallback.

Use **Vibrate Fitbit Air** in Message, Email, Charger, Focus, location, or time personal automations that your iOS version supports. For calendar or medication alerts, use a scheduled Shortcut or a workflow you control, such as one that checks calendar events and calls the action. AirHaptics has no access to other apps’ notification streams. [Available automation triggers](https://support.apple.com/guide/shortcuts/add-automations-apdfbdbd7123/ios)

## Background execution

| iPhone or app state | Expected behavior |
| --- | --- |
| Foreground | Connects on demand. Use this to verify keys and hardware before testing automations. |
| Background and running | CoreBluetooth can deliver delegate events under `bluetooth-central`. A short UIKit background task can extend the active operation within the time iOS grants. |
| Suspended | Shortcuts can request background execution. CoreBluetooth restoration handles eligible pending events. Delivery depends on whether iOS resumes or starts the app and gives it time. |
| Locked after first unlock | The intent permits locked execution and the Keychain keys can be read. The automation and each preceding Shortcut action must also be allowed to run locked. |
| Terminated by iOS | iOS can relaunch the app for eligible Bluetooth restoration events. AirHaptics closes recovered links and uses the recovery journal on the next authenticated request. Cold Shortcuts launch needs device testing. |
| Force-quit | Bluetooth restoration generally cannot relaunch an app force-quit by the user. Reopen AirHaptics before relying on it. |
| Restarted, before first unlock | Keychain keys are unavailable. Unlock once before using the automation. |

The app connects, authenticates, performs the requested operation, verifies restoration when applicable, and disconnects. It does not keep a permanent session or play background audio. [CoreBluetooth background processing](https://developer.apple.com/library/archive/documentation/NetworkingInternetWeb/Conceptual/CoreBluetooth_concepts/CoreBluetoothBackgroundProcessingForIOSApps/PerformingTasksWhileYourAppIsInTheBackground.html) · [Bluetooth restoration eligibility](https://developer.apple.com/documentation/technotes/tn3115-bluetooth-state-restoration-app-relaunch-rules) · [Intent authentication policy](https://developer.apple.com/documentation/appintents/appintent/authenticationpolicy)

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| Bluetooth off or denied | Turn Bluetooth on and allow AirHaptics under iPhone Settings → Privacy & Security → Bluetooth. |
| Fitbit missing or out of range | Bring the band close, then rediscover. Leave its official pairing in place. |
| Authentication fails or connection times out | Confirm the imported keys belong to that band, unlock once after reboot and allow Google Health to finish syncing. The app cannot reliably distinguish a competing secure session from other handshake failures. |
| Read or write unconfirmed | Check **Activity** for timing and the failing stage. You can allow a single retry for eligible connection failures in Settings. Vibration writes are never replayed automatically. |
| Recovery pending or setting conflict | Run **Check Connection**. It reads the current intensity before deciding whether to restore. If another setting conflicts, manually restore your original intensity in Google Health and check again. Device removal is blocked while the recovery journal remains. |
| Shortcuts can’t find an action | Launch AirHaptics on the phone once, then search for AirHaptics under Shortcuts actions. Check that the provisioning profile is still valid. |
| Works unlocked only | Test a direct AirHaptics action without extra steps, then test the full automation with the phone locked. Enable the phone fallback and compare Activity entries. A missing entry can mean iOS never delivered the intent or stopped it before logging. |

## Tests, design and licenses

Run `./scripts/check-offline.sh` on a Mac after preparing the dependencies. See [architecture and upstream audit](docs/ARCHITECTURE.md) and the [device acceptance procedure and observed results](docs/DEVICE-ACCEPTANCE.md).

[Pebble MIT license](LICENSE) · [Golden Gate and Mbed TLS notices](Native/THIRD_PARTY.md)
