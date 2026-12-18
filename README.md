# Hypno Spiral

A spinning black-and-white spiral for Meta Quest.

> **Warning:** large, moving, high-contrast patterns can cause dizziness or nausea, and can trigger seizures in people who are photosensitive. Do not use it if you have epilepsy or a history of seizures. Stop if you feel unwell.

- Two styles: **drone**, a wide "bow-tie" spiral that wobbles, and **classic**, a round one
- A curved screen in front of you, or **full view** all around you
- A black background, or **your real room** showing through the gaps (passthrough)
- Low, Medium or High ring density, with a steady centre as the outer bands wobble
- In-headset settings with speed, direction, brightness and a sleep timer
- Gentle fade-in, and your settings are remembered

## Screenshots

The top row shows the curved screen you see on first launch. The bottom row shows full view, with the colours inverted in the Classic example. These screenshots come from the app’s Godot desktop preview.

| Drone | Classic |
|:---:|:---:|
| ![Wide bow-tie spiral fading at the edges of the curved screen](media/screenshots/drone-curved.png) | ![Round white spiral on a black curved screen](media/screenshots/classic-curved.png) |
| ![White Drone bands extending beyond the frame in full view](media/screenshots/drone-full.png) | ![Black Classic spiral on white in full view](media/screenshots/classic-full-inverted.png) |

<details>
<summary>Watch the Drone spiral in motion (looping GIF)</summary>

![The outer bands wobble as the Drone spiral turns around a steady centre](media/hypno-spiral.gif)

</details>

## Install on a Quest

1. Download the `.apk` from [Releases](../../releases).
2. Turn on [Developer Mode](https://developers.meta.com/vr/documentation/native/android/mobile-device-setup/) for your headset and connect it by USB.
3. Install the APK with [SideQuest](https://sidequestvr.com/), Meta Quest Developer Hub, or `adb install <file>.apk`.
4. On the headset, open **Library → Unknown Sources → Hypno Spiral**.

If a copy signed with a different key is already installed, uninstall it first.

## Controls

| Controller | Action |
|---|---|
| Menu button (left), or click the left stick | Settings |
| Trigger | Pause / resume, or choose in settings |
| Grip | Recenter where you're looking (works lying down) |
| Thumbstick | Faster / slower, or browse settings |
| A | Style: drone ↔ classic |
| B | Invert colours, or close settings |
| X | Cycle Drone wobble through Off, Gentle, Normal and Strong |
| Y | Reverse direction |
| Right stick click | Curved screen ↔ full view |
| Left stick click, hold 1 s | Exit |

The first launch shows the warning and waits for the trigger. New installs start on the curved screen, which is much less intense than full view.

### Settings

![Settings open over the dimmed Drone spiral in full view](media/screenshots/settings-full.png)

[View a close-up of the settings panel](media/settings.png)

Move the stick up or down to highlight a row and left or right to change it. The trigger follows the highlighted row until you move the pointer again. In Classic, the menu skips Wobble and remembers the level you chose for Drone.

On a black background, the spiral dims while you browse. With **Background → Your room**, the stripes keep their selected opacity and have a contrasting outline. Try **Stripe opacity → 100%** for the clearest view. Press **B** with Settings closed to swap the stripe and outline colours. The app remembers room opacity separately from brightness.

**1.00×** is one turn every five seconds. **Inward** draws the bands toward the centre and **Outward** sends them toward the edges. To restore the original settings and clear the sleep timer, choose **Reset** and then **Confirm reset**. Moving to another row cancels the reset.

## In the browser (no install)

`www/` holds a WebXR version with the same features for Meta Quest Browser.

Run `python serve.py`, open the printed `https://` address on the headset (same Wi-Fi), accept the self-signed certificate warning, then tap **Enter VR** or **Enter in your room**. The script needs OpenSSL, which comes with Git for Windows.

Putting `www/` on any HTTPS static host removes the certificate warning and lets Quest Browser install it as an app that works offline. In the browser, click the left stick for settings.

## Build the app

You need Godot 4.8 with its export templates, JDK 17 and the Android SDK.

1. Download `godotopenxrvendorsaddon.zip` from [Godot OpenXR Vendors 5.2.1](https://github.com/GodotVR/godot_openxr_vendors/releases/tag/5.2.1-stable) and copy its `asset/addons` folder into `godot/`.
2. Open `godot/project.godot` and choose **Project → Install Android Build Template**.
3. Point Godot at your signing key with `GODOT_ANDROID_KEYSTORE_RELEASE_PATH`, `..._USER` and `..._PASSWORD`.
4. Export:

```sh
godot --headless --path godot --export-release "Meta Quest" build/hypno-spiral.apk
```

## Development

Both versions can be tried without a headset: run the Godot project on a PC (Tab opens settings), or open the web version with `?view=screen`. Press **N** to cycle ring density, **W** to change Drone wobble and **D** to switch styles.

```sh
godot --headless --path godot --script res://tests/selftest.gd   # Quest app logic
python tools/test_web.py                                         # web version, in headless Edge or Chrome
pip install pillow && python tools/make_gif.py                   # regenerate the GIF
```

## Privacy

The app collects nothing. See the [privacy policy](PRIVACY.md).

## License

[MIT](LICENSE). Fonts and other third-party software keep their own licenses: see [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).
