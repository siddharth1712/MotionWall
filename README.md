<p align="center"><img src="docs/icon.png" width="128" height="128" alt="MotionWall icon"></p>

<h1 align="center">MotionWall</h1>

<p align="center"><b>Video wallpapers for your Mac.</b><br>
Any video, behind your desktop icons, on every display and every Space. Free and open source.</p>

<p align="center"><a href="https://github.com/siddharth1712/MotionWall/releases/latest/download/MotionWall.dmg"><b>Download MotionWall for Mac</b></a> · <a href="https://siddharthk.co.in/motionwall">Website</a></p>

---

## What it does

- **Plays your video as the wallpaper**, behind your desktop icons. Clicks still go to the desktop.
- **Loops smoothly.** MotionWall blends the end of the video into its start, or plays it forward and then backward, so it doesn't jump when it starts over.
- **Keeps your wallpapers.** Everything you add stays in MotionWall, so you can switch back with one click, or go to the next one from the menu bar.
- **Make each one your own:** trim a video to its best part, slow it down or speed it up, darken it, or show all of it instead of filling the screen.
- **A different wallpaper on each display**, if you like.
- **Changes by itself, if you want:** shuffle your wallpapers every so often, switch with Light and Dark Mode, show a rainy wallpaper while it rains, or change it with your Focus.
- **Stays out of the way.** It pauses behind full-screen apps, while the screen is off, in Low Power Mode and while apps you choose (a game, say) are in front, and lives in the menu bar, with a Dock icon only while its window is open.
- **Works everywhere on your Mac:** every display, every Space, and while you swipe between Spaces.
- **Has a Lock Screen of its own**, chosen separately from your home screen.
- **Pictures too:** any picture macOS can open (PNG, JPEG, HEIC, WebP, AVIF, RAW and more). Animated GIFs and animated PNG or WebP files move.
- **Interactive wallpapers**: nine built-in live wallpapers (gradients like Mesh, Nebula, Silk and Spotlight, plus fine-lined Lattice, Contours, Threads, Orbit and Fireflies), subtle by default and they react to your mouse. Move over the desktop and they follow you; click and they respond. They're drawn live on the GPU, so they cost a bit more battery than a video.
- **Sample videos** to try with one click. Each downloads once, then switches instantly.
- **Desktop widgets:** a clock, the day and date, a countdown, your battery, a new line of your own words each day, or any text, in any font, right on your desktop.
- **Tells you about updates** (you can turn this off), so you don't have to look for them.

Needs macOS 14 Sonoma or later, on Apple silicon or Intel.

## Install

1. **[Download MotionWall.dmg](https://github.com/siddharth1712/MotionWall/releases/latest/download/MotionWall.dmg)** and open it.
2. **Drag MotionWall into your Applications folder.**
3. **Open MotionWall** from Applications.

### The first time you open it

MotionWall is free and isn't sold through Apple, so the first time, macOS says it
**“can't be opened because Apple cannot check it for malicious software”** (or
“Apple could not verify…”). This is expected. To allow it once:

1. Click **Done** (or **OK**) on that message.
2. Open **System Settings › Privacy & Security**.
3. Scroll down to the message about MotionWall and click **Open Anyway**.
4. Confirm with your password or Touch ID, then click **Open**.

You only do this once. If you'd rather check the code first, it's all in this
repository, and you can [build it yourself](#build-it-yourself).

## Use it

The first time MotionWall opens, it shows its window. Click a sample video to try it, or
click **Choose Your Own…** and pick a video (such as an `.mp4` or `.mov`) or a picture (such as
a `.png`, `.jpg`, `.heic`, `.webp` or `.gif`). You can also drag files onto the window or onto
the MotionWall icon in the menu bar. MotionWall keeps its own copy, so you can move or delete the original.

Everything you add stays under **Your wallpapers** in the window. Click one to switch to it.
Right-click one to:

- **Edit…** it: choose the part of a video that plays, its speed, how it loops, how dark it
  is, and whether it fills the screen or shows all of it. **Edit…** under the current
  wallpaper does the same.
- **Add to Favourites**. With two or more favourites, **Next Wallpaper** goes through just those.
- **Remove from MotionWall**, to free the space.

**More than one display?** Choose a display from **Show on** at the top of the window, then
click a wallpaper to give that display its own. Choose **All Displays** to put one wallpaper
on all of them again.

Videos can be any format macOS plays, such as MP4, MOV, M4V or MPG. macOS can't play WebM or MKV
files, so convert those to MP4 first.

After that, click the **MotionWall icon in the menu bar** (a small wavy M):

| Menu item | What it does |
| --- | --- |
| **Pause / Resume** | Stop or restart the video. |
| **Next Wallpaper** | Switch to your next wallpaper (shown once you have two or more). |
| **Wallpaper…** | Pick a sample video or choose your own video or picture. |
| **Widgets…** | Add a clock, the day and date, or text to your desktop, style it, and move it. |
| **Settings…** | Pausing behind full-screen apps and to save battery, Open at Login. |
| **Quit MotionWall** | Stops the video. Your desktop keeps a still frame of it. |

All three open the same MotionWall window, with **Wallpaper**, **Widgets** and **Settings** in
its sidebar. While it's open, MotionWall also shows in the Dock.

In **Settings**:

- **Pause behind full-screen apps** saves battery while you work in a full-screen app. **Only on the display with the full-screen app** keeps other screens playing.
- **Pause in Low Power Mode** (on at first) and **Pause on battery power** (off at first) save battery. Low Power Mode is in System Settings › Battery.
- **Pause for these apps** pauses the wallpaper while an app you add (a game or a video editor) is the one in front. It plays again when you switch away.
- **Keyboard shortcuts** for Next Wallpaper, Pause or Resume and Shuffle Now, which work from any app. Click a box and press the keys, including Command, Control or Option. If another app already uses the keys, MotionWall says so and keeps the old setting. They need no extra permission.
- **Check for updates** asks GitHub once a day whether a newer version is out, and tells you. **Check Now** asks straight away.
- **Open at login** starts MotionWall whenever you log in.
- **Lock Screen** is chosen separately from your home screen (see below).

**Good videos for a wallpaper:** 4K or 1080p, 10–60 seconds, without hard cuts.
Slow, ambient footage looks best. Use videos you have the right to use.

## Changing it automatically

Open **Wallpaper…** from the menu and click **Automatic** in the sidebar.

- **Shuffle** picks one of your wallpapers at random every 15 minutes, hour, 6 hours or day.
  Turn on **Only my favourites** to shuffle just those.
- **Light and Dark** shows one wallpaper in Light Mode and another in Dark Mode. With
  Appearance set to Auto in System Settings, it changes in the evening.
- **Change with the weather** shows a wallpaper you choose while it rains or snows where you
  are, then goes back to yours. Type your city and click **Find**. If you pick another
  wallpaper while it's raining, yours stays until the weather changes.
- **Focus:** macOS doesn't tell apps which Focus is on, so this works through the Shortcuts
  app. Choose a wallpaper, click **Copy Link**, and in Shortcuts make an automation for your
  Focus that opens that link. The section shows the steps.

Shortcuts and other apps can also open `motionwall://next`, `motionwall://shuffle`,
`motionwall://pause`, `motionwall://resume` and `motionwall://use?name=Night Room`. These only
switch between wallpapers you already have.

## Widgets

Choose **Widgets…** in the menu bar, then click **+** to add one:

- **Day and Date:** the day in big spaced capitals, with the date and time underneath.
- **Clock:** the time, with the date underneath if you like.
- **Date** and **Text:** today's date, or any words you type.
- **Countdown:** the days left until a date you choose, with your own words under the number. On the day it shows Today.
- **Battery:** your Mac's charge, and whether it's charging. A Mac without a battery shows No battery.
- **Line of the Day:** type one line per row, and the widget shows the next one each day.

For each widget you can change the font, weight, size, letter spacing, colour, opacity and
shadow, and switch between 12- and 24-hour time. Click **Move on Desktop**, drag your widgets
into place, and click **Done** (or press Esc).

**Use any font.** Click **Add Font File…** and choose an `.otf` or `.ttf` file. MotionWall
keeps its own copy, so the font works even if it isn't installed on your Mac.

Widgets sit above the video and below your desktop icons, and clicks pass straight through
them. They appear on your main display (the one with the menu bar).

## Interactive wallpapers

Open the **Wallpaper** tab and pick one from **Interactive wallpapers**. Hover to stir them, click to make them react (each click also shifts the colours). They pause when a full-screen app covers the desktop or when an app window is under your pointer, and drop to a lower frame rate when you stop moving. They can be your Lock Screen too (as a still picture, since macOS can't animate that). macOS may reveal your desktop when you click an empty spot, which is a macOS setting (System Settings > Desktop & Dock > Click wallpaper to reveal desktop).

## Lock Screen

macOS draws the Lock Screen from the desktop picture, and doesn't let apps animate it. So the top of
**Wallpaper…** has two choices side by side: your **home screen** (what plays on your desktop) and
your **Lock Screen**. Click **Choose…** next to Lock Screen, or right-click any wallpaper and choose
**Use as Lock Screen**. A video shows on the Lock Screen as a still picture of its first frame.

How it works: while your Mac is locked or its screens are asleep, MotionWall swaps your Lock Screen
choice in as the desktop picture, then puts your home picture back when you unlock. MotionWall has
to be running. To check it, lock your Mac with **Control-Command-Q**.

Versions 1.7.1 to 1.9.2 changed the macOS screen saver instead. If you used that, click
**Undo Old Screen Saver Change…** next to the Lock Screen to put it back.

## Uninstall

1. If you used the old Lock Screen option (1.7.1 to 1.9.2), click **Undo Old Screen Saver Change…** in Wallpaper… first.
2. Turn off **Settings › Open at login**, then choose **Quit MotionWall**.
3. Drag **MotionWall** from Applications to the Bin.
4. To remove its copy of your video, downloaded samples, prepared loops, your widgets and added fonts, delete the folder
   `~/Library/Application Support/MotionWall` (in Finder: **Go › Go to Folder…**, paste the path).

Your desktop keeps the last still frame; pick another picture in **System Settings › Wallpaper**.

## Questions

**Where do I find videos?** Choose **Wallpaper…** in the menu and click one of MotionWall's
samples (Flow, Neon City, Night Room, Rain and Water). The first time, it downloads (2–60 MB);
after that it switches instantly. To free the space, right-click a downloaded sample and choose
**Delete Download**. Your own videos and pictures work too.

**Does it use much battery?** Playing 4K video costs some power: on an Apple silicon Mac,
MotionWall uses roughly 3–8% of one CPU core and about 20–30 MB of memory while playing,
depending on the video. It pauses behind full-screen apps and while the screen is off.
To save more, turn on **Pause on battery power** in Settings. The first time you play a video,
MotionWall spends a few seconds preparing its loop (the menu and window show **Preparing the
loop…**), then keeps that version in its folder.

**The swipe between Spaces shows a still picture for a moment.** That's on purpose: while
macOS animates the swipe it shows each Space's desktop picture, so MotionWall sets that
picture to a frame of your video instead of leaving it black.

**My video jumps or flashes when it loops.** Under the current wallpaper, set **Loop** to
**Blend**, which fades the end into the start, or **Forward and Back**, which plays the video
backward to its start, so it never jumps. **Restart** is for videos made to loop perfectly.
Forward and Back looks wrong for some videos, such as rain or walking people, so each video
keeps its own choice.

**Can the Lock Screen be different from my desktop?** Yes. At the top of **Wallpaper…**, click
**Choose…** next to Lock Screen, or right-click any wallpaper and choose **Use as Lock Screen**.
Your desktop keeps its own wallpaper, and shuffle and the other Automatic rules only change the
desktop. A video shows on the Lock Screen as a still of its first frame.

**Can I use a YouTube video?** Download it with a tool you trust (and have the right to use
it), then choose the file.

**Does MotionWall go online?** Only to download samples, to ask GitHub once a day whether a
newer MotionWall is out (turn it off with **Check for updates** in Settings), and, if you turn
on **Change with the weather**, to ask Open-Meteo (a free weather service) about the weather
every 30 minutes. It sends the city you type once to find it, then only its location rounded to
about 1 km. There's no account and no tracking.

**How do I update?** When a newer version is out, the menu bar menu shows **Update Available**
and Settings shows a **Download…** button. MotionWall never downloads or installs it for you:
quit MotionWall, download the new MotionWall.dmg, and drag MotionWall into Applications,
replacing the old one. Your wallpapers and settings stay.

## Build it yourself

You need Apple's free Command Line Tools (`xcode-select --install`), not the full Xcode.

```bash
git clone https://github.com/siddharth1712/MotionWall.git
cd MotionWall
scripts/build.sh
open build/MotionWall.app
```

The build script makes `build/MotionWall.app` (Apple silicon and Intel) and, in
`dist/`, the `MotionWall.dmg` and `MotionWall.zip` used for releases. See
[docs/how-it-works.md](docs/how-it-works.md) for the techniques behind it.

## Status

Version 1.10.2. Tested on macOS 26 on Apple silicon. The Intel build compiles but hasn't
been tested on an Intel Mac yet; reports are welcome in
[Issues](https://github.com/siddharth1712/MotionWall/issues).

MotionWall isn't affiliated with Apple. [MIT License](LICENSE).
