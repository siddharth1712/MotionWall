<p align="center"><img src="docs/icon.png" width="128" height="128" alt="MotionWall icon"></p>

<h1 align="center">MotionWall</h1>

<p align="center"><b>Video wallpapers for your Mac.</b><br>
Any video, behind your desktop icons, on every display and every Space. Free and open source.</p>

<p align="center"><a href="https://github.com/siddharth1712/MotionWall/releases/latest/download/MotionWall.dmg"><b>Download MotionWall for Mac</b></a> · <a href="https://siddharthk.co.in/motionwall">Website</a></p>

---

## What it does

- **Plays your video as the wallpaper**, behind your desktop icons. Clicks still go to the desktop.
- **Loops smoothly.** MotionWall blends the end of the video into its start, so it doesn't jump when it starts over.
- **Stays out of the way.** It pauses behind full-screen apps and while the screen is off, and lives in the menu bar, with a Dock icon only while its window is open.
- **Works everywhere on your Mac:** every display, every Space, and while you swipe between Spaces.
- **Can use your video on the Lock Screen** and screen saver too (optional).
- **Pictures too:** any picture macOS can open (PNG, JPEG, HEIC, WebP, AVIF, RAW and more). Animated GIFs and animated PNG or WebP files move.
- **Sample videos** to try with one click. Each downloads once, then switches instantly.
- **Desktop widgets:** a clock, the day and date, or your own words, in any font, right on your desktop.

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
a `.png`, `.jpg`, `.heic`, `.webp` or `.gif`). MotionWall keeps its own copy, so you can move or delete the original.

Videos can be any format macOS plays, such as MP4, MOV, M4V or MPG. macOS can't play WebM or MKV
files, so convert those to MP4 first.

After that, click the **MotionWall icon in the menu bar** (a small wavy M):

| Menu item | What it does |
| --- | --- |
| **Pause / Resume** | Stop or restart the video. |
| **Wallpaper…** | Pick a sample video or choose your own video or picture. |
| **Widgets…** | Add a clock, the day and date, or text to your desktop, style it, and move it. |
| **Settings…** | Pausing behind full-screen apps, Smooth Loop, Open at Login and the Lock Screen. |
| **Quit MotionWall** | Stops the video. Your desktop keeps a still frame of it. |

All three open the same MotionWall window, with **Wallpaper**, **Widgets** and **Settings** in
its sidebar. While it's open, MotionWall also shows in the Dock.

In **Settings**:

- **Pause behind full-screen apps** saves battery while you work in a full-screen app. **Only on the display with the full-screen app** keeps other screens playing.
- **Smooth Loop** blends the end of the video into its start. Turn it off for videos that already loop perfectly.
- **Open at login** starts MotionWall whenever you log in.
- **Lock Screen** also shows your video on the Lock Screen and screen saver (see below).

**Good videos for a wallpaper:** 4K or 1080p, 10–60 seconds, without hard cuts.
Slow, ambient footage looks best. Use videos you have the right to use.

## Widgets

Choose **Widgets…** in the menu bar, then click **+** to add one:

- **Day and Date:** the day in big spaced capitals, with the date and time underneath.
- **Clock:** the time, with the date underneath if you like.
- **Date** and **Text:** today's date, or any words you type.

For each widget you can change the font, weight, size, letter spacing, colour, opacity and
shadow, and switch between 12- and 24-hour time. Click **Move on Desktop**, drag your widgets
into place, and click **Done** (or press Esc).

**Use any font.** Click **Add Font File…** and choose an `.otf` or `.ttf` file. MotionWall
keeps its own copy, so the font works even if it isn't installed on your Mac.

Widgets sit above the video and below your desktop icons, and clicks pass straight through
them. They appear on your main display (the one with the menu bar).

## Lock Screen (optional)

macOS doesn't let apps draw on the Lock Screen. Instead, **Settings › Lock Screen ›
Use on Lock Screen…** adds your video to macOS's own list of moving
wallpapers and selects it, so macOS plays it on the Lock Screen and screen saver
itself, even when MotionWall isn't running. It takes a minute or two.

Good to know:

- It changes macOS wallpaper settings that Apple doesn't document. A macOS update can undo it; if that happens, just choose it again.
- MotionWall saves your settings the first time. **Settings › Lock Screen › Restore…** puts them back.
- The video appears in **System Settings › Wallpaper** under **MotionWall**.
- To check it, lock your Mac with **Control-Command-Q**.

## Uninstall

1. If you used the Lock Screen option, click **Settings › Lock Screen › Restore…** first.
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
With Smooth Loop on, it spends a few seconds preparing the loop the first time you play a
video (the menu and window show **Preparing Smooth Loop…**), then keeps that version in its folder.

**The swipe between Spaces shows a still picture for a moment.** That's on purpose: while
macOS animates the swipe it shows each Space's desktop picture, so MotionWall sets that
picture to a frame of your video instead of leaving it black.

**My video jumps or flashes when it loops.** Leave **Smooth Loop** on. If the video's first
and last frames are very different, the blend can still show as a brief softening.

**Can I use a YouTube video?** Download it with a tool you trust (and have the right to use
it), then choose the file.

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

Version 1.5.1. Tested on macOS 26 on Apple silicon. The Intel build compiles but hasn't
been tested on an Intel Mac yet; reports are welcome in
[Issues](https://github.com/siddharth1712/MotionWall/issues).

MotionWall isn't affiliated with Apple. [MIT License](LICENSE).
