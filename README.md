# RemoteFlow

[简体中文](README.zh-CN.md) | [Releases](https://github.com/JosssphZhou/RemoteFlow/releases)

Use a third-generation Siri Remote as a programmable Mac controller. Turn the ring to scroll, open a radial app launcher, or assign different actions in each app.

## Trying the beta

Target hardware is an Apple silicon Mac running macOS 13 or later and the USB-C Siri Remote (A2854). The app uses private macOS frameworks. Compatibility can change with macOS updates. Hardware verification is pending.

1. Quit HyperVibe or any other remote controller. Pair the remote in System Settings → Bluetooth. Hold Back and Volume Up together near your Mac to enter pairing mode.
2. Build from source below, or download the RemoteFlow app archive when a beta is listed under Releases. Move RemoteFlow.app to Applications. This is a menu bar app.
3. Allow Accessibility for keyboard and pointer actions and Input Monitoring for remote input. Relaunch if prompted.
4. Choose the recommended layout, start without custom bindings, or copy your existing HyperVibe profile. The original file is untouched. Only import profiles you trust. They can execute Shell and AppleScript commands.
5. In Controls, choose a profile and click a button on the remote, or turn on Learn buttons and press the physical key. Pick an action on the right. Press Return to save a text field. Changes apply immediately.

## Recommended layout

| Control | Action |
| --- | --- |
| TV | Open or close the wheel |
| Touch ring, then center | Select and open an app |
| Back | Delete, hold to repeat. Cancels an open wheel |
| Play/Pause | Return |
| Volume up / down | Undo / redo |
| Power | Minimize the active window |
| Siri | Hold Fn for dictation using your Mac microphone |

Choose Wheel to arrange apps, shortcuts and websites. Edit the Codex item if its installation path differs. For a key sequence enter comma-separated shortcuts such as `cmd+c, cmd+v`. For a macOS Shortcut enter its exact name. Use Add to choose an app and create a profile that inherits Global. An empty profile keeps native behavior.

Automatic Return after Typeless dictation is off by default. Turning it on can submit text without another confirmation. It currently recognizes the Chinese Codex composer. The app temporarily suspends the macOS remote control service to avoid opening Music and restores it on normal exit.

## Build

Use Xcode with the macOS SDK. From a clean checkout run

```sh
cd app
./build.sh
HYPERVIBE_VERSION=0.1.0 HYPERVIBE_SIGN_MODE=adhoc ./create_app_bundle.sh
open RemoteFlow.app
```

Local builds use ad hoc signing. Configuration lives at `~/.config/remoteflow/config.jsonc`. The sample is [wheel.jsonc](examples/wheel.jsonc). The [historical upstream guide](UPSTREAM.md) describes other profiles, drivers and installers. Those installers are not for RemoteFlow.

## Credits

Based on [codex-siri-remote](https://github.com/luobosibing2/codex-siri-remote) and [SiriRemoteForge](https://github.com/HOLODATA-COM/SiriRemoteForge). See [NOTICE](NOTICE) and [GPL-3.0-or-later](LICENSE).
