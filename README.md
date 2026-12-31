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
2. Allow Bluetooth access, then connect your device in **System Settings → Bluetooth**. Use its original Bluetooth name so Heady can identify it.
3. Pick a device in **Devices**. A setting appears once the device reports it. If settings are missing, close any other companion app holding the connection and click Refresh.
4. To explore without a device, choose **Try a preview**. The readings are simulated. Click **Exit** to return to live mode.

The menu bar shows the lower bud charge or the headset battery. A dash means a reading is unavailable. Opening the charging case can make a new reading available. The options menu also offers launch at login and a battery percentage toggle.

## Updates

Choose **More options (…) → Check for Updates…**. Heady contacts GitHub for the latest stable version and shows the release notes and download size. Choose **Later** to close the window, or **Download DMG…** to pick a destination. Heady verifies the installer, its SHA-256 checksum and both SSH signatures before saving the file.

Updates are manual. Heady never checks in the background or installs an update for you. Quit Heady, open the downloaded disk image, drag Heady onto Applications and choose **Replace**. Your preferences stay in place. To remove them, see [Uninstall Heady](UNINSTALL.md).

Only the update actions use the network. The requests go to GitHub and its release download service. Heady sends no headphone identifiers, battery data or audio.

## Compatibility

These are protocol-based profiles. The first release has been checked with automated tests and recorded packets. Live device behavior still needs verification on each model and firmware.

| Device | Hardware controls | Battery |
| --- | --- | --- |
| Samsung Galaxy Buds Core, FE and Buds2 family | ANC, ambient, off, EQ presets and touch lock | Left, right and case |
| Galaxy Buds3 and Buds4 families | Model-specific noise modes, presets and gesture settings. Standard Buds3 has no ambient mode. Buds4 controls depend on its reported gesture layout. | Left, right and case |
| CMF Headphone Pro | ANC, ambient, off, EQ presets, assignable shortcut button and low latency when reported | Headphones |
| Nothing Headphone (1) and (1) Pro | Noise modes, EQ presets, shortcut button and low latency when reported. The Pro’s physical Flat EQ switch takes priority. | Headphones |
| Nothing Ear and CMF Buds families | Model-dependent noise modes and EQ presets. Some CMF models expose assignable touch gestures. | Left, right and case when reported |
| Noise ALT Buds, Master Buds, Master Buds Open and generic Bluetooth audio | Mac equalizer only. Use the manufacturer's controls for hardware ANC, onboard EQ and touch settings where available. | macOS or Fast Pair readings when exposed, sometimes only a combined level |

The shortcut switch on over-ear models changes the assignable button. The volume roller and other physical controls remain usable. For compatible CMF and Nothing models, Heady saves the current assignments locally before disabling them. Restore them from the same Mac. Samsung Buds Core uses a master touch switch. Headphone settings may persist after you quit.

## Mac equalizer

Select your headphones as the default Mac output, open **Mac equalizer**, and enable the switch. The five bands run locally in a private Core Audio tap. System Audio Recording permission is needed only for this feature. Heady saves the gain settings per device and stores no audio. EQ stops on output or format changes. It requires stereo playback and may be unavailable during headset calls. Quit Heady to release the tap.

## Build and check

Use Apple’s Swift command-line tools with a macOS 14.4 or newer SDK and Swift 5.10 or later. The app has no third-party package dependencies.

```sh
swift run Checks
./build.sh
open dist/Heady.app
```

To package an installer, run `./build.sh --dmg`, then `scripts/verify-dmg.sh dist/Heady.dmg`. Packaging needs Python 3.10 or later. Set `PYTHON=python3.13` if needed. The first run installs pinned build tools from PyPI in `.build/dmg-tools`. Python is only used to create the disk image.

The checks exercise Bluetooth frames, device controls, missing battery values, stereo filter response, update versions and installer metadata. Set `GALAXY_FIXTURES` to a local GalaxyBudsClient `GalaxyBudsClient.Tests/TestData/ExtendedStatusUpdate` folder to additionally decode recorded packets. The optional fixtures are not bundled.

Set `HEADY_TEST_ASSET` to a local signed disk image alongside the other three release files to test signature checks and rejection of altered files. Set `HEADY_LIVE_ASSET` to that image to also download the latest public release and compare it byte for byte with the local file.

## Contributing

Fork the repository, work on a branch, run the checks and open a pull request against `main`. Include your device model and firmware for compatibility changes. Omit Bluetooth addresses, serial numbers and private device data. The owner reviews contributions and publishes [signed releases](docs/Signing.md).

## Protocol references

- [Budsy](https://github.com/vedatkilic/budsy/tree/c2b4ebb50638daa320a05261831a57be6744d37e) informed Samsung SPP framing and macOS transport. Its [MIT notice](Resources/Budsy-LICENSE.txt) is included in the app.
- [GalaxyBudsClient](https://github.com/timschneeb/GalaxyBudsClient/tree/b5906c4f0346f74a0c8ba65056c89c5225ae1d62) provided model layout references and external test fixtures.
- [Ear (web)](https://github.com/radiance-project/ear-web/tree/108c85457722f10475873f84425964cc0414bd1f) provided protocol references for Nothing and CMF.
- [Google Fast Pair device information](https://developers.google.com/nearby/fast-pair/specifications/extensions/deviceinformation) describes standard battery events.
- [Apple Core Audio taps](https://developer.apple.com/documentation/CoreAudio/capturing-system-audio-with-core-audio-taps) describes the audio interface used by Mac EQ.

Heady is an unofficial project. Product names belong to their respective owners.
