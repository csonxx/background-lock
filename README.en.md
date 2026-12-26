# BackgroundLock

[中文](README.md) · [Download for Mac](https://github.com/csonxx/background-lock/raw/refs/heads/main/downloads/BackgroundLock-arm64.zip) (Apple silicon, macOS 15+)

Can I lock my Mac and leave Codex working while I grab lunch?

Say I’ve asked Codex to use Computer Use to check prices on a bunch of websites and fill in an Excel sheet. If I lock the Mac, Codex may lose access to the screen. If I leave it unlocked, someone can bump the mouse and send a click to the wrong cell.

I built something that works like a screen saver. It puts a clock over the desktop and filters out local keyboard and mouse input. The Mac stays unlocked so Codex can keep going.

![BackgroundLock](docs/en.png)

## Try it

1. Unzip and open the app. Click **Input permissions** and allow **Accessibility** and **Input Monitoring**.
2. Ask Codex to add a line to a blank document every 5 seconds for a minute. Click **Try for 30s** while it’s typing. Type a few letters yourself. When the cover comes off, you should see only the lines from Codex.
3. If that worked, set a 6–12 digit PIN and click **Cover Now**. When you get back, press Return, wait for the prompt, enter your PIN and press Return again. If you see a Secure Input warning, don’t type your PIN.

I left myself a way out in case something breaks. **Hold ⌃ ⌥ ⇧ ⌘ together for 8 seconds.** Anyone can use it. Emergency exit is on by default and you can turn it off. Use macOS Lock Screen when you need to keep people out.

Click **Eye breaks** to set work and break times. Reminders stay quiet while the screen is covered. Switch languages at the bottom right.

The download is ad hoc signed and hasn’t been notarized by Apple. To build it yourself, install Xcode and run `./build-app.sh` from the project folder. You’ll find the app in `dist/`.
