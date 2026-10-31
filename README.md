<p align="center">
  <img src="docs/icon.png" width="128" height="128" alt="Volume Boost icon">
</p>

<h1 align="center">Volume Boost</h1>

<p align="center">
  Make your Mac louder than its maximum volume — only while the app is open.<br>
  <b>English</b> · <a href="README.ru.md">Русский</a>
</p>

Is a movie in your browser too quiet even at full volume? Volume Boost amplifies all of your Mac's sound up to 600% and can lift quiet dialogue. Close the window and the sound is back to normal, with nothing left behind in the system.

## Features

- **Boost from 100% to 600%** for all sound: browsers, players, any app.
- **Quick presets** 100 / 200 / 300 / 400% and keyboard shortcuts ⌘1–⌘4.
- **Even out loudness** — quiet speech gets louder, explosions get quieter. Great for movies.
- **Peak limiter** — the signal never goes past digital full scale, so there's less distortion.
- **Follows your output** — switches automatically when you plug in headphones or a speaker.
- **Remembers your settings** between launches.
- **English or Russian**, following your macOS language.
- **Only works while it's open.** Installs nothing into the system.
- **Free and open source** (MIT license).

## Requirements

- macOS 14.4 Sonoma or later.
- A Mac with Apple silicon (M1 or later) or an Intel processor.

## Installation

### Option 1. Download the app

1. Download `VolumeBoost-<version>.zip` from [Releases](../../releases/latest).
2. Unzip it and drag **Volume Boost** into your Applications folder.
3. Open the app. macOS will warn that it can't verify the developer, because the app isn't signed with a paid Apple developer certificate. Close the warning (don't click Move to Trash).
4. Open **System Settings → Privacy & Security**, scroll down to the Security section and click **Open Anyway**. The button appears for about an hour after you try to open the app. Enter your Mac login password.

You only need to do this once. If you're comfortable with Terminal, you can run this instead of steps 3–4:

```bash
xattr -dr com.apple.quarantine "/Applications/Volume Boost.app"
```

Prefer not to override macOS security? Build the app yourself (option 2). There's no warning then, and you know you're running exactly this code.

### Option 2. Build from source

No Xcode needed. A build usually takes less than a minute.

1. Click the green **Code → Download ZIP** button and unzip the archive (or use `git clone`).
2. Open Terminal, type `bash ` (with a trailing space), drag the `build.sh` file from the project folder into the window and press Return.
3. If macOS offers to install the developer tools (Command Line Tools), accept — they're free. When the installation finishes, repeat step 2.
4. The script builds the app, puts it into Applications and launches it.

## First launch

macOS asks for permission to **record system audio** — click Allow. Without it the app can't route sound through its amplifier. The sound is never recorded to disk or sent anywhere — see [SAFETY.md](SAFETY.md) for details.

If you denied it by accident: open **System Settings → Privacy & Security → Screen & System Audio Recording**, turn on Volume Boost and reopen the app.

## How to use

| In the window | What it does |
|---|---|
| Slider | Boost from 100% to 600% |
| 100–400% buttons | Quick presets, also ⌘1–⌘4 |
| Even out loudness | Quiet sounds louder, loud sounds quieter — for movies with quiet dialogue |
| Dot at the bottom | Green — running, with the output device name next to it. Red — error, with the error text |
| No sound? | Shows where to turn on the permission |

- The volume keys on your keyboard work as usual and set the final volume.
- Close the window (⌘W) or quit the app (⌘Q), and the sound returns to normal immediately.

> **Tip.** For movies, 200–300% with Even out loudness is usually enough. Dialogue is clearer, and the speakers work less hard than at 600%.

## Safety in brief

- **Speakers.** Signal peaks are no higher than those of an ordinary loud recording at full volume — the limiter makes sure of that. On Macs with Apple silicon, the speaker protection built into macOS works on top of it, and the app can't bypass it.
- **Hearing.** The main real risk is headphones. Lower the boost before you put them on.
- **System.** No drivers, no changes to your settings. Quit the app and everything is as it was.
- **Privacy.** Sound is processed in memory only — never recorded or sent anywhere. The app contains no networking code.

The full explanation, with sources, is in [SAFETY.md](SAFETY.md).

## How it works

```mermaid
flowchart LR
    A["Browsers, players<br/>and other apps"] --> B["Core Audio<br/>process tap"]
    B --> C["Volume Boost:<br/>gain → even out →<br/>peak limiter"]
    C --> D["Speakers<br/>or headphones"]
```

Volume Boost uses a standard macOS mechanism: Core Audio process taps (available since macOS 14.2). While the window is open, app audio goes through the amplifier instead of straight to the speakers. The tap is private — only Volume Boost can see it — and the app removes it when it quits. Technical details are in [CONTRIBUTING.md](CONTRIBUTING.md).

## FAQ

**There's no sound at all.**
Check the permission (see First launch), then quit and reopen the app.

**The dot at the bottom is red and shows an error.**
Quit and reopen the app. If the error keeps coming back, [open an issue](../../issues/new/choose) and include the error text.

**The sound is distorted.**
Lower the boost by one step. A lower boost together with Even out loudness often works better.

**I plugged in headphones and the sound dropped out for a second.**
That's the app switching to the new device. It's normal.

**The sound sometimes gets quieter for a moment after a loud scene.**
Most likely that's macOS speaker protection letting the speakers cool down. It's normal.

**The sound didn't come back after I closed the app.**
That shouldn't happen. Open Volume Boost and close it again. If that doesn't help, restart the macOS audio service with `sudo killall coreaudiod`, or restart your Mac.

**macOS asks for the permission again.**
The permission is tied to a specific build of the app. After an update or a rebuild, macOS may ask again.

**How do I change the app's language?**
The interface is in Russian if Russian is above English in your macOS language list, and in English otherwise. To choose a language just for Volume Boost, go to **System Settings → General → Language & Region**, find the Applications section and click **+**. Pick Volume Boost and a language, then reopen the app.

**Can I boost only the browser?**
Not yet — the whole Mac's sound is boosted.

**Why an app and not a browser extension?**
Self-built Safari extensions are removed when Safari quits, while an app works with any browser and player.

## Uninstall

1. Quit Volume Boost and drag it from Applications to the Trash.
2. Optionally, remove the permission in **System Settings → Privacy & Security → Screen & System Audio Recording**.
3. Optionally, delete the saved settings (boost level and the Even out loudness switch):

   ```bash
   defaults delete local.volumeboost.app
   ```

## Contributing

Bug reports, ideas and improvements are welcome — see [CONTRIBUTING.md](CONTRIBUTING.md). Version history is in [CHANGELOG.md](CHANGELOG.md).

## License

[MIT](LICENSE) — use, modify and share freely. The app is provided "as is", without warranty.
