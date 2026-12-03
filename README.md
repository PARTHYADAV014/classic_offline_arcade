# Classic Offline Arcade

An all-in-one, lightweight **100% offline** casual & arcade game pack for Android.
Every game is rendered with **custom Canvas graphics** — no external game engines,
no ads, and no network calls at play time. All progress, levels, and high scores are
stored **locally on your device**.

- **Platform:** Android (Flutter)
- **Version:** 1.0.0
- **Games included:** 18
- **Offline:** Yes — the whole pack runs without any connection
- **Engine:** Pure Flutter `CustomPainter` / Canvas rendering

> On your phone's home screen the app appears as **2048 Classic**.

---

## Features

- 18 handcrafted games in one small install
- Custom Canvas visuals — no third-party game engine
- Local high-score and level tracking (no accounts, no sign-in)
- Clean, responsive controls tuned for phones and tablets
- No ads, no in-app purchases

---

## Included Games

### Puzzle & Logic
| Game | Description |
| --- | --- |
| **2048 Classic** | Swipe and merge numbered tiles to reach 2048. |
| **Block Blast** | Drop block shapes and clear full rows and columns. |
| **Water Sort** | Pour and sort colored liquid between tubes. |
| **Minesweeper** | Clear the field while avoiding the mines. |
| **Draw & Park** | Sketch a smooth path for every colored car to its matching spot. |
| **Ballz** | Aim a stream of balls to break the brick field. |

### Action Arcade
| Game | Description |
| --- | --- |
| **Knife Hit** | Throw and stick blades without hitting the previous ones. |
| **Fruit Slash** | Swipe to slice the flying fruit. |
| **Dunk Shot** | Flick the ball through the hoop. |
| **Archery Bullseye** | Pull, aim, and hit the gold center. |
| **Space Blaster** | Blast waves of meteors and enemy craft. |
| **Bubble Shooter** | Match three bubbles to pop the cluster. |
| **Color Switch** | Match the color and bounce upward. |

### Racing & Driving
| Game | Description |
| --- | --- |
| **Drift King** | Hold to drift through an endless zigzag road and grab coins. |
| **Police Chase Escape** | Outrun the cruisers and survive as long as you can. |
| **Hill Climb Drive** | Climb the hills and manage your fuel. |
| **Parking Master** | Steer into the bay across 15 handcrafted parking levels. |
| **Drag Shift Racer** | Nail the perfect shift in a 1v1 quarter-mile drag race. |

---

## Download

Grab the latest APK from the **Releases** page. The build is split per CPU
architecture, so pick the file that matches your device:

| APK | Best for |
| --- | --- |
| `app-arm64-v8a-release.apk` | **Modern Android phones** (recommended for most devices) |
| `app-armeabi-v7a-release.apk` | **Older, 32-bit Android phones** |
| `app-x86_64-release.apk` | **Emulators and x86 / x86_64 tablets** |

**How to install:** download the correct APK to your device, open it, and allow
"Install from unknown sources" if your device asks for it.

If you are unsure which to choose, install `app-arm64-v8a-release.apk` — it works on
almost every phone released in the last several years.

---

## Build From Source

### Requirements
- [Flutter](https://docs.flutter.dev/get-started/install) (stable channel)
- Android SDK with a supported build-tools / platform version
- Java 17 (bundled with recent Android Studio)

### Steps

```bash
# 1. Fetch dependencies
flutter pub get

# 2. Build split release APKs (one per CPU architecture)
flutter build apk --release --split-per-abi
```

The generated APKs are written to:

```
build/app/outputs/flutter-apk/
├── app-arm64-v8a-release.apk
├── app-armeabi-v7a-release.apk
└── app-x86_64-release.apk
```

Prefer a plain Gradle build instead? From the `android/` folder run:

```bash
./gradlew assembleRelease
```

---

## Project Structure

```
lib/
├── main.dart                 # App entry point
├── home_screen.dart          # Arcade hub and game grid
├── app_storage.dart          # Local persistence (SharedPreferences)
├── board_theme.dart          # Theme definitions
├── game_engine.dart          # 2048 core logic
├── game_board_screen.dart    # 2048 board screen
└── games/                    # One screen per game
```

---

## License

Released for personal use and learning. See the repository for details.
