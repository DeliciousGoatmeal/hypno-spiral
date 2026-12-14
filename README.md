# Hypno Spiral

A spinning black-and-white spiral for Meta Quest, the browser and the Linux desktop.

![The drone-style spiral turning](media/hypno-spiral.gif)

> **Warning:** large, moving, high-contrast patterns can cause dizziness or nausea, and can trigger seizures in people who are photosensitive. Stop if you feel unwell.

Two styles: **drone** (a wide "bow-tie" spiral that wobbles) and **classic** (a round one). One turn takes 5 seconds and loops seamlessly.

| Version | Folder | What it is |
|---|---|---|
| Quest app | `godot/` | Native OpenXR app (Godot 4.8), installed as an APK |
| Web | `www/` | WebXR page for Quest Browser; also runs in a desktop browser |
| Linux desktop | `desktop/` | The original GTK3 script and a KDE Plasma 6 wallpaper |

## Install on a Quest

1. Download the `.apk` from [Releases](../../releases).
2. Turn on [Developer Mode](https://developers.meta.com/vr/documentation/native/android/mobile-device-setup/) for your headset and connect it by USB.
3. Install the APK with [SideQuest](https://sidequestvr.com/), Meta Quest Developer Hub, or `adb install hypno-spiral-1.0.0.apk`.
4. On the headset, open **Library → Unknown Sources → Hypno Spiral**.

If a debug build is already installed, uninstall it first; the signing keys differ.

### Controls

| Controller | Action |
|---|---|
| Trigger | Pause / resume |
| Grip | Recenter where you're looking (works lying down) |
| Thumbstick up / down | Faster / slower |
| A | Style: drone ↔ classic |
| B | Invert colours |
| X | Wobble on / off |
| Y | Reverse direction |
| Right stick click | Full view ↔ curved screen |
| Left stick click, hold 1 s | Exit |

The app starts in **full view**, where the spiral fills your whole field of view. This is intense; click the right stick for the curved screen. Your settings are remembered.

## Web version

Run `python serve.py`, open the printed `https://` address in Meta Quest Browser on the same Wi-Fi, accept the self-signed certificate warning and tap **Enter VR**. The script needs OpenSSL, which comes with Git for Windows.

Putting `www/` on any HTTPS static host removes the certificate warning and lets Quest Browser install it as an app that works offline.

The web version differs slightly from the Quest app: it starts on the curved screen, and its immersive mode is centred in front of you only.

Keys: `D` style, `W` wobble, `Space` pause, `R` reverse, `I` invert, `M` screen ↔ immersive, `F` fullscreen, `H` hide panel, scroll or `+` / `-` speed. URL options: `?classic`, `?invert=0`, `?mode=immersive`, and `?view=screen` or `?view=immersive` to preview the VR layouts.

## Linux desktop

Needs Python 3, PyGObject and GTK 3:

```sh
./desktop/bin/hypno-spiral            # --invert, --classic
```

KDE Plasma 6 wallpaper:

```sh
kpackagetool6 --type Plasma/Wallpaper --install desktop/share/plasma/wallpapers/org.goat.hypnospiral
```

## Build the Quest app

You need Godot 4.8 with its export templates, JDK 17 and the Android SDK.

1. Download `godotopenxrvendorsaddon.zip` from [Godot OpenXR Vendors 5.2.1](https://github.com/GodotVR/godot_openxr_vendors/releases/tag/5.2.1-stable) and copy its `asset/addons` folder into `godot/`.
2. Open `godot/project.godot` and choose **Project → Install Android Build Template**.
3. Point Godot at your signing key with `GODOT_ANDROID_KEYSTORE_RELEASE_PATH`, `..._USER` and `..._PASSWORD`.
4. Export:

```sh
godot --headless --path godot --export-release "Meta Quest" build/hypno-spiral.apk
```

To regenerate the GIF: `pip install pillow && python tools/make_gif.py`.

## License

[MIT](LICENSE). The APK also contains third-party software under its own licenses: see [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).
