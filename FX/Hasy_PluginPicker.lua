-- @description Plugin Picker - visual plugin browser
-- @author Hasy Miller
-- @version 0.4.2
-- @changelog
--   Errors are now also saved to error.log in the script's data folder, like Sample Browser and Project Dashboard.
-- @link GitHub https://github.com/liineindustries/reaper-scripts-hasy
-- @about
--   Personal visual plugin picker for REAPER.
--   Requires ReaImGui 0.10+ and js_ReaScriptAPI (for screenshots).
--
--   Double-click a tile to insert the plugin on the selected tracks.
--   Opt/Alt+double-click inserts on the selected items (take FX), Shift+double-click keeps the picker open.

local r = reaper
local SCRIPT_NAME = 'Plugin Picker'
local VERSION = '0.4.2'

if not r.ImGui_GetBuiltinPath then
  r.MB('Plugin Picker needs ReaImGui 0.10 or newer.\nInstall it with ReaPack (ReaTeam Extensions).', SCRIPT_NAME, 0)
  return
end
package.path = r.ImGui_GetBuiltinPath() .. '/?.lua'
local ImGui = require 'imgui' '0.10'

local OS = r.GetOS()
local IS_MAC = OS:find('OSX') ~= nil or OS:find('macOS') ~= nil
local HAS_JS = r.JS_Window_ListAllChild ~= nil and r.JS_Window_GetClientRect ~= nil
local MOD_NAME = IS_MAC and 'Cmd' or 'Ctrl'
local ALT_NAME = IS_MAC and 'Opt' or 'Alt'

------------------------------------------------------------------------
-- Paths & persistence
------------------------------------------------------------------------
local DATA_DIR = r.GetResourcePath() .. '/Data/hasy_PluginPicker'
local SHOT_DIR = DATA_DIR .. '/screenshots'
local LIB_FILE = DATA_DIR .. '/library.lua'
local SETTINGS_FILE = DATA_DIR .. '/settings.lua'
r.RecursiveCreateDirectory(SHOT_DIR, 0)

local function file_exists(path)
  local f = io.open(path, 'rb')
  if f then f:close() return true end
  return false
end

local function copy_file(src, dst)
  local fi = io.open(src, 'rb'); if not fi then return false end
  local data = fi:read('a'); fi:close()
  local fo = io.open(dst, 'wb'); if not fo then return false end
  fo:write(data); fo:close()
  return true
end

-- Serializes plain Lua tables. Keys starting with "_" are runtime-only and skipped.
local function serialize(v, indent)
  indent = indent or ''
  local t = type(v)
  if t == 'string' then return string.format('%q', v) end
  if t == 'number' then
    if math.type(v) == 'integer' then return tostring(v) end
    return string.format('%.17g', v)
  end
  if t == 'boolean' then return tostring(v) end
  if t ~= 'table' then return 'nil' end
  local ni = indent .. '  '
  local out = { '{\n' }
  local n = #v
  for i = 1, n do out[#out + 1] = ni .. serialize(v[i], ni) .. ',\n' end
  local keys = {}
  for k in pairs(v) do
    local is_array_key = math.type(k) == 'integer' and k >= 1 and k <= n
    if not is_array_key and not (type(k) == 'string' and k:sub(1, 1) == '_') then keys[#keys + 1] = k end
  end
  table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
  for _, k in ipairs(keys) do
    out[#out + 1] = ni .. '[' .. serialize(k) .. '] = ' .. serialize(v[k], ni) .. ',\n'
  end
  out[#out + 1] = indent .. '}'
  return table.concat(out)
end

local function read_table(path)
  local f = io.open(path, 'r'); if not f then return nil end
  local src = f:read('a'); f:close()
  local fn = load('return ' .. src, '@' .. path, 't', {})
  if not fn then return nil end
  local ok, res = pcall(fn)
  if ok and type(res) == 'table' then return res end
end

local function write_table(path, tbl)
  local tmp = path .. '.tmp'
  local f = io.open(tmp, 'w'); if not f then return false end
  f:write(serialize(tbl), '\n'); f:close()
  os.remove(path)
  return os.rename(tmp, path)
end

------------------------------------------------------------------------
-- Settings
------------------------------------------------------------------------
local DEFAULT_COLORS = {
  col_accent     = 0x00B8EBFF,
  col_bg         = 0x101112FF,
  col_panel      = 0x232428FF,
  col_frame      = 0x2E2F34FF,
  col_text       = 0xE6E6E6FF,
  col_tile       = 0x232428FF,
  col_tile_hover = 0x2E2F34FF,
}

local DEFAULT_SETTINGS = {
  win_w = 1100, win_h = 760,
  open_at_mouse = true,
  font_size = 14,
  tile_width = 190,      -- minimum tile width; tiles stretch to fill the row
  tile_spacing = 14,
  image_aspect = 0.68,   -- image height / tile width
  label_lines = 3,
  tab_rows = 2,           -- rows of group tabs; groups that don't fit go in the "more" list
  image_style = 'blur',  -- 'blur': whole image centered over a blurred copy; 'fill': crop to fill
  show_type_badge = true,
  show_group_pill = true, -- small pill with the plugin's group (no pill = not grouped yet)
  close_after_insert = true,
  dock_id = 0,            -- 0 = floating; negative = REAPER docker (-1 is docker 1)
  float_after_insert = true,
  capture_on_add = true,
  capture_delay = 1.5,   -- seconds to wait for the plugin GUI before capturing
  capture_max_px = 640,  -- downscale captures (macOS) so the longest side is at most this
  capture_crop_top = 0,  -- extra pixels to cut from the top of captures
}
for k, v in pairs(DEFAULT_COLORS) do DEFAULT_SETTINGS[k] = v end

local settings = read_table(SETTINGS_FILE) or {}
for k, v in pairs(DEFAULT_SETTINGS) do
  if settings[k] == nil then settings[k] = v end
end
settings.image_fill = nil -- replaced by image_style in 0.2.0
-- 0.4.0: shared look with the other Hasy scripts. Values still on the old
-- defaults move to the new ones; anything you picked yourself is kept.
if (settings.style_rev or 0) < 1 then
  local old = { font_size = 15, col_frame = 0x2C2D31FF, col_text = 0xE4E4E4FF,
    col_tile = 0x2A2B2FFF, col_tile_hover = 0x36383DFF }
  for k, v in pairs(old) do
    -- colors can be saved as signed numbers, so compare the low 32 bits
    local cur = settings[k]
    if math.type(cur) == 'integer' and (cur & 0xFFFFFFFF) == (v & 0xFFFFFFFF) then
      settings[k] = DEFAULT_SETTINGS[k]
    end
  end
  settings.style_rev = 1
end
settings.pinned, settings.pin_x, settings.pin_y, settings.last_dock_id = nil, nil, nil, nil -- no longer used

local function save_settings() write_table(SETTINGS_FILE, settings) end

------------------------------------------------------------------------
-- Library (the plugins you added, groups, order)
------------------------------------------------------------------------
local lib = read_table(LIB_FILE) or {
  groups = { 'Compressor', 'Amps', 'Reverbs', 'Delays', 'Saturation', 'Drums' },
  plugins = {},
}
lib.groups = lib.groups or {}
lib.plugins = lib.plugins or {}

local lib_index = {}   -- full name -> plugin
local lib_version = 0  -- bumps on every change (used for cache keys)

local function fx_type(name) return name:match('^([^:]+):') or 'FX' end
local function default_label(name) return (name:gsub('^[^:]+:%s*', '')) end
local function shot_filename(p) return (p.name:gsub('[^%w%-_]+', '_')) .. '.png' end

local function prepare_plugin(p)
  p.groups = p.groups or {}
  if not p.label or p.label == '' then p.label = default_label(p.name) end
  p._type = fx_type(p.name)
  p._hay = (p.label .. ' ' .. p.name):lower()
end

local function reindex()
  lib_index = {}
  for _, p in ipairs(lib.plugins) do
    prepare_plugin(p)
    lib_index[p.name] = p
  end
end
reindex()

local function save_lib()
  lib_version = lib_version + 1
  write_table(LIB_FILE, lib)
end

local function has_group(p, g)
  for _, x in ipairs(p.groups) do if x == g then return true end end
  return false
end

local function toggle_group(p, g)
  for i, x in ipairs(p.groups) do
    if x == g then table.remove(p.groups, i) return end
  end
  p.groups[#p.groups + 1] = g
end

local function move_plugin(src_name, dst_name, after)
  local si
  for i, p in ipairs(lib.plugins) do if p.name == src_name then si = i break end end
  if not si then return end
  local moving = table.remove(lib.plugins, si)
  local di
  for i, p in ipairs(lib.plugins) do if p.name == dst_name then di = i break end end
  if not di then table.insert(lib.plugins, si, moving) return end
  table.insert(lib.plugins, after and di + 1 or di, moving)
  save_lib()
end

------------------------------------------------------------------------
-- Installed plugins (for the Add dialog)
------------------------------------------------------------------------
local installed -- lazily scanned

local function scan_installed()
  local list, i = {}, 0
  while true do
    local ok, name = r.EnumInstalledFX(i)
    if not ok then break end
    list[#list + 1] = { name = name, lname = name:lower(), type = fx_type(name) }
    i = i + 1
  end
  table.sort(list, function(a, b) return default_label(a.name):lower() < default_label(b.name):lower() end)
  return list
end

------------------------------------------------------------------------
-- ImGui context
------------------------------------------------------------------------
local ctx = ImGui.CreateContext(SCRIPT_NAME)
do -- we handle arrow keys ourselves
  local flags = ImGui.GetConfigVar(ctx, ImGui.ConfigVar_Flags)
  ImGui.SetConfigVar(ctx, ImGui.ConfigVar_Flags, flags & ~ImGui.ConfigFlags_NavEnableKeyboard)
end
local clipper = ImGui.CreateListClipper(ctx)
ImGui.Attach(ctx, clipper)

local state = {
  open = true,
  frame = 0,
  query = '',
  tab = nil,        -- current group name, nil = All
  sel = 1,          -- selected index in the filtered list
  show_sel = false, -- draw the selection ring only once the user picked a tile (click / arrows)
  cols = 1,
  scroll_to_sel = false,
  place_window = true,
  apply_size = false,
  refocus = false,
  dragging = nil,   -- tile being reordered (Cmd/Ctrl+drag)
  reorder_target = nil, -- { name, after } where the dragged tile would land
  track_drag = nil, -- plugin being dragged (plain drag) onto a track, item or group tab
  group_drag = nil, -- group tab being dragged to reorder groups
  modal_group_drag = nil, -- group row being dragged in the Edit groups dialog
  tab_rects = {},   -- group tab rects from this frame: { group, x1, y1, x2, y2 }
  win_rect = nil,
  toast = nil, toast_t = 0,
  add_query = '', add_type = 'All', add_hide = false, add_open = false, added_now = {}, add_sel = nil,
  group_edit = {}, new_group = '',
}

local function toast(msg)
  state.toast = msg
  state.toast_t = r.time_precise()
end

------------------------------------------------------------------------
-- Colors & theme
------------------------------------------------------------------------
local function unpack_col(c) return (c >> 24) & 0xFF, (c >> 16) & 0xFF, (c >> 8) & 0xFF, c & 0xFF end
local function pack_col(cr, cg, cb, ca) return ((cr & 0xFF) << 24) | ((cg & 0xFF) << 16) | ((cb & 0xFF) << 8) | (ca & 0xFF) end

local function with_alpha(c, a)
  local cr, cg, cb = unpack_col(c)
  return pack_col(cr, cg, cb, math.floor(a * 255 + 0.5))
end

local function lighten(c, amt)
  local cr, cg, cb, ca = unpack_col(c)
  local function f(v) return math.min(255, math.floor(v + (255 - v) * amt)) end
  return pack_col(f(cr), f(cg), f(cb), ca)
end

------------------------------------------------------------------------
-- Signature look (keep this block identical in every Hasy script)
------------------------------------------------------------------------
local THEME = {
  error     = 0xE0705AFF, -- errors, missing files, destructive actions
  star      = 0xF5C542FF, -- favorites
  on_accent = 0x101214FF, -- text drawn on an accent fill
}
-- Type scale, as multiples of the font size setting.
local FS = { tiny = 0.74, small = 0.82, body = 1, head = 1.2, display = 1.6 }
local function fs(mult) return math.floor(settings.font_size * mult + 0.5) end

local function push_theme()
  local s = settings
  local a, bg, fr, tx = s.col_accent, s.col_bg, s.col_frame, s.col_text
  local colors = {
    { ImGui.Col_WindowBg, bg },
    { ImGui.Col_ChildBg, 0 },
    { ImGui.Col_PopupBg, lighten(s.col_panel, 0.03) },
    { ImGui.Col_Text, tx },
    { ImGui.Col_TextDisabled, with_alpha(tx, 0.45) },
    { ImGui.Col_FrameBg, fr },
    { ImGui.Col_FrameBgHovered, lighten(fr, 0.06) },
    { ImGui.Col_FrameBgActive, lighten(fr, 0.10) },
    { ImGui.Col_Button, fr },
    { ImGui.Col_ButtonHovered, lighten(fr, 0.08) },
    { ImGui.Col_ButtonActive, with_alpha(a, 0.45) },
    { ImGui.Col_Header, with_alpha(a, 0.22) },
    { ImGui.Col_HeaderHovered, with_alpha(tx, 0.06) },
    { ImGui.Col_HeaderActive, with_alpha(a, 0.32) },
    { ImGui.Col_CheckMark, a },
    { ImGui.Col_SliderGrab, a },
    { ImGui.Col_SliderGrabActive, lighten(a, 0.2) },
    { ImGui.Col_Border, with_alpha(tx, 0.08) },
    { ImGui.Col_Separator, with_alpha(tx, 0.08) },
    { ImGui.Col_ScrollbarBg, 0 },
    { ImGui.Col_ScrollbarGrab, with_alpha(tx, 0.14) },
    { ImGui.Col_ScrollbarGrabHovered, with_alpha(tx, 0.24) },
    { ImGui.Col_ScrollbarGrabActive, with_alpha(tx, 0.34) },
    { ImGui.Col_TitleBg, bg },
    { ImGui.Col_TitleBgActive, lighten(bg, 0.04) },
    { ImGui.Col_TitleBgCollapsed, bg },
    { ImGui.Col_Tab, bg },
    { ImGui.Col_TabHovered, lighten(bg, 0.08) },
    { ImGui.Col_TabSelected, lighten(bg, 0.05) },
    { ImGui.Col_TableHeaderBg, 0 },
    { ImGui.Col_TableRowBg, 0 },
    { ImGui.Col_TableRowBgAlt, with_alpha(tx, 0.022) },
    { ImGui.Col_TableBorderLight, with_alpha(tx, 0.06) },
    { ImGui.Col_TableBorderStrong, with_alpha(tx, 0.08) },
    { ImGui.Col_ModalWindowDimBg, 0x00000080 },
    { ImGui.Col_TextSelectedBg, with_alpha(a, 0.35) },
    { ImGui.Col_DragDropTarget, a },
    { ImGui.Col_ResizeGrip, 0 },
    { ImGui.Col_ResizeGripHovered, with_alpha(a, 0.6) },
    { ImGui.Col_ResizeGripActive, a },
    { ImGui.Col_DockingPreview, with_alpha(a, 0.5) },
  }
  for _, c in ipairs(colors) do ImGui.PushStyleColor(ctx, c[1], c[2]) end
  local vars = {
    { ImGui.StyleVar_WindowRounding, 10 },
    { ImGui.StyleVar_ChildRounding, 8 },
    { ImGui.StyleVar_FrameRounding, 6 },
    { ImGui.StyleVar_PopupRounding, 8 },
    { ImGui.StyleVar_GrabRounding, 6 },
    { ImGui.StyleVar_ScrollbarRounding, 8 },
    { ImGui.StyleVar_ScrollbarSize, 10 },
    { ImGui.StyleVar_WindowPadding, 12, 12 },
    { ImGui.StyleVar_FramePadding, 10, 6 },
    { ImGui.StyleVar_ItemSpacing, 8, 8 },
    { ImGui.StyleVar_IndentSpacing, 14 },
    { ImGui.StyleVar_WindowBorderSize, 0 },
    { ImGui.StyleVar_PopupBorderSize, 1 },
  }
  for _, v in ipairs(vars) do ImGui.PushStyleVar(ctx, v[1], v[2], v[3]) end
  return #colors, #vars
end

------------------------------------------------------------------------
-- Screen geometry helpers
------------------------------------------------------------------------
-- Converts a native screen rect to ImGui coordinates (top-left origin on every OS).
local function native_rect_to_imgui(l, t, rr, b)
  local x1, y1 = ImGui.PointConvertNative(ctx, l, t, false)
  local x2, y2 = ImGui.PointConvertNative(ctx, rr, b, false)
  return math.min(x1, x2), math.min(y1, y2), math.max(x1, x2), math.max(y1, y2)
end

local function main_window_rect()
  if HAS_JS then
    local ok, l, t, rr, b = r.JS_Window_GetRect(r.GetMainHwnd())
    if ok then return native_rect_to_imgui(l, t, rr, b) end
  end
  local vp = ImGui.GetMainViewport(ctx)
  local x, y = ImGui.Viewport_GetWorkPos(vp)
  local w, h = ImGui.Viewport_GetWorkSize(vp)
  return x, y, x + w, y + h
end

------------------------------------------------------------------------
-- Inserting plugins
------------------------------------------------------------------------
local function target_tracks()
  local t = {}
  for i = 0, r.CountSelectedTracks2(0, true) - 1 do t[#t + 1] = r.GetSelectedTrack2(0, i, true) end
  if #t == 0 then
    local lt = r.GetLastTouchedTrack()
    if lt then t[1] = lt end
  end
  return t
end

local function selected_takes()
  local t = {}
  for i = 0, r.CountSelectedMediaItems(0) - 1 do
    local take = r.GetActiveTake(r.GetSelectedMediaItem(0, i))
    if take then t[#t + 1] = take end
  end
  return t
end

-- target: 'tracks' | 'takes' | 'master'
-- explicit: optional list of tracks (or takes) to use instead of the selection
local function insert_plugin(p, target, explicit)
  local count, first_tr, first_take, first_idx = 0, nil, nil, nil
  local had_targets = false
  r.Undo_BeginBlock()
  r.PreventUIRefresh(1)
  if target == 'takes' then
    for _, take in ipairs(explicit or selected_takes()) do
      had_targets = true
      local idx = r.TakeFX_AddByName(take, p.name, -1)
      if idx >= 0 then
        count = count + 1
        if not first_take then first_take, first_idx = take, idx end
      end
    end
  else
    local tracks = explicit or (target == 'master' and { r.GetMasterTrack(0) } or target_tracks())
    for _, tr in ipairs(tracks) do
      had_targets = true
      local idx = r.TrackFX_AddByName(tr, p.name, false, -1)
      if idx >= 0 then
        count = count + 1
        if not first_tr then first_tr, first_idx = tr, idx end
      end
    end
  end
  r.PreventUIRefresh(-1)
  r.Undo_EndBlock('Insert FX: ' .. p.label, -1)

  if count == 0 then
    if not had_targets then
      toast(target == 'takes' and 'No items selected.' or 'No track selected.')
    else
      toast('Could not load ' .. p.label .. '.')
    end
    return false
  end
  if settings.float_after_insert then
    if first_take then r.TakeFX_Show(first_take, first_idx, 3)
    elseif first_tr then r.TrackFX_Show(first_tr, first_idx, 3) end
  end
  return true
end

local function close_after_insert(ok)
  if ok and settings.close_after_insert and settings.dock_id == 0 and not ImGui.IsKeyDown(ctx, ImGui.Mod_Shift) then
    state.open = false
  end
end

local function activate_plugin(p)
  local alt = ImGui.IsKeyDown(ctx, ImGui.Mod_Alt)
  close_after_insert(insert_plugin(p, alt and 'takes' or 'tracks'))
end

------------------------------------------------------------------------
-- Drag a tile out of the picker onto a track or item
------------------------------------------------------------------------
local function track_display_name(tr)
  local num = r.GetMediaTrackInfo_Value(tr, 'IP_TRACKNUMBER')
  if num == -1 then return 'Master' end
  local _, name = r.GetSetMediaTrackInfo_String(tr, 'P_NAME', '', false)
  return ('Track %d'):format(math.floor(num)) .. (name ~= '' and (': ' .. name) or '')
end

-- What's under the mouse in REAPER (arrange items, TCP, MCP)? nil when over the picker.
local function drop_target_under_mouse()
  local mx, my = r.GetMousePosition()
  local ix, iy = ImGui.PointConvertNative(ctx, mx, my, false)
  local wr = state.win_rect
  if wr and ix >= wr[1] and ix <= wr[3] and iy >= wr[2] and iy <= wr[4] then return nil end
  local item, take = r.GetItemFromPoint(mx, my, false)
  if item then
    take = take or r.GetActiveTake(item)
    if take then
      local _, tname = r.GetSetMediaItemTakeInfo_String(take, 'P_NAME', '', false)
      return { kind = 'take', obj = take, label = 'Item: ' .. (tname ~= '' and tname or 'untitled') }
    end
  end
  local tr = r.GetTrackFromPoint(mx, my)
  if tr then return { kind = 'track', obj = tr, label = track_display_name(tr) } end
  return nil
end

local REMOVE_COLOR = THEME.error

-- Dropping a tile on a group tab adds it, or removes it if it's already in that group.
local function toggle_plugin_group(p, g)
  local removing = has_group(p, g)
  toggle_group(p, g)
  save_lib()
  toast(p.label .. (removing and ' removed from ' or ' added to ') .. g .. '.')
end

-- Group tab (recorded by draw_tabs this frame) under the mouse, if any.
local function group_tab_under_mouse()
  local mx, my = ImGui.GetMousePos(ctx)
  for _, t in ipairs(state.tab_rects or {}) do
    if mx >= t[2] and mx <= t[4] and my >= t[3] and my <= t[5] then return t[1] end
  end
end

local function handle_track_drag()
  local p = state.track_drag
  if not p then return end
  local group = group_tab_under_mouse()
  local target = not group and drop_target_under_mouse()
  -- the real OS button state is more reliable once the mouse has left our window
  local down = ImGui.IsMouseDown(ctx, 0)
  if r.JS_Mouse_GetState then down = (r.JS_Mouse_GetState(1) & 1) == 1 end
  if down then
    if ImGui.BeginTooltip(ctx) then
      ImGui.Text(ctx, p.label)
      if group then
        if has_group(p, group) then
          ImGui.TextColored(ctx, REMOVE_COLOR, '-> Remove from group: ' .. group)
        else
          ImGui.TextColored(ctx, settings.col_accent, '-> Add to group: ' .. group)
        end
      elseif target then
        ImGui.TextColored(ctx, settings.col_accent, '-> ' .. target.label)
      else
        ImGui.TextDisabled(ctx, 'Drop on a track, item or group')
      end
      ImGui.EndTooltip(ctx)
    end
    return
  end
  -- mouse released: drop
  state.track_drag = nil
  if group then
    toggle_plugin_group(p, group) -- the picker stays open
    return
  end
  if not target then return end
  local ok = insert_plugin(p, target.kind == 'take' and 'takes' or 'tracks', { target.obj })
  close_after_insert(ok)
end

------------------------------------------------------------------------
-- Images
------------------------------------------------------------------------
local img_cache = {}       -- path -> image | false
local loads_this_frame = 0
local MAX_LOADS_PER_FRAME = 4  -- keeps opening fast with many screenshots

local BLUR_DIR = SHOT_DIR .. '/blur'
r.RecursiveCreateDirectory(BLUR_DIR, 0)

local function shot_path(p) return p.shot and (SHOT_DIR .. '/' .. p.shot) end
local function blur_path(p) return p.shot and (BLUR_DIR .. '/' .. p.shot:gsub('%.%w+$', '') .. '.png') end

local function load_image(path)
  local img = img_cache[path]
  if img == nil then
    if loads_this_frame >= MAX_LOADS_PER_FRAME then return nil end
    loads_this_frame = loads_this_frame + 1
    local ok, res = false, nil
    if file_exists(path) then ok, res = pcall(ImGui.CreateImage, path) end
    if ok and res then
      ImGui.Attach(ctx, res)
      img_cache[path] = res
    else
      img_cache[path] = false
    end
    img = img_cache[path]
  end
  return img or nil
end

local function get_image(p)
  local path = shot_path(p)
  return path and load_image(path)
end

-- Makes a small, heavily blurred copy of a screenshot. It's drawn stretched
-- behind the screenshot; the GPU's smooth scaling finishes the blur.
local HAS_LICE = r.JS_LICE_LoadPNG ~= nil and r.JS_LICE_ScaledBlit ~= nil and r.JS_LICE_WritePNG ~= nil
local BLUR_SIZE = 40 -- longest side of the saved blur image

local function make_blur(src, dst)
  local bmp
  if src:lower():match('%.jpe?g$') then
    if r.JS_LICE_LoadJPG then bmp = r.JS_LICE_LoadJPG(src) end
  else
    bmp = r.JS_LICE_LoadPNG(src)
  end
  if not bmp then return false end
  local w, h = r.JS_LICE_GetWidth(bmp), r.JS_LICE_GetHeight(bmp)
  if w < 2 or h < 2 then r.JS_LICE_DestroyBitmap(bmp) return false end
  local sw, sh
  if w >= h then sw, sh = BLUR_SIZE, math.max(2, math.floor(BLUR_SIZE * h / w + 0.5))
  else sw, sh = math.max(2, math.floor(BLUR_SIZE * w / h + 0.5)), BLUR_SIZE end
  -- blur at 4x first so the final shrink doesn't pick random pixels
  local mw, mh = sw * 4, sh * 4
  local a, b = r.JS_LICE_CreateBitmap(true, mw, mh), r.JS_LICE_CreateBitmap(true, mw, mh)
  r.JS_LICE_ScaledBlit(a, 0, 0, mw, mh, bmp, 0, 0, w, h, 1, 'COPY')
  for _ = 1, 3 do
    r.JS_LICE_Blit(b, 0, 0, a, 0, 0, mw, mh, 1, 'BLUR')
    r.JS_LICE_Blit(a, 0, 0, b, 0, 0, mw, mh, 1, 'BLUR')
  end
  local small, tmp = r.JS_LICE_CreateBitmap(true, sw, sh), r.JS_LICE_CreateBitmap(true, sw, sh)
  r.JS_LICE_ScaledBlit(small, 0, 0, sw, sh, a, 0, 0, mw, mh, 1, 'COPY')
  for _ = 1, 3 do
    r.JS_LICE_Blit(tmp, 0, 0, small, 0, 0, sw, sh, 1, 'BLUR')
    r.JS_LICE_Blit(small, 0, 0, tmp, 0, 0, sw, sh, 1, 'BLUR')
  end
  local ok = r.JS_LICE_WritePNG(dst, small, false)
  for _, bm in ipairs({ bmp, a, b, small, tmp }) do r.JS_LICE_DestroyBitmap(bm) end
  return ok and file_exists(dst)
end

local blur_failed = {} -- path -> true, so a broken image isn't retried every frame

local function get_blur(p)
  local path = blur_path(p)
  if not path or not HAS_LICE then return nil end
  if img_cache[path] == nil and not blur_failed[path] and not file_exists(path) then
    -- making one takes a few ms: at most one per frame
    if loads_this_frame >= MAX_LOADS_PER_FRAME then return nil end
    loads_this_frame = loads_this_frame + 1
    if not make_blur(shot_path(p), path) then blur_failed[path] = true return nil end
  end
  return load_image(path)
end

local function forget_path(path)
  local img = img_cache[path]
  if img then ImGui.Detach(ctx, img) end
  img_cache[path] = nil
end

local function forget_image(p)
  local path = shot_path(p)
  if not path then return end
  forget_path(path)
  local bpath = blur_path(p)
  forget_path(bpath)
  blur_failed[bpath] = nil
  os.remove(bpath) -- remade from the new screenshot when next drawn
end

local function clear_image(p)
  forget_image(p)
  local path = shot_path(p)
  if path then os.remove(path) end
  p.shot = nil
  save_lib()
end

local function set_image_from_file(p)
  local ok, src = r.GetUserFileNameForRead('', 'Choose an image for ' .. p.label, '*.png;*.jpg;*.jpeg')
  if not ok or src == '' then return end
  local ext = (src:match('%.(%w+)$') or 'png'):lower()
  if ext == 'jpeg' then ext = 'jpg' end
  local fname = shot_filename(p):gsub('%.png$', '') .. '.' .. ext
  forget_image(p)
  if p.shot and p.shot ~= fname then os.remove(SHOT_DIR .. '/' .. p.shot) end
  if copy_file(src, SHOT_DIR .. '/' .. fname) then
    p.shot = fname
    save_lib()
  else
    toast('Could not copy the image.')
  end
end

------------------------------------------------------------------------
-- Library editing
------------------------------------------------------------------------
local function add_plugin(name)
  if lib_index[name] then return lib_index[name] end
  local p = { name = name, groups = state.tab and { state.tab } or {} }
  -- reuse an existing screenshot from an earlier time this plugin was in the library
  if file_exists(SHOT_DIR .. '/' .. shot_filename(p)) then p.shot = shot_filename(p) end
  prepare_plugin(p)
  lib.plugins[#lib.plugins + 1] = p
  lib_index[name] = p
  state.added_now[#state.added_now + 1] = name
  save_lib()
  return p
end

local function remove_plugin(p)
  for i, x in ipairs(lib.plugins) do
    if x == p then table.remove(lib.plugins, i) break end
  end
  lib_index[p.name] = nil
  forget_image(p)
  save_lib()
end

local function trim(s) return (s:gsub('^%s+', ''):gsub('%s+$', '')) end

local function group_exists(name)
  for _, g in ipairs(lib.groups) do if g:lower() == name:lower() then return true end end
  return false
end

local function rename_group(i, new_name)
  new_name = trim(new_name)
  local old = lib.groups[i]
  if new_name == '' or new_name == old then return end
  if group_exists(new_name) and new_name:lower() ~= old:lower() then
    toast('A group named "' .. new_name .. '" already exists.')
    return
  end
  lib.groups[i] = new_name
  for _, p in ipairs(lib.plugins) do
    for j, g in ipairs(p.groups) do if g == old then p.groups[j] = new_name end end
  end
  if state.tab == old then state.tab = new_name end
  save_lib()
end

-- Moves group `name` next to group `target` (before it, or after it if `after`).
local function move_group(name, target, after)
  if name == target then return end
  local si
  for i, g in ipairs(lib.groups) do if g == name then si = i break end end
  if not si then return end
  table.remove(lib.groups, si)
  local ti
  for i, g in ipairs(lib.groups) do if g == target then ti = i break end end
  if not ti then table.insert(lib.groups, si, name) return end
  table.insert(lib.groups, after and ti + 1 or ti, name)
  save_lib()
end

local function delete_group(i)
  local old = table.remove(lib.groups, i)
  for _, p in ipairs(lib.plugins) do
    for j = #p.groups, 1, -1 do if p.groups[j] == old then table.remove(p.groups, j) end end
  end
  if state.tab == old then state.tab = nil end
  save_lib()
end

------------------------------------------------------------------------
-- Screenshot capture
------------------------------------------------------------------------
local cap = nil -- active capture job

-- The floating FX window contains REAPER's header (presets, I/O...) plus the
-- plugin's own view. Use the largest child that is clearly smaller than the
-- window: that's the plugin GUI.
local function find_plugin_view(hwnd)
  local _, wl, wt, wr, wb = r.JS_Window_GetClientRect(hwnd)
  local win_area = math.abs((wr - wl) * (wb - wt))
  local _, list = r.JS_Window_ListAllChild(hwnd)
  local best, best_area = nil, 0
  if list and list ~= '' then
    for addr in list:gmatch('[^,]+') do
      local child = r.JS_Window_HandleFromAddress(tonumber(addr))
      if child and r.JS_Window_IsVisible(child) then
        local _, l, t, rr, b = r.JS_Window_GetClientRect(child)
        local area = math.abs((rr - l) * (b - t))
        if area > best_area and area < win_area * 0.98 then best, best_area = child, area end
      end
    end
  end
  if best and best_area > win_area * 0.3 then return best end
  return hwnd
end

-- True when a saved capture is (almost) a single flat color: the plugin hadn't
-- drawn its interface yet, or the GPU-drawn view couldn't be read.
local function image_looks_blank(path)
  if not (r.JS_LICE_LoadPNG and r.JS_LICE_GetPixel) then return false end
  local bmp = r.JS_LICE_LoadPNG(path)
  if not bmp then return false end
  local w, h = r.JS_LICE_GetWidth(bmp), r.JS_LICE_GetHeight(bmp)
  local lo, hi = 255, 0
  local N = 14
  for i = 1, N do
    for j = 1, N do
      local px = r.JS_LICE_GetPixel(bmp, math.floor(w * i / (N + 1)), math.floor(h * j / (N + 1)))
      local lum = (((px >> 16) & 0xFF) * 3 + ((px >> 8) & 0xFF) * 6 + (px & 0xFF)) // 10
      if lum < lo then lo = lum end
      if lum > hi then hi = lum end
    end
  end
  r.JS_LICE_DestroyBitmap(bmp)
  return hi - lo < 10
end

-- Moves the plugin window to the middle of REAPER's screen and in front of
-- other windows, so nothing covers it or pushes it off screen during the shot.
local function bring_into_view(hwnd)
  if IS_MAC then return end -- macOS captures the window itself, wherever it is
  if not (r.JS_Window_GetRect and r.JS_Window_Move and r.JS_Window_GetViewportFromRect) then return end
  local ok, l, t, rr, b = r.JS_Window_GetRect(hwnd)
  local ok2, ml, mt, mr, mb = r.JS_Window_GetRect(r.GetMainHwnd())
  if not (ok and ok2) then return end
  local vl, vt, vr, vb = r.JS_Window_GetViewportFromRect(ml, mt, mr, mb, true)
  if not vb then return end
  local w, h = math.abs(rr - l), math.abs(b - t)
  local x0, x1 = math.min(vl, vr), math.max(vl, vr)
  local y0, y1 = math.min(vt, vb), math.max(vt, vb)
  local x = math.max(x0, x0 + ((x1 - x0) - w) // 2)
  local y = y0 + ((y1 - y0) - h) // 2
  if IS_MAC then
    y = math.min(y, y1 - h) -- macOS positions by the bottom edge: keep the title bar on screen
  else
    y = math.max(y, y0)
  end
  r.JS_Window_Move(hwnd, math.floor(x), math.floor(y))
  if r.JS_Window_SetZOrder then r.JS_Window_SetZOrder(hwnd, 'TOP') end
end

local function view_rect(hwnd)
  local _, l, t, rr, b = r.JS_Window_GetClientRect(find_plugin_view(hwnd))
  return l, t, rr, b
end

-- Capture log: every step of the last capture run, to see what went wrong.
local CAPTURE_LOG = DATA_DIR .. '/capture_log.txt'
local function cap_log(fmt, ...)
  local f = io.open(CAPTURE_LOG, 'a')
  if not f then return end
  f:write(os.date('%H:%M:%S  '), select('#', ...) > 0 and fmt:format(...) or fmt, '\n')
  f:close()
end

-- macOS: the plugin window is captured on its own by its system window
-- number, so whatever is in front of it (or where it is on screen) doesn't
-- matter. To find that number, the window briefly gets a unique title.
local FIND_WINDOW_JS = [[
ObjC.import('CoreGraphics');
function run(argv) {
  var token = argv[0] || '', w = +argv[1], h = +argv[2];
  var list = ObjC.deepUnwrap(ObjC.castRefToObject($.CGWindowListCopyWindowInfo(0, 0)));
  var size_match = null, size_match_hidden = null;
  for (var i = 0; i < list.length; i++) {
    var win = list[i], b = win.kCGWindowBounds;
    // REAPER's floating windows (FX windows included) sit on raised layers (1, 3...)
    if (!b || win.kCGWindowLayer < 0 || win.kCGWindowLayer > 20) continue;
    if (token !== '' && win.kCGWindowName === token)
      return [win.kCGWindowNumber, b.Width, b.Height, 'name'].join(' ');
    // window titles can't be read without Screen Recording permission:
    // then take REAPER's frontmost window of the right size (visible ones first)
    if (String(win.kCGWindowOwnerName).indexOf('REAPER') >= 0
        && Math.abs(b.Width - w) <= 2 && b.Height >= h - 2 && b.Height - h <= 80) {
      if (win.kCGWindowIsOnscreen) { if (!size_match) size_match = win; }
      else if (!size_match_hidden) size_match_hidden = win;
    }
  }
  size_match = size_match || size_match_hidden;
  if (size_match) {
    var sb = size_match.kCGWindowBounds;
    return [size_match.kCGWindowNumber, sb.Width, sb.Height, 'size'].join(' ');
  }
  // nothing matched: list REAPER's windows for the capture log
  return 'none. REAPER windows: ' + list.filter(function (w) {
    return String(w.kCGWindowOwnerName).indexOf('REAPER') >= 0 && w.kCGWindowBounds;
  }).map(function (w) {
    var b = w.kCGWindowBounds;
    return '[' + (w.kCGWindowName || '') + '] ' + b.Width + 'x' + b.Height + ' layer ' + w.kCGWindowLayer;
  }).join('; ');
}
]]
local FIND_WINDOW_FILE = DATA_DIR .. '/find_window.js'

local function shell_quote(str) return "'" .. tostring(str):gsub("'", "'\\''") .. "'" end

local function rect_size(l, t, rr, b) return math.abs(rr - l), math.abs(b - t) end

-- returns window number, width and height in points
local find_window_written = false

local function capture_token() return ('PluginPickerCapture%d'):format(math.random(100000000, 999999999)) end

-- token: a unique title the window already has (set a few frames earlier so
-- macOS has passed it on); without one, it's set and restored right here
local function mac_window_id(hwnd, token)
  if not find_window_written then -- (re)write once per session so updates apply
    local f = io.open(FIND_WINDOW_FILE, 'w')
    if not f then cap_log('cannot write %s', FIND_WINDOW_FILE) return nil end
    f:write(FIND_WINDOW_JS)
    f:close()
    find_window_written = true
  end
  local _, cl, ct, cr, cb = r.JS_Window_GetClientRect(hwnd)
  local cw, ch = rect_size(cl, ct, cr, cb)
  local old_title
  if not token then
    old_title = r.JS_Window_GetTitle and r.JS_Window_GetTitle(hwnd) or ''
    token = capture_token()
    if r.JS_Window_SetTitle then r.JS_Window_SetTitle(hwnd, token) end
  end
  local cmd = ('/usr/bin/osascript -l JavaScript %s %s %d %d 2>&1'):format(
    shell_quote(FIND_WINDOW_FILE), shell_quote(token), math.floor(cw), math.floor(ch))
  local pipe = io.popen(cmd)
  local out = pipe and pipe:read('*a') or ''
  if pipe then pipe:close() end
  if old_title and r.JS_Window_SetTitle then r.JS_Window_SetTitle(hwnd, old_title) end
  cap_log('find window (client %dx%d): %s', cw, ch, (out:gsub('%s+$', '')))
  local id, ww, wh, how = out:match('^(%d+) (%S+) (%S+) (%a+)')
  if not id then return nil end
  return id, tonumber(ww), tonumber(wh), how
end

-- Captures the plugin window by number, then cuts out the plugin's own view.
-- Everything is measured inside the window: no screen positions involved.
local function mac_capture_window(hwnd, view, path, crop_top, token)
  if not (HAS_LICE and r.JS_LICE_Blit) then
    cap_log('js_ReaScriptAPI image functions missing')
    return false
  end
  local id, ww, wh = mac_window_id(hwnd, token)
  if not id or not ww or ww <= 0 then return false end
  local tmp = path:gsub('%.png$', '') .. '.window.png'
  os.remove(tmp)
  os.execute(('/usr/sbin/screencapture -x -o -t png -l%s %s'):format(id, shell_quote(tmp)))
  local bmp = file_exists(tmp) and r.JS_LICE_LoadPNG(tmp)
  os.remove(tmp)
  if not bmp then
    cap_log('screencapture of window %s gave no image (Screen Recording permission?)', id)
    return false
  end
  local iw, ih = r.JS_LICE_GetWidth(bmp), r.JS_LICE_GetHeight(bmp)
  local scale = iw / ww -- 2 on Retina screens

  -- the window's content area sits below the title bar; the plugin view is
  -- somewhere inside the content area (below REAPER's preset/IO bar)
  local _, cl, ct, cr, cb = r.JS_Window_GetClientRect(hwnd)
  local _, vl, vt, vr, vb = r.JS_Window_GetClientRect(view)
  local cw, ch = rect_size(cl, ct, cr, cb)
  local vw, vh = rect_size(vl, vt, vr, vb)
  local off_x = math.min(vl, vr) - math.min(cl, cr)
  local off_y = IS_MAC and (math.max(ct, cb) - math.max(vt, vb)) -- y points up on macOS
    or (math.min(vt, vb) - math.min(ct, cb))
  -- Some plugin views (Melodyne...) report their position flipped: the "top"
  -- is really the bottom edge. Then the view seems to stick out of the window
  -- by its own height; shift it back.
  if off_y > ch - vh + 2 and off_y - vh >= -2 then
    cap_log('view position looks flipped (%g); using %g', off_y, off_y - vh)
    off_y = off_y - vh
  end
  -- still outside the window: use the whole content area instead of failing
  if off_x < -2 or off_y < -2 or off_x + vw > cw + 2 or off_y + vh > ch + 2 then
    cap_log('view position %g,%g doesn\'t fit the window; using the whole content area', off_x, off_y)
    off_x, off_y, vw, vh = 0, 0, cw, ch
  end
  local title_h = math.max(0, wh - ch)
  local ox = math.floor((off_x) * scale + 0.5)
  local oy = math.floor((title_h + off_y + crop_top) * scale + 0.5)
  local w = math.floor(vw * scale + 0.5)
  local h = math.floor((vh - crop_top) * scale + 0.5)
  cap_log('image %dx%d scale %.2f | window %gx%g content %gx%g | view %gx%g at %g,%g | title %g | crop %d,%d %dx%d',
    iw, ih, scale, ww, wh, cw, ch, vw, vh, off_x, off_y, title_h, ox, oy, w, h)
  ox, oy = math.max(0, ox), math.max(0, oy)
  w, h = math.min(iw - ox, w), math.min(ih - oy, h)
  local ok = false
  if w >= 10 and h >= 10 then
    local out = r.JS_LICE_CreateBitmap(true, w, h)
    r.JS_LICE_Blit(out, 0, 0, bmp, ox, oy, w, h, 1, 'COPY')
    ok = r.JS_LICE_WritePNG(path, out, false) and file_exists(path)
    r.JS_LICE_DestroyBitmap(out)
  else
    cap_log('crop area too small')
  end
  r.JS_LICE_DestroyBitmap(bmp)
  return ok
end

local function capture_window(hwnd, path, token)
  local view = find_plugin_view(hwnd)
  local crop = math.floor(settings.capture_crop_top)
  os.remove(path)
  if IS_MAC then
    -- only the plugin window itself: never a screen area, which can show
    -- whatever happens to be there (the Dock, REAPER's transport...)
    if not mac_capture_window(hwnd, view, path, crop, token) then return false end
    if settings.capture_max_px > 0 then
      os.execute(('/usr/bin/sips -Z %d "%s" >/dev/null 2>&1'):format(math.floor(settings.capture_max_px), path))
    end
    return true
  end
  -- Windows / Linux: read the window through GDI
  local _, l, t, rr, b = r.JS_Window_GetClientRect(view)
  local w, h = rr - l, b - t - crop
  if w < 10 or h < 10 then return false end
  local src_dc = r.JS_GDI_GetClientDC(view)
  local bmp = r.JS_LICE_CreateBitmap(true, w, h)
  r.JS_GDI_Blit(r.JS_LICE_GetDC(bmp), 0, 0, src_dc, 0, crop, w, h)
  r.JS_GDI_ReleaseDC(view, src_dc)
  r.JS_LICE_WritePNG(path, bmp, false)
  -- GPU-drawn plugin views often read back black through the window; grab the screen instead
  if image_looks_blank(path) and r.JS_GDI_GetScreenDC then
    local screen_dc = r.JS_GDI_GetScreenDC()
    r.JS_GDI_Blit(r.JS_LICE_GetDC(bmp), 0, 0, screen_dc, l, t + crop, w, h)
    r.JS_GDI_ReleaseDC(nil, screen_dc)
    r.JS_LICE_WritePNG(path, bmp, false)
  end
  r.JS_LICE_DestroyBitmap(bmp)
  return file_exists(path)
end

-- mode: 'auto' (timed) or 'manual' (you set up the window, then click Capture)
local function capture_start(plugins, mode)
  if not HAS_JS then
    toast('Screenshots need js_ReaScriptAPI (install it with ReaPack).')
    return
  end
  if #plugins == 0 then toast('Nothing to capture.') return end
  local queue = {}
  for i, p in ipairs(plugins) do queue[i] = p end
  os.remove(CAPTURE_LOG)
  cap_log('Plugin Picker %s on %s, %d plugin(s), %s', VERSION, OS, #queue, mode)
  cap = { queue = queue, mode = mode, total = #queue, done = 0, failed = {}, hide_frames = 0 }
end

local function capture_close_current()
  local cur = cap and cap.cur
  if cur and cur.tr and r.ValidatePtr2(0, cur.tr, 'MediaTrack*') then
    r.TrackFX_Show(cur.tr, cur.fx, 2)
    r.DeleteTrack(cur.tr)
  end
  if cap then cap.cur = nil end
end

local function capture_open_next()
  local p = table.remove(cap.queue, 1)
  r.PreventUIRefresh(1)
  local idx = r.CountTracks(0)
  r.InsertTrackAtIndex(idx, false)
  local tr = r.GetTrack(0, idx)
  r.GetSetMediaTrackInfo_String(tr, 'P_NAME', '__PluginPicker_capture__', true)
  r.SetMediaTrackInfo_Value(tr, 'B_SHOWINTCP', 0)
  r.SetMediaTrackInfo_Value(tr, 'B_SHOWINMIXER', 0)
  r.PreventUIRefresh(-1)
  r.TrackList_AdjustWindows(false)
  local fx = r.TrackFX_AddByName(tr, p.name, false, -1)
  if fx < 0 then
    r.DeleteTrack(tr)
    cap.failed[#cap.failed + 1] = p.label
    cap.done = cap.done + 1
    return
  end
  r.TrackFX_Show(tr, fx, 3)
  cap.cur = { p = p, tr = tr, fx = fx, t0 = r.time_precise() }
  cap_log('-- %s', p.name)
end

local function capture_finish()
  local msg
  if cap.cancelled then
    msg = 'Capture cancelled.'
  elseif #cap.failed > 0 then
    msg = ('Captured %d of %d. Failed: %s'):format(cap.total - #cap.failed, cap.total, table.concat(cap.failed, ', '))
  else
    msg = cap.total == 1 and 'Screenshot captured.' or ('Captured %d screenshots.'):format(cap.total)
  end
  cap = nil
  state.refocus = true
  toast(msg)
end

local function capture_fail_current(reason)
  cap_log('failed: %s', reason or '?')
  cap.failed[#cap.failed + 1] = cap.cur.p.label .. (reason and (' (' .. reason .. ')') or '')
  capture_close_current()
  cap.done = cap.done + 1
end

local STABLE_TIME = 0.6          -- view size must hold this long before capturing
local BLANK_RETRY_TIMEOUT = 12   -- keep retrying blank captures for this long

local function process_capture()
  if not cap then return end
  if cap.cancel then
    capture_close_current()
    cap.cancelled = true
    capture_finish()
    return
  end
  if not cap.cur then
    if #cap.queue == 0 then capture_finish() return end
    capture_open_next()
    return
  end
  local cur = cap.cur
  if cap.skip then
    cap.skip = false
    capture_fail_current('skipped')
    return
  end
  local hwnd = r.TrackFX_GetFloatingWindow(cur.tr, cur.fx)
  local now = r.time_precise()
  if not hwnd then
    if now - cur.t0 > 10 then capture_fail_current('no window') end
    return
  end
  if not cur.t_win then
    cur.t_win = now
    bring_into_view(hwnd)
  end

  if not cur.shooting then
    -- some plugins (Waves...) load their interface late and resize the window:
    -- only shoot once the view has kept the same size for a moment
    local l, t, rr, b = view_rect(hwnd)
    local key = ('%d,%d,%d,%d'):format(l, t, rr, b)
    if key ~= cur.rect_key then cur.rect_key, cur.stable_since = key, now end
    local ready
    if cap.mode == 'auto' then
      ready = now - cur.t_win >= settings.capture_delay
        and now - cur.stable_since >= STABLE_TIME
        and now >= (cur.retry_at or 0)
    else
      ready = cap.request
    end
    if ready then
      cap.request = false
      cur.shooting = true
      if r.JS_Window_SetZOrder then r.JS_Window_SetZOrder(hwnd, 'TOP') end
      cap.hide_frames = 3 -- hide our status window so it can't end up in the shot
      -- macOS: give the window a unique title now, so it can be found by name at the shot
      if IS_MAC and r.JS_Window_SetTitle and r.JS_Window_GetTitle then
        cur.old_title = r.JS_Window_GetTitle(hwnd)
        cur.token = capture_token()
        r.JS_Window_SetTitle(hwnd, cur.token)
      end
    end
    return
  end

  cap.hide_frames = cap.hide_frames - 1
  if cap.hide_frames > 0 then return end
  local fname = shot_filename(cur.p)
  local path = SHOT_DIR .. '/' .. fname
  forget_image(cur.p)
  local captured = capture_window(hwnd, path, cur.token)
  if cur.token then
    r.JS_Window_SetTitle(hwnd, cur.old_title or '')
    cur.token, cur.old_title = nil, nil
  end
  if captured then
    -- still blank? the interface probably hasn't finished drawing: try again shortly
    if cap.mode == 'auto' and image_looks_blank(path) and now - cur.t_win < BLANK_RETRY_TIMEOUT then
      cap_log('image looks blank, retrying')
      cur.shooting = false
      cur.retry_at = now + 1
      return
    end
    cur.p.shot = fname
    save_lib()
    cap_log('saved %s', fname)
    if image_looks_blank(path) then
      cap.failed[#cap.failed + 1] = cur.p.label .. ' (looks blank, try a manual capture)'
    end
    capture_close_current()
    cap.done = cap.done + 1
  else
    capture_fail_current('could not capture the window, see capture_log.txt')
  end
end

local function draw_capture_ui()
  local bx, _, _, by = main_window_rect()
  ImGui.SetNextWindowPos(ctx, bx + 24, by - 24, ImGui.Cond_Always, 0, 1)
  local hidden = cap.hide_frames > 0
  local flags = ImGui.WindowFlags_AlwaysAutoResize | ImGui.WindowFlags_NoTitleBar | ImGui.WindowFlags_NoDocking
    | ImGui.WindowFlags_NoSavedSettings | ImGui.WindowFlags_NoCollapse
  if hidden then flags = flags | ImGui.WindowFlags_NoBackground | ImGui.WindowFlags_NoInputs end
  local visible = ImGui.Begin(ctx, 'Plugin Picker capture', nil, flags)
  if visible and not hidden then
    local cur = cap.cur
    ImGui.Text(ctx, ('Capturing screenshot %d of %d'):format(math.min(cap.done + 1, cap.total), cap.total))
    if cur then ImGui.TextColored(ctx, settings.col_accent, cur.p.label) end
    if cap.mode == 'manual' and cur then
      ImGui.TextDisabled(ctx, 'Resize the plugin window or pick a preset, then click Capture.')
      if ImGui.Button(ctx, 'Capture') then cap.request = true end
      ImGui.SameLine(ctx)
      if ImGui.Button(ctx, 'Skip') then cap.skip = true end
      ImGui.SameLine(ctx)
    end
    if ImGui.Button(ctx, 'Cancel') then cap.cancel = true end
  end
  if visible then ImGui.End(ctx) end -- ReaImGui: End only when Begin returned true
end

------------------------------------------------------------------------
-- Filtering
------------------------------------------------------------------------
local function group_key(g) return (g:lower():gsub('%s+', '')) end

local function compute_filtered()
  local gfilter, tokens = nil, {}
  for w in state.query:lower():gmatch('%S+') do
    if w:sub(1, 1) == '!' then gfilter = w:sub(2) else tokens[#tokens + 1] = w end
  end
  local out = {}
  for _, p in ipairs(lib.plugins) do
    local ok = not state.tab or has_group(p, state.tab)
    if ok and gfilter and gfilter ~= '' then
      ok = false
      for _, g in ipairs(p.groups) do
        if group_key(g):sub(1, #gfilter) == gfilter then ok = true break end
      end
    end
    if ok then
      for _, t in ipairs(tokens) do
        if not p._hay:find(t, 1, true) then ok = false break end
      end
    end
    if ok then out[#out + 1] = p end
  end
  return out
end

local function cycle_tab(dir)
  local n = #lib.groups
  if n == 0 then return end
  local cur = 0
  for i, g in ipairs(lib.groups) do if g == state.tab then cur = i end end
  cur = (cur + dir) % (n + 1)
  state.tab = cur == 0 and nil or lib.groups[cur]
  state.sel, state.show_sel = 1, false
end

------------------------------------------------------------------------
-- Tile drawing
------------------------------------------------------------------------
local wrap_cache = {}

local function wrap_label(text, max_w, max_lines)
  local key = text .. '\0' .. math.floor(max_w) .. '\0' .. settings.font_size .. '\0' .. max_lines
  local cached = wrap_cache[key]
  if cached then return cached end
  local lines, cur = {}, ''
  local function fits(s) return ImGui.CalcTextSize(ctx, s) <= max_w end
  for word in text:gmatch('%S+') do
    local try = cur == '' and word or (cur .. ' ' .. word)
    if fits(try) then
      cur = try
    else
      if cur ~= '' then lines[#lines + 1] = cur end
      cur = word
      while not fits(cur) and #cur > 1 do -- hard-split very long words
        local n = #cur - 1
        while n > 1 and not fits(cur:sub(1, n)) do n = n - 1 end
        lines[#lines + 1] = cur:sub(1, n)
        cur = cur:sub(n + 1)
      end
    end
  end
  if cur ~= '' then lines[#lines + 1] = cur end
  if #lines > max_lines then
    local last = lines[max_lines]
    while #last > 1 and not fits(last .. '...') do last = last:sub(1, -2) end
    lines[max_lines] = last .. '...'
    for i = #lines, max_lines + 1, -1 do lines[i] = nil end
  end
  wrap_cache[key] = lines
  return lines
end

local function draw_image(dl, p, img, x1, y1, x2, y2)
  local iw, ih = ImGui.Image_GetSize(img)
  if iw <= 0 or ih <= 0 then return false end
  local bw, bh = x2 - x1, y2 - y1
  local img_ar, box_ar = iw / ih, bw / bh
  local TOP = ImGui.DrawFlags_RoundCornersTop
  if settings.image_style == 'fill' then
    local u0, v0, u1, v1 = 0, 0, 1, 1
    if img_ar > box_ar then -- wider than the box: crop the sides
      local frac = box_ar / img_ar
      u0 = (1 - frac) / 2; u1 = u0 + frac
    else -- taller: keep the top (where most plugin headers are)
      v1 = img_ar / box_ar
    end
    ImGui.DrawList_AddImageRounded(dl, img, x1, y1, x2, y2, u0, v0, u1, v1, 0xFFFFFFFF, 8, TOP)
    return true
  end

  -- background: a blurred copy of the screenshot, cropped to fill the area and darkened
  local blur = get_blur(p)
  if blur then
    local u0, v0, u1, v1 = 0, 0, 1, 1
    if img_ar > box_ar then
      local frac = box_ar / img_ar
      u0 = (1 - frac) / 2; u1 = u0 + frac
    else
      local frac = img_ar / box_ar
      v0 = (1 - frac) / 2; v1 = v0 + frac
    end
    ImGui.DrawList_AddImageRounded(dl, blur, x1, y1, x2, y2, u0, v0, u1, v1, 0xFFFFFFFF, 8, TOP)
    ImGui.DrawList_AddRectFilled(dl, x1, y1, x2, y2, 0x00000059, 8, TOP)
  else
    ImGui.DrawList_AddRectFilled(dl, x1, y1, x2, y2, 0x00000040, 8, TOP)
  end

  -- the whole screenshot, centered, with a soft shadow
  local pad = math.max(4, math.floor(math.min(bw, bh) * 0.06))
  local aw, ah = bw - pad * 2, bh - pad * 2
  if aw < 4 or ah < 4 then return true end
  local w, h
  if img_ar > aw / ah then w, h = aw, aw / img_ar else w, h = ah * img_ar, ah end
  local ox, oy = x1 + (bw - w) / 2, y1 + (bh - h) / 2
  for k = 3, 1, -1 do
    ImGui.DrawList_AddRectFilled(dl, ox - k, oy - k + 2, ox + w + k, oy + h + k + 2, 0x00000022, 4 + k)
  end
  ImGui.DrawList_AddImageRounded(dl, img, ox, oy, ox + w, oy + h, 0, 0, 1, 1, 0xFFFFFFFF, 3)
  return true
end

local function draw_tile_menu(p)
  ImGui.TextDisabled(ctx, p.name)
  ImGui.Separator(ctx)
  if ImGui.MenuItem(ctx, 'Insert on selected tracks') then insert_plugin(p, 'tracks') end
  if ImGui.MenuItem(ctx, 'Insert on selected items (take FX)') then insert_plugin(p, 'takes') end
  if ImGui.MenuItem(ctx, 'Insert on master track') then insert_plugin(p, 'master') end
  ImGui.Separator(ctx)
  if ImGui.BeginMenu(ctx, 'Groups') then
    for _, g in ipairs(lib.groups) do
      if ImGui.MenuItem(ctx, g, nil, has_group(p, g)) then
        toggle_group(p, g)
        save_lib()
      end
    end
    if #lib.groups > 0 then ImGui.Separator(ctx) end
    if ImGui.MenuItem(ctx, 'Edit groups...') then state.open_groups = true end
    ImGui.EndMenu(ctx)
  end
  if ImGui.MenuItem(ctx, 'Rename...') then
    state.rename_p, state.rename_text, state.open_rename = p, p.label, true
  end
  ImGui.Separator(ctx)
  if ImGui.MenuItem(ctx, 'Capture screenshot', nil, false, HAS_JS) then capture_start({ p }, 'auto') end
  if ImGui.MenuItem(ctx, 'Capture screenshot manually...', nil, false, HAS_JS) then capture_start({ p }, 'manual') end
  if ImGui.MenuItem(ctx, 'Set image from file...') then set_image_from_file(p) end
  if ImGui.MenuItem(ctx, 'Remove image', nil, false, p.shot ~= nil) then clear_image(p) end
  ImGui.Separator(ctx)
  if ImGui.MenuItem(ctx, 'Remove from picker') then remove_plugin(p) end
end

local function draw_tile(dl, p, i, x, y, w, img_h, h, line_h)
  local s = settings
  ImGui.PushID(ctx, p.name)
  ImGui.SetCursorScreenPos(ctx, x, y)
  local clicked = ImGui.InvisibleButton(ctx, '##tile', w, h)
  local hovered = ImGui.IsItemHovered(ctx)
  local reorder_mod = ImGui.IsKeyDown(ctx, ImGui.Mod_Ctrl) -- Cmd on macOS

  -- plain drag starts a drag out onto a track or item
  if ImGui.IsItemActive(ctx) and not reorder_mod and not state.dragging and ImGui.IsMouseDragging(ctx, 0) then
    state.track_drag = p
  end

  -- single click selects, double-click inserts (a stray click can't add a plugin)
  if clicked and not reorder_mod and not state.track_drag then state.sel, state.show_sel = i, true end
  if hovered and not reorder_mod and not state.track_drag and ImGui.IsMouseDoubleClicked(ctx, ImGui.MouseButton_Left) then
    state.sel = i
    activate_plugin(p)
  end
  if ImGui.BeginPopupContextItem(ctx, '##menu') then
    state.sel = i
    draw_tile_menu(p)
    ImGui.EndPopup(ctx)
  end

  -- Cmd/Ctrl + drag to reorder (or drop onto a group tab)
  if not state.track_drag and (reorder_mod or state.dragging == p.name) and ImGui.BeginDragDropSource(ctx) then
    state.dragging = p.name
    ImGui.SetDragDropPayload(ctx, 'PP_TILE', p.name)
    ImGui.Text(ctx, p.label)
    ImGui.EndDragDropSource(ctx)
  end
  -- (the drop position is worked out from the mouse in draw_grid, see draw_reorder_marker)
  if hovered and not state.dragging and not state.track_drag then
    ImGui.SetItemTooltip(ctx, p.name .. (#p.groups > 0 and ('\nGroups: ' .. table.concat(p.groups, ', ')) or ''))
  end

  -- background
  ImGui.DrawList_AddRectFilled(dl, x, y, x + w, y + h, hovered and s.col_tile_hover or s.col_tile, 8)

  -- image
  local ix2, iy2 = x + w, y + img_h
  local img = get_image(p)
  if not (img and draw_image(dl, p, img, x, y, ix2, iy2)) then
    ImGui.DrawList_AddRectFilled(dl, x, y, ix2, iy2, with_alpha(s.col_text, 0.04), 8, ImGui.DrawFlags_RoundCornersTop)
    local hint = p.shot and '' or 'No screenshot'
    local tw = ImGui.CalcTextSize(ctx, hint)
    ImGui.DrawList_AddText(dl, x + (w - tw) / 2, y + (img_h - line_h) / 2, with_alpha(s.col_text, 0.30), hint)
  end
  -- group pill (top right): tiles without one still need a group
  if s.show_group_pill and #p.groups > 0 then
    local label = p.groups[1] .. (#p.groups > 1 and ('  +' .. (#p.groups - 1)) or '')
    local max_w = w * 0.6 - 16
    if ImGui.CalcTextSize(ctx, label) > max_w then
      local short = p.groups[1]
      while #short > 1 and ImGui.CalcTextSize(ctx, short .. '...') > max_w do short = short:sub(1, -2) end
      label = short .. '...'
    end
    local tw = ImGui.CalcTextSize(ctx, label)
    local px2 = x + w - 6
    local px1 = px2 - tw - 12
    ImGui.DrawList_AddRectFilled(dl, px1, y + 6, px2, y + 8 + line_h, with_alpha(s.col_accent, 0.92), line_h)
    ImGui.DrawList_AddText(dl, px1 + 6, y + 7, THEME.on_accent, label)
  end
  if s.show_type_badge then
    local t = p._type
    local tw = ImGui.CalcTextSize(ctx, t)
    ImGui.DrawList_AddRectFilled(dl, x + 6, y + 6, x + 14 + tw, y + 8 + line_h, 0x000000A0, 4)
    ImGui.DrawList_AddText(dl, x + 10, y + 7, with_alpha(s.col_text, 0.85), t)
  end

  -- label
  local ty = iy2 + 6
  for _, line in ipairs(wrap_label(p.label, w - 16, s.label_lines)) do
    ImGui.DrawList_AddText(dl, x + 8, ty, s.col_text, line)
    ty = ty + line_h
  end

  -- selection / drop marker
  if i == state.sel and state.show_sel then
    ImGui.DrawList_AddRect(dl, x, y, x + w, y + h, s.col_accent, 8, 0, 2)
  end
  if state.dragging == p.name then -- the tile being moved
    ImGui.DrawList_AddRectFilled(dl, x, y, x + w, y + h, with_alpha(s.col_bg, 0.65), 8)
    ImGui.DrawList_AddRect(dl, x, y, x + w, y + h, with_alpha(s.col_accent, 0.6), 8, 0, 1.5)
  end
  ImGui.PopID(ctx)
end

------------------------------------------------------------------------
-- Main window sections
------------------------------------------------------------------------
local function button_width(label)
  local pad_x = ImGui.GetStyleVar(ctx, ImGui.StyleVar_FramePadding)
  return ImGui.CalcTextSize(ctx, label) + pad_x * 2
end

-- Square button with a drawn icon ('plus', 'pencil' or 'gear'), same look as
-- the icon buttons in the other Hasy scripts.
local function icon_button(id, kind, tooltip)
  local sz = ImGui.GetFrameHeight(ctx)
  local pressed = ImGui.InvisibleButton(ctx, '##' .. id, sz, sz)
  local hovered, active = ImGui.IsItemHovered(ctx), ImGui.IsItemActive(ctx)
  if tooltip and hovered then ImGui.SetTooltip(ctx, tooltip) end
  local x1, y1 = ImGui.GetItemRectMin(ctx)
  local dl = ImGui.GetWindowDrawList(ctx)
  local fr = settings.col_frame
  local bgc = active and with_alpha(settings.col_accent, 0.35) or (hovered and lighten(fr, 0.08) or fr)
  ImGui.DrawList_AddRectFilled(dl, x1, y1, x1 + sz, y1 + sz, bgc, 6)
  local col = hovered and settings.col_text or with_alpha(settings.col_text, 0.75)
  local cx, cy = x1 + sz / 2, y1 + sz / 2
  local k = sz * 0.26
  if kind == 'gear' then
    local g = sz * 0.62
    local ro, ri = g * 0.42, g * 0.3
    for i = 0, 7 do
      local a = i * math.pi / 4
      ImGui.DrawList_AddLine(dl, cx + math.cos(a) * ri, cy + math.sin(a) * ri,
        cx + math.cos(a) * ro, cy + math.sin(a) * ro, col, 2.2)
    end
    ImGui.DrawList_AddCircle(dl, cx, cy, ri, col, 0, 1.6)
    ImGui.DrawList_AddCircle(dl, cx, cy, g * 0.11, col, 0, 1.3)
  elseif kind == 'plus' then
    ImGui.DrawList_AddLine(dl, cx - k, cy, cx + k, cy, col, 2)
    ImGui.DrawList_AddLine(dl, cx, cy - k, cx, cy + k, col, 2)
  elseif kind == 'pencil' then
    k = sz * 0.19 -- the pencil reads heavier than the plus, so draw it smaller
    -- body runs from top-right to bottom-left, tip at bottom-left
    local d = k * 0.26 -- half the body thickness, along the perpendicular
    local ax, ay = cx + k, cy - k           -- top-right end
    local bx, by = cx - k * 0.45, cy + k * 0.45 -- where the tip starts
    ImGui.DrawList_AddQuadFilled(dl,
      ax - d, ay - d, ax + d, ay + d, bx + d, by + d, bx - d, by - d, col)
    ImGui.DrawList_AddTriangleFilled(dl,
      bx - d, by - d, bx + d, by + d, cx - k, cy + k, col)
  end
  return pressed
end

local function any_popup_open()
  return ImGui.IsPopupOpen(ctx, '', ImGui.PopupFlags_AnyPopupId | ImGui.PopupFlags_AnyPopupLevel)
end

-- True when the last InputText was just left by pressing Enter. Used instead of
-- InputTextFlags_EnterReturnsTrue, which only hands back the typed text on Enter
-- (so clicking a button next to the field would read an empty string).
local function enter_pressed_on_last_item()
  return ImGui.IsItemDeactivated(ctx)
    and (ImGui.IsKeyPressed(ctx, ImGui.Key_Enter) or ImGui.IsKeyPressed(ctx, ImGui.Key_KeypadEnter))
end

local function draw_header()
  local sp = ImGui.GetStyleVar(ctx, ImGui.StyleVar_ItemSpacing)
  local add_w = ImGui.GetFrameHeight(ctx)
  local edit_w = add_w
  local avail = ImGui.GetContentRegionAvail(ctx)

  -- keep keyboard focus in the search box
  local want_focus = state.frame <= 2 or (
    not ImGui.IsAnyItemActive(ctx) and not ImGui.IsMouseDown(ctx, 0) and not any_popup_open()
    and ImGui.IsWindowFocused(ctx, ImGui.FocusedFlags_RootAndChildWindows))
  if want_focus then ImGui.SetKeyboardFocusHere(ctx) end

  local gear_w = add_w
  local search_w = avail - add_w - edit_w - gear_w - sp * 3
  local pad_x = ImGui.GetStyleVar(ctx, ImGui.StyleVar_FramePadding)
  local hint = 'Search...   (!group to filter, Tab to switch group)'
  for _, h in ipairs({ hint, 'Search...   (!group, Tab: next group)', 'Search...' }) do
    hint = h
    if ImGui.CalcTextSize(ctx, h) + pad_x * 2 <= search_w then break end
  end
  ImGui.SetNextItemWidth(ctx, search_w)
  local changed
  changed, state.query = ImGui.InputTextWithHint(ctx, '##search', hint, state.query)
  if changed then state.sel, state.show_sel = 1, false end

  ImGui.SameLine(ctx)
  if icon_button('add_plugin', 'plus', 'Add plugins') then state.open_add = true end
  ImGui.SameLine(ctx)
  if icon_button('edit_groups', 'pencil', 'Edit groups: add, rename, reorder, delete') then state.open_groups = true end
  ImGui.SameLine(ctx)
  if icon_button('settings', 'gear', 'Settings') then state.open_settings = true end
end

local function tab_button(label, selected, id)
  if selected then
    ImGui.PushStyleColor(ctx, ImGui.Col_Button, with_alpha(settings.col_accent, 0.28))
    ImGui.PushStyleColor(ctx, ImGui.Col_ButtonHovered, with_alpha(settings.col_accent, 0.38))
  end
  local pressed = ImGui.Button(ctx, label .. '##' .. id)
  if selected then ImGui.PopStyleColor(ctx, 2) end
  return pressed
end

-- A bar with round caps, drawn where a dragged tile or group will land.
local function draw_insert_marker(dl, x1, y1, x2, y2)
  local col = settings.col_accent
  ImGui.DrawList_AddRectFilled(dl, x1, y1, x2, y2, col, 2)
  if y2 - y1 > x2 - x1 then -- vertical
    local cx = (x1 + x2) / 2
    ImGui.DrawList_AddCircleFilled(dl, cx, y1, 4.5, col)
    ImGui.DrawList_AddCircleFilled(dl, cx, y2, 4.5, col)
  else
    local cy = (y1 + y2) / 2
    ImGui.DrawList_AddCircleFilled(dl, x1, cy, 4.5, col)
    ImGui.DrawList_AddCircleFilled(dl, x2, cy, 4.5, col)
  end
end

-- Reordering group tabs by dragging: move cursor, insertion marker, move on release.
local function handle_group_tab_drag(sp)
  local g = state.group_drag
  if not g then return end
  ImGui.SetMouseCursor(ctx, ImGui.MouseCursor_ResizeAll)
  local mx, my = ImGui.GetMousePos(ctx)
  local target, after, rect
  for _, t in ipairs(state.tab_rects) do
    if mx >= t[2] - sp / 2 and mx <= t[4] + sp / 2 and my >= t[3] and my <= t[5] then
      target, rect, after = t[1], t, mx > (t[2] + t[4]) / 2
      break
    end
  end
  if ImGui.IsMouseDown(ctx, 0) then
    local dl = ImGui.GetWindowDrawList(ctx)
    for _, t in ipairs(state.tab_rects) do
      if t[1] == g then ImGui.DrawList_AddRectFilled(dl, t[2], t[3], t[4], t[5], with_alpha(settings.col_bg, 0.6), 6) end
    end
    if target and target ~= g then
      local lx = after and (rect[4] + sp / 2) or (rect[2] - sp / 2)
      draw_insert_marker(dl, lx - 2, rect[3] - 3, lx + 2, rect[5] + 3)
    end
    return
  end
  state.group_drag = nil
  if target then move_group(g, target, after) end
end

-- Lays out the tab entries in at most `rows` rows of width `avail`.
-- Returns the rows (lists of entries) and the entries that didn't fit.
local function pack_tabs(entries, avail, rows, sp, reserve)
  local out, rest = { {} }, {}
  local x = 0
  for _, e in ipairs(entries) do
    if #rest > 0 then
      rest[#rest + 1] = e
    else
      local row = out[#out]
      local limit = avail - ((#out == rows) and reserve or 0)
      local need = (#row > 0 and sp or 0) + e.w
      if x + need <= limit or #row == 0 and #out < rows then
        row[#row + 1] = e
        x = x + need
      elseif #out < rows then
        out[#out + 1] = { e }
        x = e.w
      else
        rest[#rest + 1] = e
      end
    end
  end
  return out, rest
end

local function select_tab(g)
  state.tab = g
  state.sel, state.show_sel = 1, false
end

-- "N more" list: every group that didn't fit, with a filter box
local function draw_more_popup(hidden)
  if not ImGui.BeginPopup(ctx, '##moregroups') then return end
  if ImGui.IsWindowAppearing(ctx) then
    state.more_query = ''
    ImGui.SetKeyboardFocusHere(ctx)
  end
  ImGui.SetNextItemWidth(ctx, 240)
  local _
  _, state.more_query = ImGui.InputTextWithHint(ctx, '##morefilter', 'Filter groups...', state.more_query or '')
  local q = (state.more_query or ''):lower()
  local shown = {}
  for _, e in ipairs(hidden) do
    if q == '' or e.group:lower():find(q, 1, true) then shown[#shown + 1] = e end
  end
  local row_h = ImGui.GetTextLineHeightWithSpacing(ctx)
  local h = math.max(row_h, math.min(#shown * row_h + 8, 320))
  if ImGui.BeginChild(ctx, '##morelist', 240, h) then
    for i, e in ipairs(shown) do
      if ImGui.Selectable(ctx, e.group .. '##more' .. i, state.tab == e.group) then
        select_tab(e.group)
        ImGui.CloseCurrentPopup(ctx)
      end
    end
    if #shown == 0 then ImGui.TextDisabled(ctx, 'No matching group') end
    ImGui.EndChild(ctx)
  end
  -- Enter picks the first match
  if #shown > 0 and (ImGui.IsKeyPressed(ctx, ImGui.Key_Enter) or ImGui.IsKeyPressed(ctx, ImGui.Key_KeypadEnter)) then
    select_tab(shown[1].group)
    ImGui.CloseCurrentPopup(ctx)
  end
  ImGui.EndPopup(ctx)
end

local function draw_tabs()
  local sp = ImGui.GetStyleVar(ctx, ImGui.StyleVar_ItemSpacing)
  local avail = ImGui.GetContentRegionAvail(ctx)
  local rows = math.max(1, math.floor(settings.tab_rows or 2))

  local entries = { { label = 'All', group = nil } }
  for _, g in ipairs(lib.groups) do entries[#entries + 1] = { label = g, group = g } end
  for _, e in ipairs(entries) do e.w = button_width(e.label) end

  -- groups that don't fit in the rows go in the "N more" list
  local packed, hidden = pack_tabs(entries, avail, rows, sp, 0)
  local more_w = 0
  if #hidden > 0 then
    more_w = button_width(('%d more'):format(#entries)) -- room for the widest count
    packed, hidden = pack_tabs(entries, avail, rows, sp, more_w + sp)
    -- the selected group always stays visible: swap it in for the last visible tab(s)
    local sel_hidden
    for i, e in ipairs(hidden) do if e.group == state.tab and state.tab then sel_hidden = i end end
    if sel_hidden then
      local e = table.remove(hidden, sel_hidden)
      local last = packed[#packed]
      local used = 0
      for i, t in ipairs(last) do used = used + t.w + (i > 1 and sp or 0) end
      while #last > 1 and used + sp + e.w > avail - more_w - sp do
        local out = table.remove(last)
        used = used - out.w - sp
        table.insert(hidden, 1, out)
      end
      last[#last + 1] = e
    end
  end

  state.tab_rects = {}
  local idx = 0
  for r_i, row in ipairs(packed) do
    for c_i, e in ipairs(row) do
      if c_i > 1 then ImGui.SameLine(ctx) end
      idx = idx + 1
      local pressed = tab_button(e.label, state.tab == e.group, 'tab' .. idx)
      -- drag a group tab to reorder the groups
      if e.group and not state.group_drag and ImGui.IsItemActive(ctx) and ImGui.IsMouseDragging(ctx, 0) then
        state.group_drag = e.group
      end
      if pressed and not state.group_drag then select_tab(e.group) end
      -- drop a tile on a group tab to add it to that group
      if e.group then
        local x1, y1 = ImGui.GetItemRectMin(ctx)
        local x2, y2 = ImGui.GetItemRectMax(ctx)
        state.tab_rects[#state.tab_rects + 1] = { e.group, x1, y1, x2, y2 }
        -- plain drag (handled by handle_track_drag): highlight the tab under the mouse
        if state.track_drag then
          local mx, my = ImGui.GetMousePos(ctx)
          if mx >= x1 and mx <= x2 and my >= y1 and my <= y2 then
            local col = has_group(state.track_drag, e.group) and REMOVE_COLOR or settings.col_accent
            ImGui.DrawList_AddRect(ImGui.GetWindowDrawList(ctx), x1, y1, x2, y2, col, 6, 0, 2)
          end
        end
        -- Cmd/Ctrl+drag (ImGui drag and drop)
        if ImGui.BeginDragDropTarget(ctx) then
          local rv, payload = ImGui.AcceptDragDropPayload(ctx, 'PP_TILE')
          local p = rv and lib_index[payload]
          if p then toggle_plugin_group(p, e.group) end
          ImGui.EndDragDropTarget(ctx)
        end
      end
    end
    -- "N more" button at the right end of the last row
    if r_i == #packed and #hidden > 0 then
      local label = ('%d more'):format(#hidden)
      local x = ImGui.GetCursorPosX(ctx)
      local after = x
      if #row > 0 then ImGui.SameLine(ctx); after = ImGui.GetCursorPosX(ctx) end
      ImGui.SetCursorPosX(ctx, math.max(after, x + avail - button_width(label)))
      if ImGui.Button(ctx, label .. '##more') then ImGui.OpenPopup(ctx, '##moregroups') end
      ImGui.SetItemTooltip(ctx, 'More groups')
    end
  end
  draw_more_popup(hidden)
  handle_group_tab_drag(sp)
end

-- While Cmd/Ctrl+dragging a tile: find where it would land from the mouse position,
-- draw the marker, and auto-scroll near the top/bottom edge. The move itself happens
-- on release in loop() using state.reorder_target.
local function update_reorder_target(dl, list, g)
  state.reorder_target = nil
  local wx, wy = ImGui.GetWindowPos(ctx)
  local ww, wh = ImGui.GetWindowSize(ctx)
  local mx, my = ImGui.GetMousePos(ctx)
  if mx < wx or mx > wx + ww or my < wy or my > wy + wh then return end

  local edge = 40
  if my < wy + edge then
    ImGui.SetScrollY(ctx, math.max(0, ImGui.GetScrollY(ctx) - 14))
  elseif my > wy + wh - edge then
    ImGui.SetScrollY(ctx, ImGui.GetScrollY(ctx) + 14)
  end

  local n = #list
  local col = math.max(0, math.min(g.cols - 1, math.floor((mx - g.ox + g.sp / 2) / (g.tw + g.sp))))
  local row = math.max(0, math.min(g.rows - 1, math.floor((my - g.oy + g.sp / 2) / g.row_h)))
  local i = row * g.cols + col + 1
  local after
  if i > n then
    i, after = n, true
  else
    after = mx > g.ox + col * (g.tw + g.sp) + g.tw / 2
  end
  local target = list[i]
  if not target or target.name == state.dragging then return end
  state.reorder_target = { name = target.name, after = after }

  local tx = g.ox + ((i - 1) % g.cols) * (g.tw + g.sp)
  local ty = g.oy + ((i - 1) // g.cols) * g.row_h
  local lx = after and (tx + g.tw + g.sp / 2) or (tx - g.sp / 2)
  draw_insert_marker(dl, lx - 2, ty - 3, lx + 2, ty + g.tile_h + 3)
end

local function draw_grid(list, height)
  local visible = ImGui.BeginChild(ctx, '##grid', 0, height, ImGui.ChildFlags_None,
    ImGui.WindowFlags_AlwaysVerticalScrollbar)
  if visible then
    local s = settings
    local n = #list
    if n == 0 then
      ImGui.Dummy(ctx, 0, 30)
      if #lib.plugins == 0 then
        ImGui.TextDisabled(ctx, 'Your picker is empty. Click the + button to choose the plugins you actually use.')
      else
        ImGui.TextDisabled(ctx, 'No plugins match.')
      end
    else
      local avail_w = ImGui.GetContentRegionAvail(ctx)
      local sp = s.tile_spacing
      local cols = math.max(1, math.floor((avail_w + sp) / (s.tile_width + sp)))
      local tw = (avail_w - sp * (cols - 1)) / cols
      local img_h = math.floor(tw * s.image_aspect)
      local line_h = ImGui.GetTextLineHeight(ctx)
      local tile_h = img_h + line_h * s.label_lines + 12
      local row_h = tile_h + sp
      local rows = math.ceil(n / cols)
      state.cols = cols

      local scroll_y = ImGui.GetScrollY(ctx)
      local _, view_h = ImGui.GetWindowSize(ctx)
      if state.scroll_to_sel then
        state.scroll_to_sel = false
        local row = (state.sel - 1) // cols
        local top, bottom = row * row_h, row * row_h + tile_h
        if top < scroll_y then
          ImGui.SetScrollY(ctx, top)
        elseif bottom > scroll_y + view_h then
          ImGui.SetScrollY(ctx, bottom - view_h + sp)
        end
      end

      local ox, oy = ImGui.GetCursorScreenPos(ctx)
      ImGui.Dummy(ctx, avail_w, rows * row_h - sp) -- full content height for the scrollbar
      local dl = ImGui.GetWindowDrawList(ctx)
      local first_row = math.max(0, math.floor(scroll_y / row_h) - 1)
      local last_row = math.min(rows - 1, math.floor((scroll_y + view_h) / row_h) + 1)
      for row = first_row, last_row do
        for c = 0, cols - 1 do
          local i = row * cols + c + 1
          if i > n then break end
          draw_tile(dl, list[i], i, ox + c * (tw + sp), oy + row * row_h, tw, img_h, tile_h, line_h)
        end
      end
      if state.dragging then
        update_reorder_target(dl, list, {
          ox = ox, oy = oy, sp = sp, tw = tw, cols = cols, rows = rows, row_h = row_h, tile_h = tile_h,
        })
      end
    end
  end
  if visible then ImGui.EndChild(ctx) end -- ReaImGui: only when BeginChild returned true
end

local SHORTCUTS = {
  { 'Double-click / Enter', 'Insert on the selected tracks' },
  { ALT_NAME .. '+double-click', 'Insert on the selected items (take FX)' },
  { 'Shift+double-click', 'Insert and keep the picker open' },
  { 'Drag a tile', 'Drop on a track, item or group' },
  { MOD_NAME .. '+drag', 'Reorder tiles' },
  { 'Right-click', 'Tile options' },
  { 'Arrow keys', 'Move the selection' },
  { 'Tab / Shift+Tab', 'Next / previous group' },
  { '!name in search', 'Filter by group' },
  { 'Esc', 'Close' },
}

local function draw_shortcuts_tooltip()
  if not ImGui.BeginTooltip(ctx) then return end
  ImGui.TextColored(ctx, settings.col_accent, 'Shortcuts')
  ImGui.Spacing(ctx)
  if ImGui.BeginTable(ctx, '##shortcuts', 2) then
    for _, row in ipairs(SHORTCUTS) do
      ImGui.TableNextRow(ctx)
      ImGui.TableNextColumn(ctx); ImGui.Text(ctx, row[1])
      ImGui.TableNextColumn(ctx); ImGui.TextDisabled(ctx, row[2])
    end
    ImGui.EndTable(ctx)
  end
  ImGui.EndTooltip(ctx)
end

local function footer_height() return ImGui.GetFrameHeight(ctx) + 8 end

-- Same footer as the other Hasy scripts: status (or the latest message) on the
-- left in small type, the credit on the right. Hover the status for all shortcuts.
local function draw_footer(n_shown, compact)
  local start_x = ImGui.GetCursorPosX(ctx)
  local avail = ImGui.GetContentRegionAvail(ctx)
  local text, col
  if state.toast and r.time_precise() - state.toast_t < 4 then
    text, col = state.toast, settings.col_accent
  else
    col = with_alpha(settings.col_text, 0.4)
    text = ('%d / %d plugins'):format(n_shown, #lib.plugins)
    if not compact then text = text .. '   |   Double-click: insert   |   Opt/Alt: on items   |   Hover here for all shortcuts' end
  end
  ImGui.PushFont(ctx, nil, fs(FS.small))
  local credit_pre, credit_name = 'Created by ', 'Hasy Miller'
  local cw = ImGui.CalcTextSize(ctx, credit_pre) + ImGui.CalcTextSize(ctx, credit_name)
  local show_credit = avail - cw > 140
  local text_w = avail - (show_credit and cw + 16 or 0)
  ImGui.AlignTextToFramePadding(ctx)
  local cx, cy = ImGui.GetCursorScreenPos(ctx)
  ImGui.PushClipRect(ctx, cx, cy, cx + text_w, cy + ImGui.GetFrameHeight(ctx), true)
  ImGui.TextColored(ctx, col, text)
  ImGui.PopClipRect(ctx)
  local tw = (ImGui.CalcTextSize(ctx, text)) or 0
  local hover_w = math.max(0, math.min(text_w or 0, tw))
  if ImGui.IsMouseHoveringRect(ctx, cx, cy, cx + hover_w, cy + ImGui.GetFrameHeight(ctx))
    and not any_popup_open() then
    ImGui.PopFont(ctx)
    draw_shortcuts_tooltip()
    ImGui.PushFont(ctx, nil, fs(FS.small))
  end
  if show_credit then
    ImGui.SameLine(ctx, start_x + avail - cw)
    ImGui.TextDisabled(ctx, credit_pre)
    ImGui.SameLine(ctx, 0, 0)
    ImGui.TextColored(ctx, settings.col_accent, credit_name)
  end
  ImGui.PopFont(ctx)
end

------------------------------------------------------------------------
-- Modals
------------------------------------------------------------------------
local TYPE_FILTERS = { 'All', 'VST3', 'VST', 'AU', 'CLAP', 'JS', 'LV2' }
local add_cache = { key = nil, list = nil }

local function filtered_installed()
  local key = table.concat({ state.add_query, state.add_type, tostring(state.add_hide), lib_version, #installed }, '\0')
  if add_cache.key == key then return add_cache.list end
  local tokens = {}
  for w in state.add_query:lower():gmatch('%S+') do tokens[#tokens + 1] = w end
  local out = {}
  for _, fx in ipairs(installed) do
    local ok = state.add_type == 'All' or (fx.type:gsub('i$', '')) == state.add_type
    if ok and state.add_hide and lib_index[fx.name] then ok = false end
    if ok then
      for _, t in ipairs(tokens) do
        if not fx.lname:find(t, 1, true) then ok = false break end
      end
    end
    if ok then out[#out + 1] = fx end
  end
  add_cache.key, add_cache.list = key, out
  return out
end

local function on_add_closed()
  local todo = {}
  if settings.capture_on_add and HAS_JS then
    for _, name in ipairs(state.added_now) do
      local p = lib_index[name]
      if p and not p.shot then todo[#todo + 1] = p end
    end
  end
  state.added_now = {}
  if #todo > 0 then capture_start(todo, 'auto') end
end

local function draw_add_modal(win_w, win_h)
  local was_open = state.add_open
  state.add_open = false
  if state.open_add then
    state.open_add = false
    installed = installed or scan_installed()
    state.add_focus = true
    state.added_now = {}
    state.add_sel = nil
    ImGui.OpenPopup(ctx, 'Add plugins')
  end
  ImGui.SetNextWindowSize(ctx, math.max(480, win_w - 120), math.max(360, win_h - 120), ImGui.Cond_Appearing)
  if ImGui.BeginPopupModal(ctx, 'Add plugins', true) then
    state.add_open = true
    if state.add_focus then ImGui.SetKeyboardFocusHere(ctx); state.add_focus = false end
    ImGui.SetNextItemWidth(ctx, -1)
    local _, query_changed
    query_changed, state.add_query = ImGui.InputTextWithHint(ctx, '##addsearch', 'Filter installed plugins...', state.add_query)
    if query_changed then state.add_sel = nil end
    for i, t in ipairs(TYPE_FILTERS) do
      if i > 1 then ImGui.SameLine(ctx) end
      if ImGui.RadioButton(ctx, t, state.add_type == t) then state.add_type = t end
    end
    ImGui.SameLine(ctx, 0, 24)
    _, state.add_hide = ImGui.Checkbox(ctx, 'Hide added', state.add_hide)

    -- Add or remove the selected plugin. Adding closes the list unless
    -- Shift or Cmd/Ctrl is held; removing keeps it open.
    local function apply_selected()
      local name = state.add_sel
      if not name then return end
      local p = lib_index[name]
      if p then
        remove_plugin(p)
      else
        add_plugin(name)
        local multi = ImGui.IsKeyDown(ctx, ImGui.Mod_Shift) or ImGui.IsKeyDown(ctx, ImGui.Mod_Ctrl)
        if not multi then ImGui.CloseCurrentPopup(ctx) end
      end
    end

    local list = filtered_installed()
    local footer_h = ImGui.GetFrameHeightWithSpacing(ctx) * 2 + 8
    local added_w = ImGui.CalcTextSize(ctx, 'added')
    if ImGui.BeginChild(ctx, '##addlist', 0, -footer_h, ImGui.ChildFlags_Borders) then
      local row_w = ImGui.GetContentRegionAvail(ctx)
      ImGui.ListClipper_Begin(clipper, #list)
      while ImGui.ListClipper_Step(clipper) do
        local s, e = ImGui.ListClipper_GetDisplayRange(clipper)
        for i = s + 1, e do
          local fx = list[i]
          local p = lib_index[fx.name]
          -- single click only selects; double-click adds. Removing is only
          -- done with the Remove button, so a stray double-click can't undo work.
          if ImGui.Selectable(ctx, fx.name .. '##' .. i, state.add_sel == fx.name, ImGui.SelectableFlags_AllowDoubleClick) then
            state.add_sel = fx.name
            if not p and ImGui.IsMouseDoubleClicked(ctx, ImGui.MouseButton_Left) then apply_selected() end
          end
          if p then
            ImGui.SameLine(ctx, row_w - added_w - 4)
            ImGui.TextColored(ctx, settings.col_accent, 'added')
          end
        end
      end
      ImGui.EndChild(ctx) -- ReaImGui: only when BeginChild returned true
    end

    if state.add_sel and not lib_index[state.add_sel]
      and (ImGui.IsKeyPressed(ctx, ImGui.Key_Enter) or ImGui.IsKeyPressed(ctx, ImGui.Key_KeypadEnter)) then
      apply_selected()
    end

    -- Footer, two rows so nothing overlaps in a narrow window:
    -- row 1: hint text; row 2: screenshot checkbox left, buttons right.
    ImGui.AlignTextToFramePadding(ctx)
    ImGui.TextDisabled(ctx, ('%d shown  |  %d in picker  |  double-click or Add: add  |  hold Shift/%s to add several')
      :format(#list, #lib.plugins, MOD_NAME))
    _, settings.capture_on_add = ImGui.Checkbox(ctx, 'Capture screenshots', settings.capture_on_add)
    if ImGui.IsItemHovered(ctx) then ImGui.SetTooltip(ctx, 'Capture a screenshot for each plugin you add') end
    local sel_added = state.add_sel and lib_index[state.add_sel] ~= nil
    local action = sel_added and 'Remove' or 'Add'
    local action_w = math.max(button_width('Add'), button_width('Remove'))
    local close_w, rescan_w = button_width('Close'), button_width('Rescan')
    local sp = ImGui.GetStyleVar(ctx, ImGui.StyleVar_ItemSpacing)
    ImGui.SameLine(ctx)
    local right_x = ImGui.GetWindowWidth(ctx) - action_w - close_w - rescan_w - sp * 2 - 16
    ImGui.SetCursorPosX(ctx, math.max(ImGui.GetCursorPosX(ctx), right_x))
    if not state.add_sel then ImGui.BeginDisabled(ctx) end
    if ImGui.Button(ctx, action .. '##addsel', action_w, 0) then apply_selected() end
    if not state.add_sel then ImGui.EndDisabled(ctx) end
    ImGui.SameLine(ctx)
    if ImGui.Button(ctx, 'Rescan') then installed = scan_installed(); add_cache.key = nil end
    ImGui.SameLine(ctx)
    if ImGui.Button(ctx, 'Close') or ImGui.IsKeyPressed(ctx, ImGui.Key_Escape) then
      ImGui.CloseCurrentPopup(ctx)
    end
    ImGui.EndPopup(ctx)
  end
  if was_open and not state.add_open then on_add_closed() end
end

local function draw_rename_modal()
  if state.open_rename then
    state.open_rename = false
    state.rename_focus = true
    ImGui.OpenPopup(ctx, 'Rename plugin')
  end
  if ImGui.BeginPopupModal(ctx, 'Rename plugin', true, ImGui.WindowFlags_AlwaysAutoResize) then
    local p = state.rename_p
    ImGui.TextDisabled(ctx, p.name)
    if state.rename_focus then ImGui.SetKeyboardFocusHere(ctx); state.rename_focus = false end
    ImGui.SetNextItemWidth(ctx, 380)
    local _
    _, state.rename_text = ImGui.InputText(ctx, '##rename', state.rename_text, ImGui.InputTextFlags_AutoSelectAll)
    local enter = enter_pressed_on_last_item()
    if ImGui.Button(ctx, 'OK') or enter then
      p.label = trim(state.rename_text)
      prepare_plugin(p)
      save_lib()
      ImGui.CloseCurrentPopup(ctx)
    end
    ImGui.SameLine(ctx)
    if ImGui.Button(ctx, 'Reset to original') then state.rename_text = default_label(p.name) end
    ImGui.SameLine(ctx)
    if ImGui.Button(ctx, 'Cancel') or ImGui.IsKeyPressed(ctx, ImGui.Key_Escape) then ImGui.CloseCurrentPopup(ctx) end
    ImGui.EndPopup(ctx)
  end
end

local function draw_groups_modal()
  if state.open_groups then
    state.open_groups = false
    state.group_edit = {}
    state.new_group = ''
    state.group_msg = nil
    state.focus_new_group = true
    ImGui.OpenPopup(ctx, 'Edit groups')
  end
  if ImGui.BeginPopupModal(ctx, 'Edit groups', true, ImGui.WindowFlags_AlwaysAutoResize) then
    ImGui.TextDisabled(ctx, 'Rename, reorder or delete groups. Deleting a group keeps its plugins.')
    local structural = false
    local rows = {} -- row rects this frame: { group, x1, y1, x2, y2 }
    for i, g in ipairs(lib.groups) do
      ImGui.PushID(ctx, i)
      state.group_edit[i] = state.group_edit[i] or g

      -- move handle: drag it up or down to reorder
      ImGui.Button(ctx, '≡##grip')
      local row_x1, row_y1 = ImGui.GetItemRectMin(ctx)
      if ImGui.IsItemHovered(ctx) or ImGui.IsItemActive(ctx) then
        ImGui.SetMouseCursor(ctx, ImGui.MouseCursor_ResizeAll)
      end
      ImGui.SetItemTooltip(ctx, 'Drag to reorder')
      if ImGui.BeginDragDropSource(ctx) then
        state.modal_group_drag = g
        ImGui.SetDragDropPayload(ctx, 'PP_GROUP', g)
        ImGui.Text(ctx, g)
        ImGui.EndDragDropSource(ctx)
      end
      ImGui.SameLine(ctx)

      ImGui.SetNextItemWidth(ctx, 240)
      local rv, txt = ImGui.InputText(ctx, '##name', state.group_edit[i])
      if rv then state.group_edit[i] = txt end
      if ImGui.IsItemDeactivatedAfterEdit(ctx) then
        rename_group(i, state.group_edit[i])
        state.group_edit[i] = lib.groups[i]
      end
      local n = 0
      for _, p in ipairs(lib.plugins) do if has_group(p, g) then n = n + 1 end end
      ImGui.SameLine(ctx)
      ImGui.TextDisabled(ctx, ('%3d'):format(n))
      ImGui.SameLine(ctx)
      if ImGui.ArrowButton(ctx, '##up', ImGui.Dir_Up) and i > 1 then
        lib.groups[i], lib.groups[i - 1] = lib.groups[i - 1], lib.groups[i]
        structural = true
      end
      ImGui.SameLine(ctx)
      if ImGui.ArrowButton(ctx, '##down', ImGui.Dir_Down) and i < #lib.groups then
        lib.groups[i], lib.groups[i + 1] = lib.groups[i + 1], lib.groups[i]
        structural = true
      end
      ImGui.SameLine(ctx)
      if ImGui.Button(ctx, 'Delete') then
        delete_group(i)
        structural = true
      end
      local row_x2, row_y2 = ImGui.GetItemRectMax(ctx)
      rows[#rows + 1] = { g, row_x1, row_y1, row_x2, row_y2 }
      ImGui.PopID(ctx)
      if structural then break end
    end

    -- dragging a row: marker between rows, move on release
    local dragged = state.modal_group_drag
    if dragged and not structural then
      local mx, my = ImGui.GetMousePos(ctx)
      local target, after, r_
      for _, row in ipairs(rows) do
        local half_gap = 4
        if my >= row[3] - half_gap and my <= row[5] + half_gap then
          target, r_, after = row[1], row, my > (row[3] + row[5]) / 2
          break
        end
      end
      if not target and #rows > 0 then -- above the first / below the last row
        if my < rows[1][3] then target, r_, after = rows[1][1], rows[1], false
        elseif my > rows[#rows][5] then target, r_, after = rows[#rows][1], rows[#rows], true end
      end
      local dl = ImGui.GetWindowDrawList(ctx)
      for _, row in ipairs(rows) do
        if row[1] == dragged then
          ImGui.DrawList_AddRectFilled(dl, row[2], row[3], row[4], row[5], with_alpha(settings.col_bg, 0.55), 4)
        end
      end
      if ImGui.IsMouseDown(ctx, 0) then
        ImGui.SetMouseCursor(ctx, ImGui.MouseCursor_ResizeAll)
        if target and target ~= dragged then
          local ly = after and (r_[5] + 4) or (r_[3] - 4)
          draw_insert_marker(dl, r_[2], ly - 1.5, r_[4], ly + 1.5)
        end
      else
        state.modal_group_drag = nil
        if target and target ~= dragged then
          move_group(dragged, target, after)
          structural = true
        end
      end
    end
    if structural then
      state.group_edit = {}
      save_lib()
    end

    ImGui.Separator(ctx)
    ImGui.SetNextItemWidth(ctx, 240)
    if state.focus_new_group then ImGui.SetKeyboardFocusHere(ctx); state.focus_new_group = false end
    local _
    _, state.new_group = ImGui.InputTextWithHint(ctx, '##newgroup', 'New group name', state.new_group)
    local enter = enter_pressed_on_last_item()
    ImGui.SameLine(ctx)
    if ImGui.Button(ctx, 'Add group') or enter then
      local name = trim(state.new_group)
      if name == '' then
        state.group_msg = 'Type a name for the new group first.'
      elseif group_exists(name) then
        state.group_msg = '"' .. name .. '" already exists.'
      else
        lib.groups[#lib.groups + 1] = name
        save_lib()
        state.group_msg = nil
        state.focus_new_group = true -- ready for the next one
      end
      state.new_group = ''
    end
    if state.group_msg then ImGui.TextColored(ctx, THEME.error, state.group_msg) end
    ImGui.Separator(ctx)
    if ImGui.Button(ctx, 'Done') or ImGui.IsKeyPressed(ctx, ImGui.Key_Escape) then ImGui.CloseCurrentPopup(ctx) end
    ImGui.EndPopup(ctx)
  end
end

local function draw_settings_modal()
  if state.open_settings then
    state.open_settings = false
    ImGui.OpenPopup(ctx, 'Settings')
  end
  -- Fixed, capped size (no auto-resize): the settings scroll inside, the footer stays put.
  ImGui.SetNextWindowSize(ctx, 540, 560, ImGui.Cond_Appearing)
  ImGui.SetNextWindowSizeConstraints(ctx, 340, 260, 640, 640)
  if not ImGui.BeginPopupModal(ctx, 'Settings', true) then return end
  local s = settings
  local _, rv
  local W = 260
  local footer_h = ImGui.GetFrameHeightWithSpacing(ctx) + ImGui.GetStyleVar(ctx, ImGui.StyleVar_ItemSpacing) * 2
  if ImGui.BeginChild(ctx, '##settings_body', 0, -footer_h) then

  ImGui.SeparatorText(ctx, 'Grid')
  ImGui.SetNextItemWidth(ctx, W); _, s.tile_width = ImGui.SliderInt(ctx, 'Minimum tile width', s.tile_width, 100, 420)
  ImGui.SetNextItemWidth(ctx, W); _, s.image_aspect = ImGui.SliderDouble(ctx, 'Image height', s.image_aspect, 0.35, 1.2, '%.2f x width')
  ImGui.SetNextItemWidth(ctx, W); _, s.tile_spacing = ImGui.SliderInt(ctx, 'Tile spacing', s.tile_spacing, 4, 32)
  ImGui.SetNextItemWidth(ctx, W); _, s.label_lines = ImGui.SliderInt(ctx, 'Label lines', s.label_lines, 1, 4)
  ImGui.SetNextItemWidth(ctx, W); _, s.tab_rows = ImGui.SliderInt(ctx, 'Group tab rows', s.tab_rows, 1, 6)
  ImGui.SetNextItemWidth(ctx, W); _, s.font_size = ImGui.SliderInt(ctx, 'Font size', s.font_size, 11, 22)
  if ImGui.RadioButton(ctx, 'Whole image on blurred background', s.image_style ~= 'fill') then s.image_style = 'blur' end
  ImGui.SameLine(ctx)
  if ImGui.RadioButton(ctx, 'Crop to fill', s.image_style == 'fill') then s.image_style = 'fill' end
  _, s.show_type_badge = ImGui.Checkbox(ctx, 'Show plugin type badge (VST3, AU...)', s.show_type_badge)
  _, s.show_group_pill = ImGui.Checkbox(ctx, 'Show group pill (tiles without one have no group yet)', s.show_group_pill)

  ImGui.SeparatorText(ctx, 'Window')
  ImGui.SetNextItemWidth(ctx, W); rv, s.win_w = ImGui.SliderInt(ctx, 'Width', math.floor(s.win_w), 420, 2600)
  if rv then state.apply_size = true end
  ImGui.SetNextItemWidth(ctx, W); rv, s.win_h = ImGui.SliderInt(ctx, 'Height', math.floor(s.win_h), 300, 1800)
  if rv then state.apply_size = true end
  _, s.open_at_mouse = ImGui.Checkbox(ctx, 'Open at mouse position (otherwise centered)', s.open_at_mouse)

  ImGui.SeparatorText(ctx, 'Behavior')
  _, s.close_after_insert = ImGui.Checkbox(ctx, 'Close after inserting a plugin', s.close_after_insert)
  _, s.float_after_insert = ImGui.Checkbox(ctx, 'Open the plugin window after inserting', s.float_after_insert)
  _, s.capture_on_add = ImGui.Checkbox(ctx, 'Capture screenshots automatically for newly added plugins', s.capture_on_add)

  ImGui.SeparatorText(ctx, 'Screenshots')
  if not HAS_JS then
    ImGui.TextColored(ctx, THEME.error, 'js_ReaScriptAPI is not installed: screenshots are disabled.')
  end
  ImGui.SetNextItemWidth(ctx, W); _, s.capture_delay = ImGui.SliderDouble(ctx, 'Wait before capture', s.capture_delay, 0.3, 6, '%.1f s')
  if IS_MAC then
    ImGui.SetNextItemWidth(ctx, W); _, s.capture_max_px = ImGui.SliderInt(ctx, 'Max image size', s.capture_max_px, 200, 1600, '%d px')
  end
  ImGui.SetNextItemWidth(ctx, W); _, s.capture_crop_top = ImGui.SliderInt(ctx, 'Crop from top', s.capture_crop_top, 0, 120, '%d px')
  local missing = {}
  for _, p in ipairs(lib.plugins) do if not p.shot then missing[#missing + 1] = p end end
  ImGui.BeginDisabled(ctx, not HAS_JS)
  if ImGui.Button(ctx, ('Capture missing (%d)'):format(#missing)) then
    capture_start(missing, 'auto')
    ImGui.CloseCurrentPopup(ctx)
  end
  ImGui.SameLine(ctx)
  if ImGui.Button(ctx, ('Recapture all (%d)'):format(#lib.plugins)) then
    capture_start(lib.plugins, 'auto')
    ImGui.CloseCurrentPopup(ctx)
  end
  ImGui.EndDisabled(ctx)
  if IS_MAC then
    ImGui.TextDisabled(ctx, 'macOS: REAPER needs Screen Recording permission\n(System Settings > Privacy & Security).')
  end

  ImGui.SeparatorText(ctx, 'Colors')
  local cflags = ImGui.ColorEditFlags_NoInputs
  local color_rows = {
    { 'col_accent', 'Accent' }, { 'col_bg', 'Background' }, { 'col_panel', 'Panels' },
    { 'col_frame', 'Buttons / fields' }, { 'col_text', 'Text' }, { 'col_tile', 'Tile' },
    { 'col_tile_hover', 'Tile (hover)' },
  }
  for i, c in ipairs(color_rows) do
    if i % 3 ~= 1 then ImGui.SameLine(ctx, ((i - 1) % 3) * 170 + 16) end
    _, s[c[1]] = ImGui.ColorEdit4(ctx, c[2], s[c[1]], cflags)
  end
  if ImGui.Button(ctx, 'Reset colors') then
    for k, v in pairs(DEFAULT_COLORS) do s[k] = v end
  end
  ImGui.EndChild(ctx)
  end

  ImGui.Separator(ctx)
  if ImGui.Button(ctx, 'Open data folder') then
    if r.CF_ShellExecute then r.CF_ShellExecute(DATA_DIR)
    elseif IS_MAC then os.execute('open "' .. DATA_DIR .. '"') end
  end
  ImGui.SameLine(ctx)
  ImGui.TextDisabled(ctx, SCRIPT_NAME .. ' v' .. VERSION)
  ImGui.SameLine(ctx)
  local done_w = button_width('Done')
  local avail_x = ImGui.GetContentRegionAvail(ctx)
  if avail_x > done_w then ImGui.SetCursorPosX(ctx, ImGui.GetCursorPosX(ctx) + avail_x - done_w) end
  if ImGui.Button(ctx, 'Done') or ImGui.IsKeyPressed(ctx, ImGui.Key_Escape) then
    save_settings()
    wrap_cache = {}
    ImGui.CloseCurrentPopup(ctx)
  end
  ImGui.EndPopup(ctx)
end

------------------------------------------------------------------------
-- Keyboard
------------------------------------------------------------------------
local function handle_keys(list, popup_was_open)
  if popup_was_open or any_popup_open() then return end
  if not ImGui.IsWindowFocused(ctx, ImGui.FocusedFlags_RootAndChildWindows) then return end
  local n = #list
  local function move(d)
    if n == 0 then return end
    if state.show_sel then state.sel = math.max(1, math.min(n, state.sel + d)) end
    state.show_sel = true -- first arrow press just reveals the selection
    state.scroll_to_sel = true
  end
  if ImGui.IsKeyPressed(ctx, ImGui.Key_Escape) then
    if settings.dock_id == 0 then state.open = false
    elseif state.query ~= '' then state.query = ''; state.sel, state.show_sel = 1, false end -- docked: Esc clears the search
    return
  end
  if ImGui.IsKeyPressed(ctx, ImGui.Key_Enter) or ImGui.IsKeyPressed(ctx, ImGui.Key_KeypadEnter) then
    if list[state.sel] then activate_plugin(list[state.sel]) end
    return
  end
  if ImGui.IsKeyPressed(ctx, ImGui.Key_Tab) then
    cycle_tab(ImGui.IsKeyDown(ctx, ImGui.Mod_Shift) and -1 or 1)
  end
  if ImGui.IsKeyPressed(ctx, ImGui.Key_DownArrow) then move(state.cols) end
  if ImGui.IsKeyPressed(ctx, ImGui.Key_UpArrow) then move(-state.cols) end
  if ImGui.IsKeyPressed(ctx, ImGui.Key_RightArrow) then move(1) end
  if ImGui.IsKeyPressed(ctx, ImGui.Key_LeftArrow) then move(-1) end
end

------------------------------------------------------------------------
-- Main window
------------------------------------------------------------------------
local function place_window()
  local w, h = settings.win_w, settings.win_h
  ImGui.SetNextWindowSize(ctx, w, h, ImGui.Cond_Always)
  local x1, y1, x2, y2 = main_window_rect()
  local x, y
  if settings.open_at_mouse then
    local mx, my = ImGui.PointConvertNative(ctx, r.GetMousePosition())
    x, y = mx - w / 2, my - 40
  else
    x, y = (x1 + x2 - w) / 2, (y1 + y2 - h) / 2
  end
  x = math.max(x1, math.min(x, x2 - w))
  y = math.max(y1, math.min(y, y2 - h))
  ImGui.SetNextWindowPos(ctx, x, y, ImGui.Cond_Always)
  ImGui.SetNextWindowFocus(ctx)
end

-- A regular title bar like the other Hasy scripts: close button, and drag it
-- onto a REAPER docker (or use its right-click menu) to dock.
local MAIN_FLAGS = ImGui.WindowFlags_NoCollapse
  | ImGui.WindowFlags_NoScrollbar | ImGui.WindowFlags_NoScrollWithMouse | ImGui.WindowFlags_NoSavedSettings

local function draw_main()
  if state.place_window then
    state.place_window = false
    if settings.dock_id ~= 0 then
      state.set_dock = settings.dock_id -- reopen in the docker it was in
    else
      place_window()
    end
  elseif state.apply_size then
    state.apply_size = false
    ImGui.SetNextWindowSize(ctx, settings.win_w, settings.win_h, ImGui.Cond_Always)
  end
  if state.refocus then
    state.refocus = false
    ImGui.SetNextWindowFocus(ctx)
  end
  if state.set_dock then
    local id = state.set_dock
    state.set_dock = nil
    ImGui.SetNextWindowDockID(ctx, id)
  end
  if settings.dock_id == 0 then ImGui.SetNextWindowSizeConstraints(ctx, 420, 300, 1e5, 1e5) end
  local visible, open = ImGui.Begin(ctx, SCRIPT_NAME .. '###hasy_plugin_picker', true, MAIN_FLAGS)
  if not open then state.open = false end
  -- ReaImGui: only call End (and query the window) when Begin returned true.
  -- A docked picker in a hidden docker returns false.
  if not visible then return end
  -- remember the docker, so the picker reopens there
  local dock_id = ImGui.IsWindowDocked(ctx) and ImGui.GetWindowDockID(ctx) or 0
  if dock_id ~= settings.dock_id then
    settings.dock_id = dock_id
    save_settings()
  end
  do
    local win_w, win_h = ImGui.GetWindowSize(ctx)
    local wx, wy = ImGui.GetWindowPos(ctx)
    state.win_rect = { wx, wy, wx + win_w, wy + win_h }
    if dock_id == 0 and not ImGui.IsPopupOpen(ctx, 'Settings') then settings.win_w, settings.win_h = win_w, win_h end

    local popup_was_open = any_popup_open()
    local list = compute_filtered()
    if state.sel > #list then state.sel = #list end
    if state.sel < 1 and #list > 0 then state.sel = 1 end

    draw_header()
    draw_tabs()
    ImGui.Separator(ctx)
    local _, avail_h = ImGui.GetContentRegionAvail(ctx)
    draw_grid(list, avail_h - footer_height())
    draw_footer(#list, win_w < 560)

    draw_add_modal(win_w, win_h)
    draw_rename_modal()
    draw_groups_modal()
    draw_settings_modal()
    handle_track_drag()
    handle_keys(list, popup_was_open)
  end
  ImGui.End(ctx)
end

-- Toolbar on/off state. Besides the script's own action, refresh every
-- toolbar so buttons for custom actions (macros) that run it update too.
local _, _, ACTION_SECTION, ACTION_CMD = r.get_action_context()
local function set_toggle(on)
  -- 1 = running the action again closes the picker; each call replaces the
  -- options, so it must be passed together with 4 (on)
  if r.set_action_options then r.set_action_options(on and (1 | 4) or 8) end
  if ACTION_CMD and ACTION_CMD > 0 then
    r.SetToggleCommandState(ACTION_SECTION, ACTION_CMD, on and 1 or 0)
    r.RefreshToolbar2(ACTION_SECTION, ACTION_CMD)
  end
  r.RefreshToolbar(0)
end

local function frame()
  state.frame = state.frame + 1
  loads_this_frame = 0
  if not ImGui.IsMouseDown(ctx, 0) then
    if state.dragging and state.reorder_target then
      move_plugin(state.dragging, state.reorder_target.name, state.reorder_target.after)
    end
    state.dragging, state.reorder_target = nil, nil
  end

  ImGui.PushFont(ctx, nil, settings.font_size)
  local n_colors, n_vars = push_theme()
  if cap then draw_capture_ui() else draw_main() end
  ImGui.PopStyleVar(ctx, n_vars)
  ImGui.PopStyleColor(ctx, n_colors)
  ImGui.PopFont(ctx)

  if cap then process_capture() end
end

local ERROR_LOG = DATA_DIR .. '/error.log'
local function report_error(err)
  local msg = ('%s %s\n%s\n'):format(SCRIPT_NAME, VERSION, tostring(err))
  local f = io.open(ERROR_LOG, 'w')
  if f then f:write(os.date('%Y-%m-%d %H:%M:%S'), '\n', msg) f:close() end
  r.ShowConsoleMsg(msg .. 'Saved to ' .. ERROR_LOG .. '\n')
end

local function loop()
  local ok, err = xpcall(frame, debug.traceback)
  if not ok then
    report_error(err)
    set_toggle(false)
    return
  end
  if state.open then
    r.defer(loop)
  else
    set_toggle(false) -- right away, so toolbar buttons update as the window closes
  end
end

local function on_exit()
  if cap then capture_close_current() end
  save_settings()
  set_toggle(false)
end

-- Running the action again while it's open closes it (toggle).
set_toggle(true)
r.atexit(on_exit)
r.defer(loop)
