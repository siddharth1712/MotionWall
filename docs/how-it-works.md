# How MotionWall works

MotionWall uses only public AppKit and AVFoundation APIs for the desktop, and
macOS's own wallpaper files for the optional Lock Screen feature.

## The desktop video

`Sources/Player.swift`

- **One window per display.** A borderless `NSWindow` at
  `CGWindowLevelForKey(.desktopWindow) + 1`: just above the desktop picture,
  below the desktop icons. It ignores mouse events, so clicks reach the desktop.
- **Every Space.** `collectionBehavior` is `canJoinAllSpaces`, `stationary`,
  `ignoresCycle` and `fullScreenAuxiliary`: the window is on every Space, stays
  put in Mission Control, is skipped by Cmd-\`, and may sit next to full-screen
  apps.
- **Playback.** `AVQueuePlayer` with `AVPlayerLooper`, drawn by an
  `AVPlayerLayer` with aspect-fill. Muted, and it never keeps the display awake.
- **Shown without taking focus.** The window starts transparent, is ordered
  front with `orderFrontRegardless`, and fades in.

### Seamless loops

`makeLoop(url:)` and `SmoothLoop` in `Sources/Player.swift`

1. **Video track only.** If a file's sound track is even slightly shorter than
   its picture (14.98 s against 15 s is common), `AVPlayerLooper` freezes the
   picture for about 100 ms at every loop point. MotionWall builds an
   `AVMutableComposition` from the video track alone.
2. **Crossfade (Smooth Loop).** Most clips' last frame isn't the frame before
   their first, so the picture jumps. With F ≈ 1 s, each pass plays the source
   from F to end − F, then fades the source's last F seconds out over its first
   F seconds (an `AVVideoComposition` opacity ramp), ending just before frame F,
   where the next pass starts. F is chosen on a keyframe, and each pass starts on
   plain single-track playback, so the file's last frame leads straight into its
   first.
3. **Rendered once, then played as a plain file.** MotionWall renders that blend
   to `MotionWall/Loops` (HEVC, or H.264 where the Mac can't encode HEVC),
   sized to fill the largest display and never larger than the source. Until it's
   ready (about 10 s for a 15 s 4K clip on an M3), the plain video plays. The
   file name records the video, its size in bytes and the render size, so a new
   video or a bigger display gets a new render, and older renders are removed.

   Blending live during playback made AVFoundation render every full-size frame
   into MotionWall's own memory. Measured on a 15 s 4K 60 fps clip on an M3:
   1.1 GB on average with peaks of 1.8 GB, against 15 MB playing the rendered file
   (the whole app went from 2.5 GB to 20 MB, and from 17–20% to about 6% CPU).

Measured on a 4K 60 fps clip: the change across the loop point became smaller
than the clip's ordinary frame-to-frame changes, and frames arrived at the
normal 16.7 ms interval across it. Where the first and last seconds differ a
lot, the shine of bright details dips about 1% during the fade. Blending in
linear light, or through the brighter of the two frames, measured worse.

### Swiping between Spaces

While macOS animates a swipe between Spaces, it slides in each Space's own
desktop picture, not MotionWall's window. MotionWall therefore sets a still
frame of the video as the real desktop picture with
`NSWorkspace.setDesktopImageURL(_:for:options:)` on each Space it visits. A
still frame also sits under the video layer inside the window, because macOS can
drop a video layer's picture while the window is hidden.

### Pausing behind full-screen apps

`FullscreenDetector` reads `CGWindowListCopyWindowInfo(onScreenOnly |
excludeDesktopElements)` and counts a display as covered when another process
has a layer-0 window whose bounds equal the display's bounds to within 1 point.
Displays are identified by `NSScreenNumber`. It re-checks on Space changes, app
switches and quits (immediately and over the next half second, because the
window list lags the animation), plus once a second. MotionWall also pauses
while the displays sleep.

## Pictures

`Sources/Formats.swift`

A picture (anything that conforms to `public.image`) is copied like a video, then set as the
macOS desktop picture on every screen and every Space with `NSWorkspace.setDesktopImageURL`. No
player or window runs, so a picture costs nothing while it's shown.

- **Any format ImageIO reads.** PNG, JPEG, HEIC and TIFF are used as they are. Anything else
  ImageIO reads (WebP, AVIF, JPEG XL, BMP, JPEG 2000, PSD, camera RAW, …) is converted once to
  HEIC, upright, before it's copied in, since the desktop isn't guaranteed to show those.
- **Animated pictures.** A picture with more than one frame (GIF, animated PNG or WebP, HEIC
  sequence) is written to an H.264 video with `AVAssetWriter`, each frame held for its own delay
  (delays under 0.02 s count as 0.1 s, as in browsers), and then plays like any video.
  Transparent areas become black.
- **Videos** are whatever AVFoundation plays (MP4, MOV, M4V, MPG, TS, 3GP, …). A file with no
  playable video track, such as WebM or MKV, is refused with a message naming its format.

## The window

`Sources/AppWindow.swift`

- **One window** holds Wallpaper, Widgets and Settings, so the menu bar menu only has Pause and
  ways into it. `AppModel` is what the window shows; the app delegate owns playback, keeps the
  model up to date, and gives it the actions it can call.
- **Full-screen apps.** MotionWall is a menu bar app, and macOS opens a menu bar app's windows
  on top of whatever Space is in front, even another app's full-screen Space. While the window
  is open MotionWall becomes an ordinary app (with a Dock icon); the window is shown 0.3 s after
  that change takes effect and the app then activates with `ignoringOtherApps`, which makes
  macOS switch to the desktop Space holding the window. Closing it makes MotionWall a menu bar
  app again.

## Sample videos

`Sources/Samples.swift`

- **The list** is `samples.json` in the
  [motionwall-media](https://github.com/siddharth1712/motionwall-media) repo, read once per
  launch when the Wallpaper window opens, so samples can change without an app update. A built-in copy is
  used until it loads, or if it can't.
- **The videos** are files on that repo's `samples-v1` release. Each entry gives the exact size
  and SHA-256; a download that doesn't match is deleted and reported, never played.
- **Previews.** Each entry may give a small preview picture (640×400 JPEG in the repo's
  `previews/` folder, served by jsDelivr), shown on the sample's card.
- **Kept after download.** A sample downloads to `MotionWall/Samples` and stays there, so
  choosing it again plays it at once, from that folder, with no copy. Its Smooth Loop file and
  desktop still are kept too. **Delete Download** (right-click its card) removes all three.
  A copy made by a version before 1.5 (in `MotionWall/Videos`) is moved there at launch.
- **Only from MotionWall's repo.** The list comes from the internet, so an entry is used only
  if its video is on that repo's GitHub releases (HTTPS, `github.com/siddharth1712/motionwall-media/
  releases/download/…`) and its name is safe as a file name; a preview anywhere other than
  jsDelivr's copy of the repo is dropped.
- **Clean-up.** Loops and stills are named after the video's name and size; whenever the
  wallpaper changes, those of videos MotionWall no longer keeps (the current wallpaper and the
  downloaded samples) are removed.

## Widgets

`Sources/WidgetStore.swift`, `Sources/WidgetOverlay.swift`, `Sources/WidgetsWindow.swift`

- **Settings** are a list of widgets saved as JSON in
  `~/Library/Application Support/MotionWall/widgets.json`. Each widget has a kind (day and date,
  clock, date, text), a position as a fraction of the main display, and its style. Missing keys
  keep their defaults, so older files still load.
- **Drawing.** One borderless, transparent, click-through window on the main display, one level
  above the video windows and below the desktop icons, with the same collection behaviour as the
  video. SwiftUI draws each widget with a `TimelineView` that ticks once a second.
- **Moving.** "Move on Desktop" raises the window above the desktop icons, lets it take mouse events
  and key focus, dims the desktop, and makes each widget draggable. Done (or Esc) puts it back.
- **Fonts.** Added font files are copied to `MotionWall/Fonts` and registered for this process
  with `CTFontManagerRegisterFontsForURL(.process)`, so they work without being installed.

## The Lock Screen

`Sources/LockScreen.swift`

macOS doesn't let apps draw on the Lock Screen, but its own aerial wallpapers
play there. These files are undocumented and may change in any macOS release.

1. **Convert** the first 60 seconds to HEVC 4K, video only
   (`AVAssetExportPresetHEVC3840x2160`): the format of Apple's aerials.
2. **Loop to an hour without re-encoding.** An `AVMutableMovie` holds one copy
   of the samples and many edit-list segments pointing back at them, so a 15 s
   clip becomes a 3,600 s movie of about the same size.
3. **Install** it as
   `~/Library/Application Support/com.apple.wallpaper/aerials/videos/<id>.mov`
   with a thumbnail in `aerials/thumbnails/`.
4. **Add it to the catalogue** `aerials/manifest/entries.json`: a "MotionWall"
   category and subcategory, and an asset with the same keys Apple's own
   entries use (`url-4K-SDR-240FPS`, `previewImage`, `localizedNameKey`, …).
5. **Select it** in `com.apple.wallpaper/Store/Index.plist`: under
   `AllSpacesAndDisplays` and `SystemDefault`, the `Desktop` and `Idle` slots
   (`Idle` is the Lock Screen and screen saver) get a choice with provider
   `com.apple.wallpaper.choice.aerials` and configuration `{assetID: <id>}`.
6. **Restart** `WallpaperAerialsExtension` and `WallpaperAgent`, which macOS
   relaunches with the new catalogue and selection.

Before the first change, MotionWall copies `Index.plist` and `entries.json` to
`~/Library/Application Support/MotionWall/LockScreen/original-backup/`.
Restoring puts `Index.plist` back, removes only MotionWall's own catalogue
entries (keeping any later Apple updates), and deletes its video and thumbnail.

## Security

- **Signing.** Ad-hoc signed with the hardened runtime (`codesign --options runtime`), so macOS
  won't load unsigned code into it and ignores `DYLD_*` variables. It isn't notarized, which
  needs a paid Apple Developer ID; that's why the first launch asks you to approve it.
- **No sandbox, no admin rights.** The Lock Screen feature edits macOS's wallpaper store in your
  Library, which the App Sandbox doesn't allow. Nothing runs as administrator.
- **Network.** HTTPS only, to GitHub and jsDelivr, for the sample list, previews and videos.
  Each download is checked against its size and SHA-256 before it's used.
