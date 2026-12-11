<div align="center">

<a id="top"></a>

# Hasy Miller's REAPER Scripts

**Fast, visual tools for everyday work in [REAPER](https://www.reaper.fm).**
Pick plugins by sight, browse samples, start projects and add track templates without digging through menus.

![REAPER 7](https://img.shields.io/badge/REAPER-7.x-00B8EB?style=for-the-badge&labelColor=101112)
![ReaPack](https://img.shields.io/badge/install%20with-ReaPack-00B8EB?style=for-the-badge&labelColor=101112)
![ReaImGui](https://img.shields.io/badge/built%20with-ReaImGui-00B8EB?style=for-the-badge&labelColor=101112)
![Platforms](https://img.shields.io/badge/macOS%20%7C%20Windows%20%7C%20Linux-2A2B2F?style=for-the-badge&labelColor=101112)

[**Install**](#install) · [**Scripts**](#scripts) · [**Plugin Picker**](#plugin-picker) · [**Sample Browser**](#sample-browser) · [**Project Dashboard**](#project-dashboard) · [**Track Templates**](#track-templates)

</div>

---

<a id="scripts"></a>

## 🧰 The scripts

<table>
  <tr>
    <td width="50%" valign="top">
      <h3>🎛️ <a href="#plugin-picker">Plugin Picker</a></h3>
      <sub><b>FX</b></sub>
      <p>A visual plugin browser. Every plugin gets a screenshot, so you spot it in a grid instead of reading a list.</p>
      <sub>Screenshots · Groups · Search · Drag & drop · Take FX</sub>
    </td>
    <td width="50%" valign="top">
      <h3>🎧 <a href="#sample-browser">Sample Browser</a></h3>
      <sub><b>Media</b></sub>
      <p>Your sample folders in one place, with a folder tree, search, a waveform preview and drag & drop onto tracks.</p>
      <sub>Folder tree · Waveform · Favorites · Recent · Dockable</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>🗂️ <a href="#project-dashboard">Project Dashboard</a></h3>
      <sub><b>Project</b></sub>
      <p>A start screen with your recent projects, cover art, pins and folders, plus a quick form for new projects from templates.</p>
      <sub>Continue · Pins · Folders · Cover art · New project</sub>
    </td>
    <td width="50%" valign="top">
      <h3>🧩 <a href="#track-templates">Track Templates</a></h3>
      <sub><b>Track</b></sub>
      <p>A small, searchable list of your track templates. Insert one below the selected track, or drag it onto a track to apply it.</p>
      <sub>Search · Insert · Drag to apply · Settings</sub>
    </td>
  </tr>
</table>

### What they have in common

- 🎨 **One look.** The same dark theme with a cyan accent (`#00B8EB` on `#101112`) across all four.
- ⌨️ **Keyboard friendly.** Give each one a shortcut, then search, move with the arrow keys and press `Enter`.
- 🪟 **Dock or float.** Every window can live in a REAPER docker or float on its own.
- 💾 **Your data is safe.** Settings and libraries are saved in REAPER's `Data` folder, outside the scripts, so updates keep them.

### Requirements at a glance

| | REAPER 7 | [ReaImGui 0.10+](#install) | [js_ReaScriptAPI](#install) | [SWS](https://www.sws-extension.org) |
| --- | :-: | :-: | :-: | :-: |
| 🎛️ Plugin Picker | ✅ | ✅ | ✅ for screenshots | — |
| 🎧 Sample Browser | ✅ | ✅ | ➕ folder picker | ✅ for preview |
| 🗂️ Project Dashboard | ✅ | ✅ | ➕ folder picker | — |
| 🧩 Track Templates | ✅ | ✅ | — | — |

<sub>✅ required · ➕ optional · ReaImGui and js_ReaScriptAPI install from ReaPack → <i>ReaTeam Extensions</i>.</sub>

---

<a id="install"></a>

## 📦 Install

1. In REAPER, open **Extensions → ReaPack → Import repositories…**
2. Paste this URL and click **OK**:

   ```
   https://github.com/liineindustries/reaper-scripts-hasy/raw/main/index.xml
   ```

3. Open **Extensions → ReaPack → Browse packages**, search for **Hasy**, and install what you want.
4. Make sure **ReaImGui** (and **js_ReaScriptAPI** if you want it) are installed from *ReaTeam Extensions*.
5. In **Actions**, find the script (e.g. **Script: Hasy_PluginPicker.lua**) and give it a shortcut or toolbar button.

> [!TIP]
> To get updates later, run **Extensions → ReaPack → Synchronize packages**.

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

<details>
<summary><b>🖱️ Mouse</b></summary>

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

</details>

<details>
<summary><b>⌨️ Keyboard</b></summary>

| Key | Result |
| --- | --- |
| Type | Search (all words must match) |
| `!comp` | Show only groups whose name starts with "comp" |
| `←` `→` `↑` `↓` | Move the selection |
| `Enter` | Insert the selected plugin |
| `Tab` / `Shift+Tab` | Next / previous group |
| `Esc` | Close (when docked: clear the search) |

</details>

<details>
<summary><b>⚙️ Settings</b></summary>

- **Grid:** group tab rows (extra groups go in a *more* list), minimum tile width, image height, spacing, label lines, font size, image style (whole image on a blurred background, or cropped to fill), type badge (VST3, AU…), group pill
- **Window:** size, and whether it opens at the mouse or centered
- **Behavior:** close after inserting, open the plugin window after inserting, auto-capture new plugins
- **Screenshots:** capture delay, maximum image size, top crop, capture missing or recapture all
- **Colors:** accent, background, buttons, tiles and text

</details>

<details>
<summary><b>📋 Requirements</b></summary>

- **REAPER 7**
- **ReaImGui 0.10+**: ReaPack → *ReaTeam Extensions*
- **js_ReaScriptAPI**: ReaPack → *ReaTeam Extensions* (needed for screenshots)
- **macOS:** allow REAPER under **System Settings → Privacy & Security → Screen Recording** so screenshots can be captured
- If a screenshot fails, `capture_log.txt` in the data folder (below) lists every step of the last capture

</details>

<details>
<summary><b>💾 Your data</b></summary>

Your plugin list, groups and screenshots are saved in:

```
<REAPER resource path>/Data/hasy_PluginPicker/
├── library.lua      plugins, groups and order
├── settings.lua     your settings
└── screenshots/     captured images (blur/ holds the background copies)
```

They're stored outside the script, so updating or reinstalling keeps them.

</details>

<p align="right"><a href="#top">↑ Back to top</a></p>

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
| 🪟 **Dockable** | Dock it in any REAPER docker, or keep it floating. Works well tall and narrow. |

### 🚀 Getting started

1. Install **Hasy_SampleBrowser** with ReaPack (see [Install](#install)).
2. In **Actions**, find **Script: Hasy_SampleBrowser.lua** and give it a shortcut or toolbar button.
3. Click **Add sample folder** and pick a folder with samples.

<details>
<summary><b>⌨️ Keyboard</b></summary>

| Key | Result |
| --- | --- |
| `↑` `↓` | Select the previous / next sample (plays it with Auto-play on) |
| `Enter` | Insert the sample at the edit cursor, or open the folder |
| `Space` | Play / stop |
| `←` / `Backspace` | Parent folder |
| `→` | Open the selected folder |
| `Cmd/Ctrl+F` | Search |
| `Esc` | Clear the search, or stop playback |

</details>

<details>
<summary><b>📋 Requirements</b></summary>

- **REAPER 7**
- **ReaImGui 0.10+**: ReaPack → *ReaTeam Extensions*
- **SWS extension**: needed to preview samples ([sws-extension.org](https://www.sws-extension.org))
- **js_ReaScriptAPI** (optional): native folder picker

</details>

<details>
<summary><b>💾 Your data</b></summary>

```
<REAPER resource path>/Data/hasy_SampleBrowser/
├── library.lua      your folders, favorites and recently used samples
└── settings.lua     your settings
```

</details>

> [!NOTE]
> REAPER may create `.reapeaks` files next to your samples when it draws waveforms. To keep your sample folders clean, set an **alternate peak cache path** in REAPER's Preferences and enable **Store all peak caches (.reapeaks) in alternate path**.

<p align="right"><a href="#top">↑ Back to top</a></p>

---

<a id="project-dashboard"></a>

## 🗂️ Project Dashboard

A start screen for REAPER. Your recent projects with cover art and the facts that matter (tracks, tempo, time signature), the one you were last working on a click away, and new projects started from your templates with a name, tempo and folder.

### ✨ Features

| | |
| --- | --- |
| ⏯️ **Pick up where you left off** | The project you had open last sits at the top, with a **Continue** button. |
| 🕘 **Recent projects** | Sorted by when you last used them, with open projects first. Each row shows tracks, tempo and time signature, and when it was last saved. Sort by recent, last saved or name. Projects whose file is gone can be hidden with **Hide missing**. |
| 📌 **Pinned** | Pin the projects you're working on so they never drop off the recent list. |
| 📁 **Folders** | Group projects into your own folders (by client, album, stage…) in the sidebar. A project lives in one folder and stays there even after it drops off REAPER's recent list. Folders only exist in the dashboard: nothing is moved or renamed on disk. Rename, color, reorder or delete them with a right-click. |
| ✏️ **Rename** | Give a project a clearer name in the dashboard (right-click → **Rename…**, `F2`, or **Rename…** in its details). The `.rpp` file keeps its name, so nothing breaks in REAPER. Search finds both names. |
| 🖼️ **Cover art** | Click a project's cover (or **Add cover image…**) to pick a PNG or JPG, or drag an image from Finder/Explorer onto the cover or the project's row. A `cover.png` / `artwork.jpg` / `folder.jpg` in the project folder is used automatically. Projects without art get a plain grey cover. |
| 🔎 **Details** | Tracks (with their colors and folders), tempo, time signature, sample rate, length, item count, project notes and file size. |
| 🧩 **Templates** | Browse your project templates and start a new project from one. |
| ➕ **New project** | Name, starting template, tempo, time signature and folder. It's saved right away as `Folder/Name/Name.rpp`. |
| 🗂️ **Tabs aware** | Shows which projects are already open and switches to that tab instead of opening a copy. Opens in the current tab or a new one. |
| 🪟 **Dockable** | Works floating or docked. Drag the edge of the left panel to make it wider (double-click resets it). Narrow windows get a stacked layout. |

### 🚀 Getting started

1. Install **Hasy_ProjectDashboard** with ReaPack (see [Install](#install)).
2. In **Actions**, find **Script: Hasy_ProjectDashboard.lua** and give it a shortcut or toolbar button.
   Running it again closes it.
3. To see it every time REAPER starts, add the action to your startup actions (SWS: **Extensions → Startup actions**).

<details>
<summary><b>🖱️ Mouse & ⌨️ keyboard</b></summary>

| Action | Result |
| --- | --- |
| **Double-click** / `Enter` | Open the project (or start a new project from the template) |
| **Right-click** a project | Open in new tab, pin, rename, add to / move to a folder, show in Finder/Explorer, copy path, choose or remove the cover image, remove from list |
| **Drag a project** onto a sidebar folder | Put it in that folder (drop it on **+** to make a new folder for it) |
| **Right-click** a folder | Rename, color, move up/down, delete (the projects stay) |
| **Drop an image** on a project | Use it as the cover |
| `↑` `↓` | Select the previous / next project |
| `F2` | Rename the selected project (only in the dashboard) |
| **Drag** the left panel's edge | Resize it (double-click to reset) |
| `Tab` / `Shift+Tab` | Next / previous view (Recent, Pinned, Templates, your folders) |
| `Cmd/Ctrl+F` | Search |
| `Cmd/Ctrl+N` | New project |
| `Cmd/Ctrl+O` | Open a project file |
| `Esc` | Clear the search, or leave the new-project page |

</details>

<details>
<summary><b>📋 Requirements</b></summary>

- **REAPER 7**
- **ReaImGui 0.10+**: ReaPack → *ReaTeam Extensions*
- **js_ReaScriptAPI** (optional): native folder picker for new projects

</details>

<details>
<summary><b>💾 Your data</b></summary>

```
<REAPER resource path>/Data/hasy_ProjectDashboard/
├── library.lua      pins, folders, names, chosen covers and projects removed from the list
├── settings.lua     your settings
└── cache.lua        facts read from your project files, so the list fills in instantly
```

Removing a project from the list doesn't touch the file. It comes back on its own once you save it again.

</details>

<p align="right"><a href="#top">↑ Back to top</a></p>

---

<a id="track-templates"></a>

## 🧩 Track Templates

Find a track template by typing a few letters and add it with a double-click.

### ✨ Features

| | |
| --- | --- |
| 🔎 **Search** | Type a few letters to filter your templates. |
| ➕ **Insert** | Add the template below the selected track. |
| 🔁 **Apply** | Replace the FX, settings and name of the selected tracks with the template's, keeping their items, the sends to them and their folder position. |
| 🖱️ **Drag & drop** | Drag a template onto a track to apply it there, or below the last track to add it at the end of the project. |
| ✏️ **Rename & delete** | Right-click a template to rename it or move it to the Trash. |
| ⚙️ **Settings** | Close after inserting, keep the track's name when applying, group by folder, font size and colors. |
| 🗂️ **Folders** | Sort your templates into folders: create, rename and fold them, and drag a template onto a folder to move it there. They are real subfolders of `TrackTemplates`, so REAPER's own template menu shows them too. |
| 🪟 **Dockable** | Docked, the window stays open after inserting. |

### 🚀 Getting started

1. Install **Hasy_TrackTemplates** with ReaPack (see [Install](#install)).
2. In **Actions**, find **Script: Hasy_TrackTemplates.lua** and give it a shortcut.
   Pressing the shortcut again closes the window.

<details>
<summary><b>🖱️ Mouse & ⌨️ keyboard</b></summary>

| Action | Result |
| --- | --- |
| **Double-click** / `Enter` | Insert the template below the selected track |
| **Opt/Alt + double-click** / `Opt/Alt+Enter` | Apply it to the selected tracks |
| **Drag** a template onto a track | Apply it to that track (or to all selected tracks, if you drop it on one of them) |
| **Drag** a template below the last track | Insert it at the end of the project |
| **Shift** + any of the above | Do it and keep the window open |
| **Drag** a template onto a folder (or onto a template in it) | Move it into that folder; drop it on **Top level** at the bottom of the list to take it out |
| **Click** a folder | Fold or unfold it |
| **Right-click** a template | Insert, apply, move it to a folder, show the file in Finder/Explorer, rename it, or move it to the Trash (Recycle Bin on Windows) |
| **Right-click** a folder | Make a folder inside it, rename it, show it, or move it to the Trash with its templates |
| **Right-click** empty space | Make a new folder, fold or unfold all folders |
| `↑` `↓` | Select the previous / next template |
| `Esc` | Clear the search, or close the window |

Applying uses the first track of a multi-track template.

</details>

<details>
<summary><b>⚙️ Settings</b></summary>

Click the gear next to **Refresh** to choose:

- whether the window closes after inserting or applying
- whether applying a template keeps the track's own name
- whether templates are grouped by folder
- the font size and colors

</details>

<details>
<summary><b>📋 Requirements</b></summary>

- **REAPER 7**
- **ReaImGui 0.10+**: ReaPack → *ReaTeam Extensions*

</details>

<details>
<summary><b>💾 Your data</b></summary>

```
<REAPER resource path>/Data/hasy_TrackTemplates/
└── settings.lua     your settings and which folders are folded
```

</details>

<p align="right"><a href="#top">↑ Back to top</a></p>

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

<div align="center">
<sub>Created by <b>Hasy Miller</b></sub>
</div>
