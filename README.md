<div align="center">

# Hasy Miller's REAPER Scripts

ReaScripts for [REAPER](https://www.reaper.fm), by Hasy Miller.
Install and update them with [ReaPack](https://reapack.com).

![REAPER 7](https://img.shields.io/badge/REAPER-7.x-2EC4A6?style=flat-square)
![ReaPack](https://img.shields.io/badge/install%20with-ReaPack-2EC4A6?style=flat-square)
![Platforms](https://img.shields.io/badge/macOS%20%7C%20Windows%20%7C%20Linux-555?style=flat-square)

</div>

---

<a id="install"></a>

## 📦 Install

1. In REAPER, open **Extensions → ReaPack → Import repositories…**
2. Paste this URL and click **OK**:

   ```
   https://github.com/liineindustries/reaper-scripts-hasy/raw/main/index.xml
   ```

3. Open **Extensions → ReaPack → Browse packages**, search for **Hasy**, and install what you want.

To get updates later, run **Extensions → ReaPack → Synchronize packages**.

## 🧰 Scripts

| | Script | Category | What it does |
| :-: | --- | --- | --- |
| 🎛️ | [**Plugin Picker**](#plugin-picker) | FX | A fast, visual plugin browser with screenshots, groups and drag & drop |
| 🎧 | [**Sample Browser**](#sample-browser) | Media | A tidy sample library with a folder tree, search, waveform preview and drag & drop |
| 🗂️ | [**Project Dashboard**](#project-dashboard) | Project | A start screen with your recent projects, pins, templates and a quick new-project form |
| 🧩 | [**Track Templates**](#track-templates) | Track | A searchable list of your track templates: insert one, or drag it onto a track to apply it |

---

<a id="plugin-picker"></a>

## 🎛️ Plugin Picker

<p align="center">
  <img src="docs/images/plugin-picker.webp" alt="Plugin Picker window: search bar, group tabs and a grid of plugin screenshots" width="820">
</p>

Pick plugins by sight instead of by name. Type a few letters, spot the plugin in the grid, and double-click to insert it.

### ✨ Features

| | |
| --- | --- |
| ⚡ **Fast** | Opens at the mouse with the cursor already in the search box. Type, double-click, done. |
| 🖼️ **Screenshots** | Every plugin gets a picture of its whole interface, captured automatically or by hand, and shown centered over a blurred copy of itself. |
| 🗂️ **Groups** | Sort plugins into groups like *Equalizer*, *Compressor* or *Reverbs*, then switch with a click or `Tab`. Groups that don't fit in the tab rows are in the **more** list, which you can filter by typing. A small pill on each tile shows its group, so the ones without a pill still need sorting. |
| 🧹 **No clutter** | Only the plugins you add appear, not everything REAPER found when scanning. |
| 🖱️ **Drag & drop** | Drag a tile onto a track, a media item or a group. Reorder tiles and groups the same way. |
| 🎨 **Your look** | Tile size, image size, font size, colors and window size are all adjustable. |

### 🚀 Getting started

1. Install **Hasy_PluginPicker** with ReaPack (see [Install](#install)).
2. In **Actions**, find **Script: Hasy_PluginPicker.lua** and give it a shortcut.
   Pressing the shortcut again closes the picker.
3. Click **Add Plugin**, then double-click a plugin (or select it and click **Add**). The list closes and its screenshot is taken automatically.
   Hold **Shift** or **Cmd/Ctrl** to add several at once. To take one out, select it and click **Remove**.

### 🖱️ Mouse

| Action | Result |
| --- | --- |
| **Click** a tile | Select it |
| **Double-click** a tile | Insert on the selected tracks (or the last touched track) |
| **Opt/Alt + double-click** | Insert on the selected media items (take FX) |
| **Shift + double-click** | Insert and keep the picker open |
| **Drag** a tile onto a track | Insert on that track (arrange, track panel or mixer) |
| **Drag** a tile onto a media item | Insert as take FX on that item |
| **Drag** a tile onto a group tab | Add it to the group, or remove it if it's already there (red outline) |
| **Cmd/Ctrl + drag** a tile | Reorder tiles |
| **Drag** a group tab | Reorder groups |
| **Drag the title bar** onto a docker | Dock the picker (or right-click the title bar to pick a docker or undock). Docked, it stays open after inserting and reopens in the docker |
| **Right-click** a tile | Groups, rename, capture screenshot, set image from file, remove |

### ⌨️ Keyboard

| Key | Result |
| --- | --- |
| Type | Search (all words must match) |
| `!comp` | Show only groups whose name starts with "comp" |
| `←` `→` `↑` `↓` | Move the selection |
| `Enter` | Insert the selected plugin |
| `Tab` / `Shift+Tab` | Next / previous group |
| `Esc` | Close (when docked: clear the search) |

### ⚙️ Settings

- **Grid:** group tab rows (extra groups go in a *more* list), minimum tile width, image height, spacing, label lines, font size, image style (whole image on a blurred background, or cropped to fill), type badge (VST3, AU…), group pill
- **Window:** size, and whether it opens at the mouse or centered
- **Behavior:** close after inserting, open the plugin window after inserting, auto-capture new plugins
- **Screenshots:** capture delay, maximum image size, top crop, capture missing or recapture all
- **Colors:** accent, background, buttons, tiles and text

### 📋 Requirements

- **REAPER 7**
- **ReaImGui 0.10+**: ReaPack → *ReaTeam Extensions*
- **js_ReaScriptAPI**: ReaPack → *ReaTeam Extensions* (needed for screenshots)
- **macOS:** allow REAPER under **System Settings → Privacy & Security → Screen Recording** so screenshots can be captured
- If a screenshot fails, `capture_log.txt` in the data folder (below) lists every step of the last capture

### 💾 Your data

Your plugin list, groups and screenshots are saved in:

```
<REAPER resource path>/Data/hasy_PluginPicker/
├── library.lua      plugins, groups and order
├── settings.lua     your settings
└── screenshots/     captured images (blur/ holds the background copies)
```

They're stored outside the script, so updating or reinstalling keeps them.

---

<a id="sample-browser"></a>

## 🎧 Sample Browser

Your sample folders, organized. Add the folders where you keep your samples once, then browse them in a folder tree, search across all of them, hear each sample with its waveform, and drag it onto a track.

### ✨ Features

| | |
| --- | --- |
| 🗂️ **Library folders** | Add your sample folders (button, or drag them in from Finder/Explorer). Rename and color each one. Nothing is copied or moved. |
| 🌳 **Folder tree** | Folders on the left, samples on the right. No `peaks` folders, hidden files or `._` files cluttering the view. |
| 🔎 **Search** | Search the current folder and its subfolders, or everything at once. All words must match the name or folder. |
| 🌊 **Waveform preview** | Click a sample to hear it. Click the waveform to play from that spot. Loop and volume control. |
| 📋 **Details** | Length, sample rate, channels and size in sortable columns. Right-click the header to hide columns. |
| ⭐ **Favorites & recent** | Star samples to collect them, and find the ones you used lately in *Recently used*. |
| 🖱️ **Drag & drop** | Drag a sample onto a track at the mouse position, or onto a track header to insert it at the edit cursor. |
| 🪟 **Dockable** | Dock it in any REAPER docker, or keep it floating. |

### 🚀 Getting started

1. Install **Hasy_SampleBrowser** with ReaPack (see [Install](#install)).
2. In **Actions**, find **Script: Hasy_SampleBrowser.lua** and give it a shortcut or toolbar button.
3. Click **Add sample folder** and pick a folder with samples.

### ⌨️ Keyboard

| Key | Result |
| --- | --- |
| `↑` `↓` | Select the previous / next sample (plays it with Auto-play on) |
| `Enter` | Insert the sample at the edit cursor, or open the folder |
| `Space` | Play / stop |
| `←` / `Backspace` | Parent folder |
| `→` | Open the selected folder |
| `Cmd/Ctrl+F` | Search |
| `Esc` | Clear the search, or stop playback |

### 📋 Requirements

- **REAPER 7**
- **ReaImGui 0.10+**: ReaPack → *ReaTeam Extensions*
- **SWS extension**: needed to preview samples ([sws-extension.org](https://www.sws-extension.org))
- **js_ReaScriptAPI** (optional): native folder picker

> REAPER may create `.reapeaks` files next to your samples when it draws waveforms. To keep your sample folders clean, set an **alternate peak cache path** in REAPER's Preferences and enable **Store all peak caches (.reapeaks) in alternate path**.

### 💾 Your data

```
<REAPER resource path>/Data/hasy_SampleBrowser/
├── library.lua      your folders, favorites and recently used samples
└── settings.lua     your settings
```

---

<a id="project-dashboard"></a>

## 🗂️ Project Dashboard

A start screen for REAPER. Your recent projects with cover art and the facts that matter (tracks, tempo, time signature), the one you were last working on a click away, and new projects started from your templates with a name, tempo and folder.

### ✨ Features

| | |
| --- | --- |
| ⏯️ **Pick up where you left off** | The project you had open last sits at the top, with a **Continue** button. |
| 🕘 **Recent projects** | Read straight from REAPER's recent list. Each row shows tracks, tempo and time signature, and when it was last saved. Sort by recent, last saved or name. Projects whose file is gone can be hidden with **Hide missing**. |
| 📌 **Pinned** | Pin the projects you're working on so they never drop off the recent list. |
| 📁 **Folders** | Group projects into your own folders (by client, album, stage…) in the sidebar. A project lives in one folder and stays there even after it drops off REAPER's recent list. Folders only exist in the dashboard: nothing is moved or renamed on disk. Rename, color, reorder or delete them with a right-click. |
| 🖼️ **Cover art** | Click a project's cover (or **Add cover image…**) to pick a PNG or JPG, or drag an image from Finder/Explorer onto the cover or the project's row. A `cover.png` / `artwork.jpg` / `folder.jpg` in the project folder is used automatically. Projects without art get a plain grey cover. |
| 🔎 **Details** | Tracks (with their colors and folders), tempo, time signature, sample rate, length, item count, project notes and file size. |
| 🧩 **Templates** | Browse your project templates and start a new project from one. |
| ➕ **New project** | Name, starting template, tempo, time signature and folder. It's saved right away as `Folder/Name/Name.rpp`. |
| 🗂️ **Tabs aware** | Shows which projects are already open and switches to that tab instead of opening a copy. Opens in the current tab or a new one. |
| 🪟 **Dockable** | Works floating or docked. Narrow windows get a stacked layout. |

### 🚀 Getting started

1. Install **Hasy_ProjectDashboard** with ReaPack (see [Install](#install)).
2. In **Actions**, find **Script: Hasy_ProjectDashboard.lua** and give it a shortcut or toolbar button.
   Running it again closes it.
3. To see it every time REAPER starts, add the action to your startup actions (SWS: **Extensions → Startup actions**).

### 🖱️ Mouse & ⌨️ keyboard

| Action | Result |
| --- | --- |
| **Double-click** / `Enter` | Open the project (or start a new project from the template) |
| **Right-click** a project | Open in new tab, pin, add to / move to a folder, show in Finder/Explorer, copy path, choose or remove the cover image, remove from list |
| **Drag a project** onto a sidebar folder | Put it in that folder (drop it on **+** to make a new folder for it) |
| **Right-click** a folder | Rename, color, move up/down, delete (the projects stay) |
| **Drop an image** on a project | Use it as the cover |
| `↑` `↓` | Select the previous / next project |
| `Tab` / `Shift+Tab` | Next / previous view (Recent, Pinned, Templates, your folders) |
| `Cmd/Ctrl+F` | Search |
| `Cmd/Ctrl+N` | New project |
| `Cmd/Ctrl+O` | Open a project file |
| `Esc` | Clear the search, or leave the new-project page |

### 📋 Requirements

- **REAPER 7**
- **ReaImGui 0.10+**: ReaPack → *ReaTeam Extensions*
- **js_ReaScriptAPI** (optional): native folder picker for new projects

### 💾 Your data

```
<REAPER resource path>/Data/hasy_ProjectDashboard/
├── library.lua      pins, folders, chosen covers and projects removed from the list
├── settings.lua     your settings
└── cache.lua        facts read from your project files, so the list fills in instantly
```

Removing a project from the list doesn't touch the file. It comes back on its own once you save it again.

---

<a id="track-templates"></a>

## 🧩 Track Templates

Find a track template by typing a few letters and add it with a double-click.
Templates in subfolders of your `TrackTemplates` folder are listed under the folder's name.

### 🚀 Getting started

1. Install **Hasy_TrackTemplates** with ReaPack (see [Install](#install)).
2. In **Actions**, find **Script: Hasy_TrackTemplates.lua** and give it a shortcut.
   Pressing the shortcut again closes the window.

### 🖱️ Mouse & keyboard

| Action | Result |
| --- | --- |
| **Double-click** / `Enter` | Insert the template below the selected track |
| **Opt/Alt + double-click** / `Opt/Alt+Enter` | Apply it to the selected tracks: their FX, settings and name are replaced, their items, sends to them and folder position are kept |
| **Drag** a template onto a track | Apply it to that track (or to all selected tracks, if you drop it on one of them) |
| **Drag** a template below the last track | Insert it at the end of the project |
| **Shift** + any of the above | Do it and keep the window open |
| **Right-click** a template | Insert, apply, or show the file in Finder/Explorer |
| `↑` `↓` | Select the previous / next template |
| `Esc` | Clear the search, or close the window |

The window stays open when it's docked. Applying uses the first track of a multi-track template.

### ⚙️ Settings

Click the gear next to **Refresh** to choose:

- whether the window closes after inserting or applying
- whether applying a template keeps the track's own name
- whether templates are grouped by folder
- the font size and colors

Settings are saved in `<REAPER resource path>/Data/hasy_TrackTemplates/settings.lua`.

### 📋 Requirements

- **REAPER 7**
- **ReaImGui 0.10+**: ReaPack → *ReaTeam Extensions*

---

<details>
<summary><b>🔧 Releasing an update</b> (maintainer notes)</summary>

1. Bump `@version` in the script header and add a `@changelog` line, then commit.
2. Rebuild the index and push:

   ```bash
   reapack-index --commit
   git push
   ```

Scripts live in category folders (`FX/`, `Items/`, …); ReaPack uses the folder name as the category.

</details>
