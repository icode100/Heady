# Remove Heady from your Mac

1. If you disabled a Nothing or CMF shortcut, gesture or OnePlus media tap, reconnect that device and turn the control back on in Heady first. Heady needs its saved assignments to restore the controls. Change any other on-device settings you want to keep, including Samsung touch controls, ANC and hardware EQ. Removing the app does not reset the headphones.
2. Click the headphones in the menu bar. In **More options (…)**, turn off **Open at login**, then choose **Quit Heady**. Quitting stops the Mac equalizer and releases the audio tap.
3. Move **Heady.app** from Applications to the Trash. Eject the Heady disk image and delete any downloaded DMGs, older ZIPs or signature files you no longer need.
4. To erase your settings, run the following command in Terminal after quitting. Skip it if you want to keep preferences for a reinstall.

```sh
defaults delete app.heady.Headphones
```

If macOS says the domain does not exist, there are no preferences to clear. Use **Finder → Go → Go to Folder** (Shift-Command-G) to inspect the paths below. The tilde means your home folder.

## What Heady stores in ~/Library

The installed app has one persistent preferences domain. macOS normally writes it to `~/Library/Preferences/app.heady.Headphones.plist`. The command above clears it through the preferences service.

| Key | Contents |
| --- | --- |
| `opened` | Whether the first-run panel has opened |
| `percent` | Whether the menu bar shows battery percentage |
| `preferred` | The Bluetooth identifier of the selected device |
| `model.<device ID>` | Optional model override for a renamed device. Choose Devices → Device Model → Automatic to remove it. |
| `gains.<device ID>` | Five Mac equalizer gain values per device |
| `gestures.<device ID>` | A backup of assigned controls on supported models while disabled |
| `onePlusLinks` | Confirmed OnePlus Bluetooth addresses and their control connection identifiers. Devices → Forget OnePlus Link removes the selected association. |
| `SULastCheckTime`, `SUHasLaunchedBefore` | Sparkle's last manual check time and launch state, when present |
| `SUSkippedVersion`, `SUSkippedMajorVersion`, `SUSkippedMajorSubreleaseVersion`, `SUUpdateGroupIdentifier` | Optional skipped versions and update group |
| `NSWindow Frame SUUpdateAlert2` | Size and position of the update window |

The same file can contain macOS window or save dialog settings. Device identifiers can contain Bluetooth addresses. Keep the file private.

Heady stores no audio recordings or custom logs. Sparkle's update helpers are bundled inside Heady.app. No separate background update service needs uninstalling. Wait for any update to finish and quit Heady before removing cached downloads. In-app updates leave Downloads alone. Delete manually downloaded installers separately.

If an update from v0.0.1 or v0.0.2 was interrupted, check for a hidden folder named `.Heady-update-<UUID>` beside the app. It may contain a previous copy. Confirm you have a working copy before deleting it. In Finder, press Command-Shift-Period to see hidden files.

## Optional macOS files

Depending on the macOS version and features used, the system may create some of the following. These paths can be absent. After quitting, you can move just the matching Heady items to the Trash if present.

| Location | Purpose |
| --- | --- |
| `~/Library/Preferences/ByHost/app.heady.Headphones.<UUID>.plist` | Host-specific preferences, if present |
| `~/Library/Caches/app.heady.Headphones/` | Network cache and Sparkle's temporary downloads, staging files and installer helpers under `org.sparkle-project.Sparkle/` |
| `~/Library/HTTPStorages/app.heady.Headphones/` and `~/Library/HTTPStorages/app.heady.Headphones.binarycookies` | System networking data, if present |
| `~/Library/Saved Application State/app.heady.Headphones.savedState/` | Saved window state |
| `~/Library/Logs/DiagnosticReports/Heady-*.ips` or `Heady-*.crash` | Crash reports, only after a crash |

macOS manages login items, pairing and privacy permissions in shared system databases. Leave those files alone. If needed, check **System Settings → General → Login Items** and turn off Heady in **Privacy & Security → Bluetooth** and **Screen & System Audio Recording**. You can keep your headphones paired with the Mac.
