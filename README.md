# Mica

Mica is a native macOS terminal with sidebar tabs, workspaces, and resizable split panes.

<img width="759" height="534" alt="ss" src="https://github.com/user-attachments/assets/0cfd37fa-62f5-45eb-a142-76e254d477ff" />

## Install

```bash
brew install --cask midverm/tap/mica
```

Or download the Apple Silicon DMG from the [latest release](https://github.com/midverm/mica/releases/latest), open it, and drag Mica into Applications. Mica requires macOS 14 or later.

Mica loads your usual login shell and shell configuration. To use a different shell, open **Mica → Settings**.

## Tabs and panes

- Use the folder button to open a workspace and the plus button to add a tab. Drag sidebar tabs to reorder them or move them to another workspace.
- Choose **Top bar** under **Tab position** in **Mica → Settings** to move tabs above the terminal. Use **More tabs** when the row fills up, and **View → Toggle Sidebar** to access workspaces.
- Open **Split Pane** in the toolbar and choose **Split Right** for side-by-side panes or **Split Down** to stack them. Click a pane to focus it and drag the divider to resize it. You can split any pane again in either direction.
- Drag the sidebar’s right edge to resize it. Use **View → Toggle Sidebar** to hide or show it.
- Right-click a tab to rename or close it. Right-click a workspace to add a tab, rename the workspace, or close it.

Mica remembers workspace names, tab names, and folders when you quit. Use a tool such as tmux if you need shells and their output to survive quitting the app.

## Keyboard shortcuts

| Shortcut | Action |
| --- | --- |
| ⌘N / ⌘T | New window / tab |
| ⌘O | Open workspace folder |
| ⌘W / ⇧⌘W | Close pane or tab / close window |
| ⌘1–8 / ⌘9 | Select tab / select last tab |
| ⇧⌘[ / ⇧⌘] | Previous / next tab |
| ⌃Tab / ⇧⌃Tab | Next / previous tab |
| ⌘D / ⇧⌘D | Split right / split down |
| ⌘[ / ⌘] | Previous / next pane |
| ⇧⌘Return | Focus active pane / restore split layout |
| ⌘B | Toggle sidebar |
| ⌘F / ⌘G / ⇧⌘G | Find / next / previous match |
| ⌘K | Clear screen and scrollback |
| ⌘+ / ⌘− / ⌘0 | Increase font size / decrease / reset |
| ⇧⌘S | Export terminal text |
| ⌘, | Settings |
| ⌃⌘F | Full screen |

Hold Shift to select text when a terminal app captures the mouse. Command-click opens a link.

## Performance

Single-run comparison on Apple Silicon macOS (main app processes via `footprint` and `ps`; 500k-line flood via `seq 1 500000`):

| Metric | **Mica** | Ghostty | iTerm2 |
| --- | ---: | ---: | ---: |
| App size on disk | **6.7 MB** | 67 MB | 275 MB |
| 1 idle tab memory | **48.0 MB** | 72.0 MB | 79.0 MB |
| 1 idle tab CPU | **0.00%** | 3.99% | 5.32% |
| 3 idle tabs memory | **53.0 MB** | 86.0 MB | 96.0 MB |
| 3 idle tabs CPU | **0.00%** | 0.66% | 3.66% |
| 500k-line flood | 1.52 s | 1.49 s | **1.25 s** |
| Flood CPU | **124.5%** | 190.4% | 147.6% |
| Post-flood memory | **61.0 MB** | 89.0 MB | 111.0 MB |
