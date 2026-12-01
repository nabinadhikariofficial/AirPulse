# Device acceptance

## Observed results

| Check | Result |
| --- | --- |
| Original Pebble source | Cloned at `ac1b90fc08f923efe0d5f2d3621119f7835fea35`. Prepared the hash-checked native dependencies. |
| Original Pebble offline suite | Passed the encrypted synthetic native transport, parser, fitness and persistence executables and 29 Python tests. |
| Original Pebble iOS simulator build | Passed with Xcode 27.2 after full Xcode and the iOS SDK were installed. Xcode reported the same training-artifact archive error as the AirHaptics simulator build. |
| AirHaptics offline suite | Passed the pattern, intent-input, key abstraction, diagnostic, restoration, recovery, cancellation, serialization, timeout and retry checks. The retained Pebble suites also passed. |
| AirHaptics simulator build | Passed with Xcode 27.2. The bundle contains extracted App Intents metadata. Xcode reported a simulator training-artifact archive error during the successful build. No simulator runtime was installed for a launch test. |
| AirHaptics iPhone build | Unsigned arm64 build passed with Xcode 27.2 and produced App Intents metadata. Signing and installation remain pending. |
| Supplemental Swift compiler check | Compiled the source to Swift intermediate code against the local Catalyst SDK, using the equivalent SwiftUI state property wrapper in temporary copies because the Command Line Tools lack its macro plugin. |
| Physical Fitbit, native Shortcuts or iPhone lock screen | Pending. No iPhone or Fitbit was used for physical verification in this session. There are no physical latency measurements. |

## Procedure

Install the original Pebble build on your iPhone first if you want to compare it with AirHaptics. Follow the original install guide. Import your own keys, verify an authenticated read, test manual vibration, run **Buzz Band** from Shortcuts, then run it from a time or Battery Level automation while locked. Leave **Keep Pebble running** disabled for the first comparison. Record whether Shortcuts delivered the intent, whether the band vibrated and whether Pebble restored its setting. [Pebble build and setup](https://github.com/medpar/pebble/blob/ac1b90fc08f923efe0d5f2d3621119f7835fea35/README.md#build)

Use a signed AirHaptics build for the cases below. Record the iPhone and iOS version, band firmware, original intensity, fallback permission and whether the debugger is detached. Time from the request until Activity confirms completion. For automatic runs, record the visible trigger time when possible and the first observed pulse. **Total latency** in Activity measures from intent receipt through the operation. It excludes any time iOS waits before launching the intent.

| Case | Expected or what to record |
| --- | --- |
| 1. Manual foreground | Check Connection, refresh battery, then test each preset. Confirm detected pulse groups and original intensity. |
| 2. Shortcuts foreground | Find all six actions. Confirm custom argument handling, true or false results and integer battery output. |
| 3. Background | Move to another app and trigger an automation. Check if the screen stayed on the other app and whether the wrist alert arrived. |
| 4. Locked | Trigger a scheduled shortcut after locking. Verify a pulse and restored intensity after unlocking. |
| 5. Extended suspension | Disconnect the debugger, leave the phone idle for at least 30 minutes, and repeat case 4. |
| 6. Temporary battery boundary | Use an Equals trigger near current charge. Verify both the trigger and the charging-state condition with a locked phone. |
| 7. Final battery boundaries | Discharge unplugged through 25%, then charge through 85% from below. Check three and two pulses respectively and verify no opposite-direction alert. |
| 8. Consecutive requests | Run two overlapping Shortcuts and repeat several times. Check that sessions serialize or report busy. Confirm the original intensity each time. |
| 9. Bluetooth disabled and re-enabled | Turn Bluetooth off in Settings, request a vibration and verify the error or fallback. Turn Bluetooth back on and retest. |
| 10. Google Health sync | Start official sync around the vibration request. Record any busy outcome, then confirm both apps can connect after it ends. |
| 11. Restoration | Start from Low, High and Off. Confirm Off is respected by default and restored after explicit override. Interrupt a multi-pulse pattern and check recovery with **Check Connection**. |
| 12. Restart | Observe behavior before first unlock if an existing automation fires. Unlock once, lock again, and repeat the automated test. |
| 13. Force-quit | Swipe away AirHaptics and record the next automatic run. Reopen it and repeat. |
| 14. Offline | Disable Wi-Fi and cellular data while keeping Bluetooth on. Run a saved Shortcut and check the band response. |
| 15. Expiration or out of range | Move the band away or deny Bluetooth, and confirm an enabled fallback says the vibration was unconfirmed. |
| 16. Threshold settings | Change the preferred threshold in AirHaptics and verify the Shortcuts trigger still uses its own threshold until edited there. |

Record several runs per device state. Include attempt time, trigger type and boundary, actual charger state, wrist pulses, restore result, fallback result, and the trace latency from Activity. Differences between the first physical pulse and the final verified restore are expected. Retain only a sanitized diagnostics export.
