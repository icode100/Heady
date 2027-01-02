# Heady

A small macOS menu bar companion for Bluetooth headphones and earbuds. Click the headphones icon to check charge, switch listening modes, select a device EQ preset or adjust a five-band Mac equalizer.

[Download the latest DMG](https://github.com/icode100/Heady/releases/latest) · [Verify the download](docs/Signing.md) · [Uninstall and clear settings](UNINSTALL.md) · [Report a device issue](https://github.com/icode100/Heady/issues)

<p>
  <img src="docs/galaxy.png" width="325" alt="Galaxy Buds Core preview with left, right and case battery levels, noise modes, six EQ presets and the touch switch">
  <img src="docs/cmf.png" width="325" alt="CMF Headphone Pro preview with headphone charge, sound modes, EQ presets and a shortcut switch">
</p>

## Get started

The packaged app targets Apple silicon on macOS 14.4 or later. Releases carry an SSH signature. This build uses an ad-hoc macOS signature and has no Apple notarization, so Gatekeeper may block downloaded copies. You can also build from source.

1. Download the **.dmg** from Releases, open it, then drag **Heady** onto **Applications**. Eject the disk image and open Heady from Applications. Look for the headphones in the menu bar. Heady has no Dock icon.
2. Allow Bluetooth access, then connect your device in **System Settings → Bluetooth**. Heady recognizes personalized names such as “Alex’s Buds Core” and “Alex’s Nord Buds 3 Pro”.
3. Pick a device in **Devices**. If the name no longer contains the model, use **Devices → Device Model** to select it for this pair. Choose **Automatic** to forget that choice. If settings are missing, close other companion apps holding the connection and click Refresh.
4. To explore without a device, choose **Try a preview**. The readings are simulated. Click **Exit** to return to live mode.

The menu bar shows the lower bud charge or the headset battery. A dash means a reading is unavailable. Opening the charging case can make a new reading available. The options menu also offers launch at login and a battery percentage toggle.

## Updates

Choose **More options (…) → Check for Updates…**. Heady starts [Sparkle 2](https://sparkle-project.org/) only when you ask. If a newer build is available, the window shows its signed release notes. Close the window to keep your current version. Checking and closing leave the app untouched.

Choose **Install Update** to download the signed disk image into a temporary cache. Sparkle verifies it before extraction. Choose **Install and Relaunch** to replace the app in place and reopen it. Settings stay in place. Restarting stops Mac EQ.

**Upgrading from v0 through v0.0.2 build 6** requires one manual installation to switch to Sparkle. Download the [DMG](https://github.com/icode100/Heady/releases/latest) for v0.0.2 build 7 or later, quit Heady and drag the new copy into Applications. Choose **Replace**. Earlier updaters cannot read the Sparkle feed.

Update requests use GitHub Releases. Heady sends no headphone identifiers, battery data or audio. System profiling and automatic checks and downloads are off. Heady requires a signed feed, up to 16 KiB of embedded plain-text notes and a signed Heady disk image of at most 64 MiB. It requests cancellation when Sparkle reports a transfer exceeding the signed size. Sparkle handles redirects and fetching the feed. The release script limits the feed to 1 MiB before publication. The old client's per-redirect filtering and streaming feed limit no longer apply.

## Compatibility

Heady recognizes personalized Galaxy Buds names and supports OnePlus and Nord Buds profiles. Tests cover recorded Samsung packets, simulated device replies and name variants. Hardware features vary by model and firmware. Some OnePlus profiles still need confirmation on physical devices.

| Device | Hardware controls | Battery |
| --- | --- | --- |
| Samsung Galaxy Buds Core, FE and Buds2 family | ANC, ambient, off, EQ presets and touch lock | Left, right and case |
| Galaxy Buds3 and Buds4 families | Model-specific noise modes, presets and gesture settings. Standard Buds3 has no ambient mode. Buds4 controls depend on its reported gesture layout. | Left, right and case |
| OnePlus Buds 3 and 4, Buds Pro 3 and 4 | Off, ANC, Ambient, device EQ and media taps when available. Buds 4 and Pro 4 also expose Adaptive. | Left, right and case when reported |
| OnePlus Nord Buds 2, 3, 3 Pro, 4 and 4 Pro | Off, ANC, Ambient, model-specific EQ and media taps when available | Left, right and case when reported |
| OnePlus Nord Buds 2r and 3r | EQ and supported media taps. These profiles have no ANC or ambient switch. | Left, right and case when reported |
| CMF Headphone Pro | ANC, ambient, off, EQ presets, assignable shortcut button and low latency when reported | Headphones |
| Nothing Headphone (1) and (1) Pro | Noise modes, EQ presets, shortcut button and low latency when reported. The Pro’s physical Flat EQ switch takes priority. | Headphones |
| Nothing Ear and CMF Buds families | Model-dependent noise modes and EQ presets. Some CMF models expose assignable touch gestures. | Left, right and case when reported |
| Noise ALT Buds, Master Buds, Master Buds Open and generic Bluetooth audio | Mac equalizer only. Use the manufacturer's controls for hardware ANC, onboard EQ and touch settings where available. | macOS or Fast Pair readings when exposed, sometimes only a combined level |

The shortcut switch on over-ear models changes the assignable button. The volume roller and other physical controls remain usable. For compatible CMF and Nothing models, Heady saves the current assignments locally before disabling them. Restore them from the same Mac. Samsung Buds Core uses a master touch switch. Headphone settings may persist after you quit.

### If a device only shows a battery

- **Samsung** · Look for **Noise control**, **Device EQ** and **Touch controls**. A missing reading stays unselected. If the controls stay unavailable, put both earbuds in, disconnect the phone companion and click Refresh. Heady asks macOS to rediscover the control service. The touch switch waits for the current gesture settings so it can preserve individual preferences.
- **OnePlus** · Heady checks the HeyMelody control service, model and supported commands. Some Nord 2r and 3r software omits the model ID. Use the correct device model if you renamed those buds. Unrecognized products keep battery readings and Mac EQ. **Tap controls** saves and toggles single, double and triple media taps where available. Long presses, swipes and call actions stay as configured. Restore saved taps from the same Mac before clearing preferences.

## Mac equalizer

Select your headphones as the default Mac output, open **Mac equalizer**, and enable the switch. The five bands run locally in a private Core Audio tap. System Audio Recording permission is needed only for this feature. Heady saves the gain settings per device and stores no audio. EQ stops on output or format changes. It requires stereo playback and may be unavailable during headset calls. Quit Heady to release the tap.

### Bluetooth connection safety

If the normal OnePlus control connection is unavailable, Heady may ask you to **Confirm this pair**. Disconnect other pairs with the same name before confirming. Heady remembers the control connection on this Mac. If its identifier changes, verify which pair is connected, choose **Devices → Forget OnePlus Link** and confirm the new link. This leaves saved tap assignments intact.

If the device sends more messages than Heady can process, Heady pauses controls and clears pending commands. Choose **Refresh** and check the current settings before retrying a change.

## Build and check

Use Apple’s Swift command-line tools with a macOS 14.4 or newer SDK and Swift 5.10 or later. Swift Package Manager fetches the pinned Sparkle package from public GitHub on the first build. The build works without access to your GitHub credentials.

```sh
swift run --disable-keychain --disable-netrc Checks
./build.sh
open dist/Heady.app
```

To package an installer, run `./build.sh --dmg`, then `scripts/verify-dmg.sh dist/Heady.dmg`. Packaging needs Python 3.10 or later. Set `PYTHON=python3.13` if needed. The first run installs pinned build tools from PyPI in `.build/dmg-tools`. The installed app does not require Python.

The checks exercise Bluetooth frames, device controls, missing battery values, stereo filter response, update settings, release notes and download limits. Set `GALAXY_FIXTURES` to a local GalaxyBudsClient `GalaxyBudsClient.Tests/TestData/ExtendedStatusUpdate` folder to additionally decode recorded packets. The optional fixtures are not bundled.

After building, run `python3 scripts/tests/sparkle.py` in a logged-in macOS session. It opens temporary Heady Test windows, including intentional error alerts for altered and oversized downloads. It exercises the real Sparkle interface, verification, dismissal, download, replacement and relaunch. It uses a loopback server, a disposable signing key and a separate app identifier. It leaves the installed Heady app and release key alone. Use `--rebuild` to check two builds of the same version and `--preview` to save the notes window in `dist/UpdatePreview.png`.

## Contributing

Fork the repository, work on a branch, run the checks and open a pull request against `main`. Include your device model and firmware for compatibility changes. Omit Bluetooth addresses, serial numbers and private device data. The owner reviews contributions and publishes [signed releases](docs/Signing.md).

## Protocol references

- [Budsy](https://github.com/vedatkilic/budsy/tree/c2b4ebb50638daa320a05261831a57be6744d37e) informed Samsung SPP framing and macOS transport. Its [MIT notice](Resources/Budsy-LICENSE.txt) is included in the app.
- [GalaxyBudsClient](https://github.com/timschneeb/GalaxyBudsClient/tree/b5906c4f0346f74a0c8ba65056c89c5225ae1d62) provided model layout references and external test fixtures.
- [QuickBuds protocol notes](https://github.com/spizganed/QuickBuds/blob/55cf5122086af59b6edc53b8bb29be1e088d6a5e/docs/OPPO-PROTOCOL.md) and [model data](https://github.com/spizganed/QuickBuds/blob/55cf5122086af59b6edc53b8bb29be1e088d6a5e/app/src/main/assets/models.json) document the HeyMelody message format, product IDs and differences between generations.
- [BudsDeck](https://github.com/notacp/BudsDeck/tree/1f12e8ce0e3792e858ba5286a102b603b4e19fe1) informed the OnePlus control connection on macOS, including the GATT fallback. Its [MIT notice](Resources/BudsDeck-LICENSE.txt) is included.
- [Ear (web)](https://github.com/radiance-project/ear-web/tree/108c85457722f10475873f84425964cc0414bd1f) provided protocol references for Nothing and CMF.
- [Google Fast Pair device information](https://developers.google.com/nearby/fast-pair/specifications/extensions/deviceinformation) describes standard battery events.
- [Apple Core Audio taps](https://developer.apple.com/documentation/CoreAudio/capturing-system-audio-with-core-audio-taps) describes the audio interface used by Mac EQ.

## License

Heady is available under the [MIT License](LICENSE). The app bundle also includes the original [Budsy](Resources/Budsy-LICENSE.txt), [BudsDeck](Resources/BudsDeck-LICENSE.txt) and [Sparkle](https://github.com/sparkle-project/Sparkle/blob/2.11.2/LICENSE) notices.

Heady is an unofficial project. Product names belong to their respective owners.
