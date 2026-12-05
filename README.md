# hasy's REAPER scripts

ReaScripts for REAPER, installable with [ReaPack](https://reapack.com).

## Install with ReaPack

1. In REAPER: **Extensions → ReaPack → Import repositories…**
2. Paste this URL and click OK:

   ```
   https://github.com/liineindustries/reaper-scripts-hasy/raw/main/index.xml
   ```

3. **Extensions → ReaPack → Browse packages**, search for "hasy", and install.

Updates arrive with **Extensions → ReaPack → Synchronize packages**.

## Scripts

| Category | Script | What it does |
| --- | --- | --- |
| FX | [Plugin Picker](#plugin-picker) | Studio One–style visual plugin browser |

---

## Plugin Picker

`FX/hasy_Plugin Picker.lua`: a Studio One–style visual plugin picker.

### Requirements

- ReaImGui 0.10+ (ReaPack → ReaTeam Extensions)
- js_ReaScriptAPI (for screenshots)
- macOS: give REAPER **Screen Recording** permission (System Settings → Privacy & Security) so screenshots work.

### Setup

After installing with ReaPack, find **Script: hasy_Plugin Picker.lua** in the Actions list and bind it to a key.
Running the action again while the picker is open closes it.

### Use

- **Add Plugin**: pick the plugins you actually use from the installed list (click to add or remove).
  New plugins get a screenshot automatically (can be turned off). If a group tab is open, new plugins join that group.
- **Click a tile**: insert on selected tracks (or the last touched track).
  `Opt/Alt+click`: insert on selected items (take FX). `Shift+click`: keep the picker open.
- **Drag a tile onto a track** (arrange, TCP or mixer) to insert it there, or onto a media item to add it as take FX.
  A tooltip shows the drop target while you drag. Hold `Shift` when releasing to keep the picker open.
- **Drag a tile onto a group tab** to add it to that group, or to remove it if it's already in that group.
  The tab is outlined in red and the tooltip says "Remove from group" when a drop will remove it. The picker stays open.
- **Keyboard**: type to search, arrows to move, `Enter` to insert, `Tab`/`Shift+Tab` to switch group, `Esc` to close.
- **Search**: words are matched together; `!comp` filters to groups starting with "comp".
- **Right-click a tile**: groups, rename, capture screenshot (auto or manual), image from file, remove.
- **Cmd/Ctrl+drag**: reorder tiles.
- **Drag a group tab** to reorder the groups (the cursor turns into the move icon and a marker shows where it lands).
- **Edit**: create, rename and delete groups; drag the `≡` handle on a row to reorder.
- **Settings**: tile size, image size, colors, window size, behaviour, batch screenshot capture.

### Data

Stored in `<REAPER resource path>/Data/hasy_PluginPicker/`:
`library.lua` (plugins, groups, order), `settings.lua`, `screenshots/`.
Your library and screenshots are not part of the script, so updating or reinstalling keeps them.

---

## Releasing an update (for me)

1. Bump `@version` in the script header and add a `@changelog` line.
2. Commit, then run `reapack-index --commit` and `git push`.
