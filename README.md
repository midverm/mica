# Mica

A native macOS terminal with a quiet sidebar interface inspired by the supplied
reference and refined with native macOS glass. Swift + AppKit, real Unix pseudo-terminals, and SwiftTerm's native
terminal engine. No web view, Electron runtime, Node process, or network service.

## Run

Open **Mica.app**, next to this source folder. The supplied app is an optimized
Apple Silicon build with a local ad-hoc signature. macOS 14 or later is the
deployment target; live verification was performed on this Mac with macOS 27.
Move the app to Applications if you want to keep it there.

Alternatively, open **Mica-macOS-AppleSilicon.dmg** and drag Mica onto its
Applications shortcut. The app uses the supplied glossy dark terminal icon.

The app uses your account's login shell and loads its normal configuration.
Change the executable in Mica → Settings if needed. Shell configuration and
history remain owned by your shell. No dotfiles are modified.

## Features

- Real interactive PTYs: signals, process groups, job control, pipes, redirection,
  shell history/completion, and correct resize notifications.
- ANSI/VT emulation, 256 colors and true color, Unicode and combining characters,
  alternate screen, application cursor/keypad modes, mouse reporting, bracketed
  paste, focus reports, IME input, links, selection, and scrollback.
- Native Metal rendering with a per-row glyph cache and a CoreGraphics fallback.
  Output parsing happens away from the UI thread. Hidden views suspend rendering.
  Hidden tabs release GPU renderers while keeping their shells and scrollback.
- Dark by default, with translucent charcoal content, a flat vibrant sidebar,
  and a subtly rounded terminal pane. Session rows have no activity dots.
  AppKit's native toolbar positions the macOS window controls.
- Workspace folders and sidebar sessions, independent windows, nested horizontal
  and vertical splits, and an active-pane focus mode.
- New sessions/splits inherit the current directory. Folder tracking uses the
  operating system, without shell integration scripts.
- Find in terminal output, copy/paste, select all, quoted file-path drops, text
  export, font zoom, and light/dark/system appearances. Shell bells are silent
  and do not flash the terminal during completion.
- Close confirmation when foreground, background, or suspended jobs are present.
  Shell exit leaves its output visible with an exit status and a restart button.
- Workspace names, session names, folders, and settings persist locally.
  Restored sessions allocate their terminal views and start their shells when opened.
  Windows open at 960 × 640 by default and remember later resizing.

SSH, vim, less, top, tmux, and other terminal applications run through the PTY
using their normal executables. Mica does not bundle those programs. Remote SSH
connections and every possible terminal program/keyboard layout have not been
exhaustively tested.

## Keyboard shortcuts

| Shortcut | Action |
| --- | --- |
| ⌘N / ⌘T | New window / session |
| ⌘O | Open workspace folder |
| ⌘W / ⇧⌘W | Close pane or session / window |
| ⌘1–8 / ⌘9 | Select session / last session |
| ⇧⌘[ / ⇧⌘] | Previous / next session |
| ⌃Tab / ⇧⌃Tab | Next / previous session |
| ⌘D / ⇧⌘D | Split right / down |
| ⌘[ / ⌘] | Previous / next pane |
| ⇧⌘Return | Focus active pane / restore split layout |
| ⌘B | Toggle sidebar |
| ⌘C / ⌘V / ⌘A | Copy / paste / select all |
| ⌘F / ⌘G / ⇧⌘G | Find / next / previous match |
| Escape | Dismiss find |
| ⌘K | Clear screen and scrollback |
| ⌘+ / ⌘− / ⌘0 | Font size / reset |
| ⇧⌘S | Export terminal text |
| ⌘, | Settings |
| ⌃⌘F | Full screen |

Ctrl-C, Ctrl-D, Ctrl-Z, Ctrl-L, Ctrl-A/E/U/K/W/R, arrows, Tab, Escape,
and application escape sequences go through the terminal normally. Shell bindings
depend on your shell configuration. Option sends Meta by default; disable it in
Settings for international character entry. Option-arrow word navigation stays
available. Hold Shift to select text while a terminal application captures the
mouse. Command-click opens links.

Right-click a session to rename or close it. Right-click a workspace to add a
session, rename it, or close it. The folder button adds a workspace; the plus
button adds a session to the current workspace. Shell → Show Working Folder in
Finder and Copy Working Directory are also available.

Drag sidebar sessions to reorder them. Drop between sessions to choose their
position, or onto a workspace heading to move them into that workspace. The order
is saved, and dragging keeps the current shell, split layout, and scrollback.

## Build and verify

Requires Xcode with Swift 6.2 or newer. All terminal library sources are included;
building does not need to download package dependencies.

```sh
./build.sh
./package-dmg.sh
./check.sh
open ../Mica.app
```

`build.sh` creates an optimized app, converts `Resources/Mica.png` into a complete
macOS icon set, and applies a local
signature. Set `MICA_APP_PATH` to choose a different app destination. Set
`MICA_BUILD_DIR` or `MICA_SCRATCH_PATH` to put build caches elsewhere. Open
`Package.swift` in Xcode to edit and debug. `swift run Mica` also runs the app.

`package-dmg.sh` packages the app with an Applications shortcut into a compressed,
verified disk image. Set `MICA_DMG_PATH` to choose a different output path.

The tests cover real PTY execution, environment/directory/exit behavior, child
process detection, shell path quoting, persistence encoding, ANSI/Unicode,
alternate-screen behavior, bounded scrollback, resizing, and parser throughput.

For the native UI integration harness:

```sh
open -n ../Mica.app --args --smoke-test
cat /tmp/mica-smoke.json
```

It uses isolated preferences and `zsh -f`, creates actual PTYs, exercises job
control and pane lifecycle, and leaves a test window open for inspection. The
JSON report records each check. Set `MICA_SMOKE_OUTPUT` to change its output path.
Quit that test instance before opening the app for ordinary use.

## Performance and practical limits

The optimized executable is about 5 MB before the icon and bundle metadata.
Scrollback defaults to 10,000 lines and has a configurable bound. Visible windows
check the active shell's folder every two seconds with timer tolerance. This
timer stops when the window is occluded or hidden. Hidden terminal rendering
also pauses, and hidden tabs release their GPU textures and buffers; shell processes
and their output continue normally. Unopened restored
tabs defer terminal views and exit controls. Unchanged font and scrollback settings
keep their existing caches and buffers. There is no permanent UI animation.

See [PERFORMANCE.md](PERFORMANCE.md) for measured allocation changes and the
performance research behind this release.

The parser benchmark is an in-memory throughput check, not an end-to-end drawing
or keystroke latency measurement. See the accompanying verification report for
measurements from this machine. Startup depends on shell configuration; large
shell plugins can dominate launch time. More active PTYs and larger scrollback
buffers consume more memory.

Session restoration remembers folders and names; it does not resume processes,
terminal contents, scrollback, or split layouts after the app exits. Use tmux for
durable process sessions. Only the current Mac architecture is built by the
script. Signing with a Developer ID and notarizing for public distribution is a
separate release step.

## Source

- `App.swift`: lifecycle, menus, responder-chain shortcuts, persistence.
- `Window.swift`: native sidebar, workspaces, sessions, splits, search and export.
- `Terminal.swift`: shell PTYs, terminal views, process lifecycle and file drops.
- `Support.swift`: native helpers, settings, process metadata, saved state.
- `Preferences.swift`: native settings window.
- `SmokeTest.swift`: isolated integration harness.

The only vendored library is [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm),
pinned to `ba62617605c2354a371cdab7afaa86eb4908a006`. Its sources are unchanged;
the package manifest selects the native macOS library without non-Apple tools
and codecs. See `Vendor/SwiftTerm/UPSTREAM.md` and its MIT license.

Process metadata follows Apple's [libproc implementation](https://github.com/apple-oss-distributions/xnu/blob/main/libsyscall/wrappers/libproc/libproc.c).
