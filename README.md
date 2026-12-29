# Moonveil

**English** · [日本語](README.ja.md) · [ไทย](README.th.md) · [简体中文](README.zh-Hans.md) · [繁體中文](README.zh-Hant.md) · [Русский](README.ru.md)

[Download for Mac](downloads/Moonveil-arm64.zip) · Apple silicon · macOS 15+

I want to grab lunch. Can Codex keep working on my Mac?

Say I’ve asked Codex to open a list of sites with Computer Use and put the prices in Excel. Lock the Mac and Codex might stop clicking. Leave it open and someone can bump the mouse and send the next click to the wrong cell.

Moonveil puts a clock over the desktop and filters out the local keyboard and mouse. **Your Mac stays unlocked.** Some tools see the clock too, so try it with your setup first.

![Moonveil cover controls](docs/en.png)

## Try it for 30 seconds

1. Unzip Moonveil, move it to Applications and open it. Click **Input permissions** and allow **Accessibility** and **Input Monitoring**. The app starts in English. Use the globe at the bottom of the sidebar to switch languages.
2. Ask Codex to add a line to a blank document every five seconds for a minute. Click **Try for 30s**. Type a few letters yourself. When the cover lifts, check that Codex kept adding lines and your letters didn’t get through.
3. Set a 4–18 character password and click **Cover Now**. When you get back, press Return. Once the outlined field appears, type your password and press Return again. No click needed. If you see a Secure Input warning, don’t type your password.

English letters, digits, spaces and symbols all work. Passwords are case-sensitive. Use the US keyboard layout to unlock, even if the app behind Moonveil switches input languages.

If I get stuck, I hold **⌃ ⌥ ⇧ ⌘ for 8 seconds**. That’s the default. Click the keys next to **Emergency exit** to change the shortcut and how long to hold it (3–30 seconds). Anyone can use it, so you can turn it off. For privacy, use the macOS Lock Screen.

Click **5 min** next to **Auto-cover** to set the delay (1–1440 minutes). Moonveil remembers the delay. Turn it on again each time you open the app.

**Smart dimming** is off by default. Turn it on and click **30 s** to set a delay of 5–3600 seconds. The cover goes black and supported displays dim. Press a key or click once to bring the clock back. Codex input doesn’t wake it. External displays without brightness control still get the black cover.

Just need the Mac to stay awake? Choose a duration under **Keep awake**. The default only keeps it awake while covered. Closing the lid or locking the Mac can still interrupt the task.

## Eye breaks

I use Smart for coding and Continuous for videos. Try 20 minutes of work and a 20-second break. In the middle of something? Click **Snooze 5 min**. Reminders stay quiet while the screen is covered.

When I stop typing to read, **Smart** keeps counting for 60 seconds by default. The estimate then drops a little each second, faster after 300 seconds. At 600 seconds the timer resets. All three times are adjustable. The 90-minute limit counts recorded use.

If I want a break at 10 even when I’ve been reading since 9, I use **Fixed** (0.9.2). Set 60 minutes of work and 5 minutes of rest. No mouse movement needed, no fatigue score.

[Eye timer](docs/eyes-en.png) · [Break reminder](docs/eye-rest-en.png)

## Updating

Quit Moonveil or the older BackgroundLock before opening the new version. Your settings and history carry over. If you use Eye Monitor too, turn on reminders in just one app.

Upgrading from 0.9.2 or earlier? The first time you cover the screen or turn on idle cover, macOS may ask to read your old password. Click **Allow** once. Your password stays the same. Future updates use a local password hash. The old Keychain entry stays available to older versions.

The download hasn’t been notarized by Apple. If both permissions are on but still show as missing after an update, quit Moonveil. In each list, remove the old entry with **−**, then use **+** to add Moonveil from Applications.

[Build from source](BUILD.md)
