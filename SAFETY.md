# Volume Boost safety

**English** · [Русский](SAFETY.ru.md)

This document explains what Volume Boost does to your speakers, your hearing, your system and your data, and why we consider it safe. Where we don't know something for sure, we say so.

## Summary

| | |
|---|---|
| **Speakers** | Signal peaks never exceed normal full scale. On Macs with Apple silicon, the speaker protection built into macOS works on top of that. |
| **Hearing** | The main real risk is headphones. Lower the boost before you put them on. |
| **System** | Nothing is installed or changed permanently. Quit the app and everything is as it was. |
| **Data** | Sound is processed in memory in real time. It's never recorded or sent anywhere. |

## 1. Laptop speakers

### What "louder than 100%" actually means

Digital audio has a ceiling called digital full scale (0 dBFS). Ordinary loud music already reaches it on its peaks. Volume Boost can't push the signal past that ceiling: after the boost, the sound goes through a limiter that keeps peaks at about 1 dB below full scale.

So the loudest moments are no louder than those of an ordinary loud recording played at full volume. What changes is the average level: quiet passages are brought up closer to the loud ones and the sound becomes denser — much like modern pop music mastered to be loud.

| Boost | Gain |
|---|---|
| 200% | +6 dB |
| 300% | +9.5 dB |
| 400% | +12 dB |
| 600% | +15.6 dB |

The gain applies to quiet and medium-level sound. Peaks hit the limiter.

### Protection 1: the app's limiter

- When a peak would go over the ceiling, the limiter reduces the gain instantly, then lets go smoothly (in about 0.15 s).
- After the limiter, the signal is clamped to digital full scale as a safety net.
- Code: `DSPState.render` in [Sources/AudioEngine.swift](Sources/AudioEngine.swift).

### Protection 2: macOS speaker protection (Macs with Apple silicon)

On Macs with Apple silicon the speakers are driven by "smart" amplifiers (in most models the Texas Instruments TAS2764) that measure the current and voltage across the speaker coil. Apple uses those measurements in Core Audio: macOS estimates how hot the speakers are and reduces power until they cool down.

Volume Boost plays through the regular system output device — the same one every player uses. That means the macOS protection sits after the app, and the app has no way to bypass it.

How much this protection matters is shown by Asahi Linux: without it, the speakers on these Macs can be permanently damaged, so the Asahi developers had to write their own equivalent, [speakersafetyd](https://github.com/chadmed/speakersafetyd). In macOS this protection is always on.

### Macs with Intel processors

We haven't found reliable public information on how speaker protection works on Intel Macs. The app's limiter works there too, so peaks still don't exceed normal full scale. Still, we don't recommend running at 400–600% for hours on these Macs.

### What can happen in the long run

- **More heat and wear.** A high average level is like playing loud music at full volume for hours. The speakers are designed for that, but like any mechanical part they wear faster under constant heavy load.
- **The sound briefly gets quieter on its own** after a long loud scene. Most likely that's macOS protection letting the speakers cool down. It's normal.
- **Distortion at 400–600%.** The sound becomes flat and may crackle. That's distortion of the signal, not damage. If you hear rattling, lower the boost by one step.
- **Slightly faster battery drain** while the app is open, because the audio system doesn't go to sleep even during silence.

### Recommendations

- For movies, 200–300% with Even out loudness is usually enough.
- If the sound is already distorted, don't leave 600% on for long.
- Quit the app when you don't need it.

## 2. Hearing

Volume Boost boosts sound on any output device, including AirPods and wired headphones. If you plug in headphones while the app is running, the boost applies to them right away.

- 600% is up to +15.6 dB. Every +6 dB means four times as much sound energy.
- The WHO–ITU safe listening standard sets the reference exposure for adults at 80 dB over 40 hours a week, and for children at 75 dB ([WHO](https://who.int/publications/i/item/9789241515276)).
- In headphones at a high system volume, boosted sound can go well past that level.

What to do:

- Lower the boost before you put on headphones.
- Remember that notifications and system sounds get louder too.
- If your ears ring or sounds seem muffled after listening, your hearing is overloaded: take a break and turn the volume down.

## 3. Your system

### What Volume Boost doesn't do

- It doesn't install drivers, kernel extensions or system components.
- It doesn't ask for an administrator password.
- It doesn't change your sound settings or the default output device.
- It doesn't start on its own and doesn't run in the background after you quit it.

### How it works with the system

Volume Boost uses Core Audio process taps, a standard macOS mechanism available since macOS 14.2. On launch it creates two objects:

1. A **tap** of all system audio except the app itself. While the tap is in use, macOS mutes the original output, so the sound plays only once — through the amplifier.
2. A hidden **aggregate device** that takes the tap as its input and plays the result through your current speakers or headphones.

When you quit, the app removes both objects itself. Both are private to Volume Boost: other apps can't see them, and macOS doesn't keep them after the app's process ends.

### If something goes wrong

- **The app froze and there's no sound** — force quit it: ⌥⌘Esc.
- **The sound didn't come back after quitting** — open and close Volume Boost again. If that doesn't help, restart the macOS audio service with `sudo killall coreaudiod` (this is safe), or restart your Mac.

## 4. Privacy

### Why the "system audio recording" permission is needed

macOS only gives an app access to other apps' sound with this permission. Technically it lets an app receive system audio, so only grant it to apps you trust.

### What Volume Boost does with the sound

- Processes it in real time, a few milliseconds at a time, in memory.
- Never saves it to disk and never sends it anywhere: the only networking code is the update check, and it never touches sound.
- Stores only its settings: the boost level, whether Even out loudness is on, and the update check (on or off, time of the last check). You can see them with `defaults read local.volumeboost.app`.

### Updates

The app's only network traffic is the update check.

- Once a day, and when you choose **Check for Updates…**, it asks GitHub which version is the latest
  (`api.github.com/repos/redz-tech/VolumeBoost/releases/latest`). The request carries only the app's name and version.
  Like any website, GitHub sees your IP address.
- A newer version is downloaded from github.com and installed only if macOS confirms that it is signed with the
  same Developer ID as Volume Boost, notarized by Apple, has the same bundle identifier and a higher version. A copy you
  built yourself with `build.sh` is never replaced: it only offers the download page.
- The update is installed when you choose **Install Version … and Relaunch** (in the Volume Boost menu or at the bottom of the window), or when you quit Volume Boost.
- To turn the checks off, uncheck **Check for Updates Automatically**.

### Check it yourself

The code is open and small — four files in `Sources/`. To see all networking code, search for it:

```bash
grep -rnE "URLSession|Network|NWConnection|socket|http" Sources/
```

The search finds only `Sources/Updater.swift`, the update check, and the link that opens System Settings. And if you build the app yourself with `build.sh`, you know you're running exactly this code.

## 5. Disclaimer

Volume Boost is distributed free of charge under the MIT license, "as is", without warranty. We've tried to make it safe and have described the risks honestly, but we can't guarantee it will behave perfectly on every Mac model and output device. If you notice anything odd, please [open an issue](../../issues).

## Sources

- Apple: [Capturing system audio with Core Audio taps](https://developer.apple.com/documentation/coreaudio/capturing-system-audio-with-core-audio-taps)
- Apple: [Control access to screen and system audio recording on Mac](https://support.apple.com/guide/mac-help/mchld6aa7d23/mac)
- Asahi Linux: [speakersafetyd](https://github.com/chadmed/speakersafetyd) — speaker protection on Apple silicon Macs
- WHO–ITU: [Safe listening devices and systems](https://who.int/publications/i/item/9789241515276)
