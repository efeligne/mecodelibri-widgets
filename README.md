# Mecodelibri Widgets

Widgets is a macOS menu bar app that displays system readings, a clock, playback information, and the weather directly on the desktop. Its windows sit below regular app windows, and it can play a local video as wallpaper behind the widgets.

## What’s on the desktop

| Position | Widget |
| --- | --- |
| Top left | CPU, memory, disk usage, and battery |
| Top center | Date, day of the week, and clock |
| Top right | Output volume, display brightness, Wi-Fi signal, and progress through the local day |
| Bottom left | Now Playing, with an animated playback indicator |
| Bottom right | Current temperature and weather conditions |

## Build and run

The current target requires **macOS 27.2 or later** and **Xcode 27.2 or later**. No third-party packages or command-line utilities are required.

Open `widgets.xcodeproj` and run the `widgets` scheme in Xcode. To build and open a local Release build from the repository root:

```sh
make build-release
open "build/Build/Products/Release/Mecodelibri Widgets.app"
```

## Menu bar controls

- **Contrast** selects dark, light, or adaptive foreground colors. Adaptive contrast can sample the app’s own video directly. To sample other desktop backgrounds, grant **Allow Screen Recording…** in the menu. The refresh interval and power-saving rules for adaptive contrast are configurable.
- **Liquid Glass Background** gives the widgets a system glass background and foreground colors.
- **Weather Location…** accepts a city or place. The app requests weather from [wttr.in](https://wttr.in/) every 15 minutes. A small clock badge marks a cached reading while the app waits for fresh data.
- **Choose Video…** imports a local video and plays it on the primary display in a muted loop. The app remembers the imported file and whether the video wallpaper was enabled. **Video Wallpaper Power** controls pauses on battery power and in Low Power Mode. **Match Menu Bar to Video** temporarily uses a still frame as the desktop picture so macOS can use its colors for the menu bar.
- **Launch at Login**, **Hide Dock Icon**, and **Quit Mecodelibri Widgets** control how the app runs.

Now Playing reads metadata through the macOS scripting host and the private MediaRemote framework. It depends on what the current player publishes and may be affected by macOS updates.

## License

Widgets is available under the [MIT License](LICENSE).
