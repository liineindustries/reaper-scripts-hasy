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

---

<a id="plugin-picker"></a>

## 🎛️ Plugin Picker

<p align="center">
  <img src="docs/images/plugin-picker.webp" alt="Plugin Picker window: search bar, group tabs and a grid of plugin screenshots" width="820">
</p>

Pick plugins by sight instead of by name. Type a few letters, spot the plugin in the grid, and click to insert it.

### ✨ Features

| | |
| --- | --- |
| ⚡ **Fast** | Opens at the mouse with the cursor already in the search box. Type, click, done. |
| 🖼️ **Screenshots** | Every plugin gets a picture of its own interface, captured automatically or by hand. |
| 🗂️ **Groups** | Sort plugins into groups like *Equalizer*, *Compressor* or *Reverbs*, then switch with a click or `Tab`. |
| 🧹 **No clutter** | Only the plugins you add appear, not everything REAPER found when scanning. |
| 🖱️ **Drag & drop** | Drag a tile onto a track, a media item or a group. Reorder tiles and groups the same way. |
| 🎨 **Your look** | Tile size, image size, font size, colors and window size are all adjustable. |

### 🚀 Getting started

1. Install **Hasy_PluginPicker** with ReaPack (see [Install](#install)).
2. In **Actions**, find **Script: Hasy_PluginPicker.lua** and give it a shortcut.
   Pressing the shortcut again closes the picker.
3. Click **Add Plugin** and click a plugin to add it. The list closes and its screenshot is taken automatically.
   Hold **Shift** or **Cmd/Ctrl** while clicking to add several at once.

### 🖱️ Mouse

| Action | Result |
| --- | --- |
| **Click** a tile | Insert on the selected tracks (or the last touched track) |
| **Opt/Alt + click** | Insert on the selected media items (take FX) |
| **Shift + click** | Insert and keep the picker open |
| **Drag** a tile onto a track | Insert on that track (arrange, track panel or mixer) |
| **Drag** a tile onto a media item | Insert as take FX on that item |
| **Drag** a tile onto a group tab | Add it to the group, or remove it if it's already there (red outline) |
| **Cmd/Ctrl + drag** a tile | Reorder tiles |
| **Drag** a group tab | Reorder groups |
| **Right-click** a tile | Groups, rename, capture screenshot, set image from file, remove |

### ⌨️ Keyboard

| Key | Result |
| --- | --- |
| Type | Search (all words must match) |
| `!comp` | Show only groups whose name starts with "comp" |
| `←` `→` `↑` `↓` | Move the selection |
| `Enter` | Insert the selected plugin |
| `Tab` / `Shift+Tab` | Next / previous group |
| `Esc` | Close |

### ⚙️ Settings

- **Grid:** minimum tile width, image height, spacing, label lines, font size, crop or fit images, type badge (VST3, AU…)
- **Window:** size, and whether it opens at the mouse or centered
- **Behavior:** close after inserting, open the plugin window after inserting, auto-capture new plugins
- **Screenshots:** capture delay, maximum image size, top crop, capture missing or recapture all
- **Colors:** accent, background, buttons, tiles and text

### 📋 Requirements

- **REAPER 7**
- **ReaImGui 0.10+**: ReaPack → *ReaTeam Extensions*
- **js_ReaScriptAPI**: ReaPack → *ReaTeam Extensions* (needed for screenshots)
- **macOS:** allow REAPER under **System Settings → Privacy & Security → Screen Recording** so screenshots can be captured

### 💾 Your data

Your plugin list, groups and screenshots are saved in:

```
<REAPER resource path>/Data/hasy_PluginPicker/
├── library.lua      plugins, groups and order
├── settings.lua     your settings
└── screenshots/     captured images
```

They're stored outside the script, so updating or reinstalling keeps them.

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
