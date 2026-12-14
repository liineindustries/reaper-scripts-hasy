-- @description Sample Browser - organized sample library with waveform preview
-- @author Hasy Miller
-- @version 0.1.10
-- @changelog
--   Shared look with the other Hasy scripts: same theme, type scale and error/favorite colors.
--   Settings moved from the footer to a gear at the top right, like the other Hasy scripts.
-- @link GitHub https://github.com/liineindustries/reaper-scripts-hasy
-- @about
--   A clean sample browser for REAPER.
--   Add the folders where you keep your samples, browse them in a folder tree,
--   search across everything, preview with a waveform and drag samples onto tracks.
--
--   Requires ReaImGui 0.10+. Previewing needs the SWS extension.

local r = reaper
local SCRIPT_NAME = 'Sample Browser'
local VERSION = '0.1.10'

if not r.ImGui_GetBuiltinPath then
  r.MB('Sample Browser needs ReaImGui 0.10 or newer.\nInstall it with ReaPack (ReaTeam Extensions).', SCRIPT_NAME, 0)
  return
end
package.path = r.ImGui_GetBuiltinPath() .. '/?.lua'
local ImGui = require 'imgui' '0.10'

local OS = r.GetOS()
local IS_MAC = OS:find('OSX') ~= nil or OS:find('macOS') ~= nil
local IS_WIN = OS:find('Win') ~= nil
local SEP = IS_WIN and '\\' or '/'
local HAS_PREVIEW = r.CF_CreatePreview ~= nil
local FILE_MANAGER = IS_MAC and 'Finder' or (IS_WIN and 'Explorer' or 'file manager')

local AUDIO_EXT = {
  wav = true, wave = true, aif = true, aiff = true, aifc = true, flac = true, mp3 = true, ogg = true,
  opus = true, wv = true, w64 = true, caf = true, rex = true, rx2 = true, m4a = true,
}
local MIDI_EXT = { mid = true, midi = true }

------------------------------------------------------------------------
-- Paths & persistence
------------------------------------------------------------------------
local DATA_DIR = r.GetResourcePath() .. '/Data/hasy_SampleBrowser'
local LIB_FILE = DATA_DIR .. '/library.lua'
local SETTINGS_FILE = DATA_DIR .. '/settings.lua'
r.RecursiveCreateDirectory(DATA_DIR, 0)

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
  col_accent = 0x00B8EBFF,
  col_bg     = 0x101112FF,
  col_panel  = 0x232428FF,
  col_frame  = 0x2E2F34FF,
  col_text   = 0xE6E6E6FF,
}

local DEFAULT_SETTINGS = {
  font_size = 14,
  sidebar_w = 250,
  tree_h = 220,           -- folder panel height in the narrow (stacked) layout
  show_sidebar = true,
  autoplay = true,
  loop = false,
  volume = 0.8,
  clean_names = true,     -- show underscores as spaces
  show_ext = true,        -- show the file extension badge
  hide_clutter = true,    -- hide "peaks" folders, hidden files and macOS "._" files
  search_scope = 'folder', -- 'folder' | 'all'
  type_filter = 'all',    -- 'all' | 'audio' | 'midi'
  last_root = nil, last_path = nil,
}
for k, v in pairs(DEFAULT_COLORS) do DEFAULT_SETTINGS[k] = v end

local settings = read_table(SETTINGS_FILE) or {}
for k, v in pairs(DEFAULT_SETTINGS) do
  if settings[k] == nil then settings[k] = v end
end
local function save_settings() write_table(SETTINGS_FILE, settings) end

-- Colors you can give a library folder.
local FOLDER_COLORS = {
  0x2EC4A6FF, 0x5B9CF6FF, 0xA78BFAFF, 0xF472B6FF,
  0xF59E0BFF, 0xEF6A5AFF, 0x84CC16FF, 0x94A3B8FF,
}

------------------------------------------------------------------------
-- Library: your folders, favorites and recently used samples
------------------------------------------------------------------------
local lib = read_table(LIB_FILE) or {}
lib.roots = lib.roots or {}         -- { path, name, color }
lib.favorites = lib.favorites or {} -- [path] = true
lib.recent = lib.recent or {}       -- paths, newest first

local function save_lib() write_table(LIB_FILE, lib) end

local function trim(s) return (s:gsub('^%s+', ''):gsub('%s+$', '')) end

local function normalize_path(p)
  p = trim(p or '')
  if IS_WIN then p = p:gsub('/', '\\') end
  while #p > 1 and (p:sub(-1) == '/' or p:sub(-1) == '\\') and not p:match('^%a:\\$') do p = p:sub(1, -2) end
  return p
end

local function join(a, b) return a .. SEP .. b end
local function basename(p) return p:match('([^/\\]+)$') or p end
local function dirname(p) return p:match('^(.*)[/\\][^/\\]+$') or p end

local function dir_exists(p)
  if r.EnumerateSubdirectories(p, 0) or r.EnumerateFiles(p, 0) then return true end
  return os.rename(p, p) and true or false
end

local function is_inside(path, folder)
  return path == folder or path:sub(1, #folder + 1) == folder .. SEP
end

local function root_for_path(p)
  local best
  for _, root in ipairs(lib.roots) do
    if is_inside(p, root.path) and (not best or #root.path > #best.path) then best = root end
  end
  return best
end

local function display_name(name)
  if not settings.clean_names then return name end
  return (name:gsub('_+', ' '):gsub('%s%s+', ' '))
end

-- Sort key that orders "Kick 2" before "Kick 10".
local function natural_key(s)
  return (s:lower():gsub('%d+', function(d) return #d < 12 and ('0'):rep(12 - #d) .. d or d end))
end

------------------------------------------------------------------------
-- Folder scanning
------------------------------------------------------------------------
local dircache = {}   -- path -> { dirs = {names}, files = {names} }
local indexes = {}    -- root path -> { files = {entries}, done, co }
local info = {}       -- file path -> { len, qn, sr, ch, size }

local function is_clutter_dir(d)
  if not settings.hide_clutter then return false end
  local l = d:lower()
  return d:sub(1, 1) == '.' or l == 'peaks' or l == 'reapeaks' or l == '__macosx'
end

local function list_dir(path)
  local c = dircache[path]
  if c then return c end
  c = { dirs = {}, files = {} }
  local i = 0
  while true do
    local d = r.EnumerateSubdirectories(path, i)
    if not d then break end
    if not is_clutter_dir(d) then c.dirs[#c.dirs + 1] = d end
    i = i + 1
  end
  i = 0
  while true do
    local f = r.EnumerateFiles(path, i)
    if not f then break end
    local ext = f:match('%.([^.]+)$')
    ext = ext and ext:lower()
    local hidden = settings.hide_clutter and f:sub(1, 1) == '.'
    if ext and (AUDIO_EXT[ext] or MIDI_EXT[ext]) and not hidden then c.files[#c.files + 1] = f end
    i = i + 1
  end
  local function by_name(a, b) return natural_key(a) < natural_key(b) end
  table.sort(c.dirs, by_name)
  table.sort(c.files, by_name)
  dircache[path] = c
  return c
end

local function make_entry(root, dir, f)
  local ext = (f:match('%.([^.]+)$') or ''):lower()
  local base = #ext > 0 and f:sub(1, #f - #ext - 1) or f
  local rel = (root and is_inside(dir, root.path)) and dir:sub(#root.path + 2) or dir
  return {
    kind = MIDI_EXT[ext] and 'midi' or 'audio',
    name = f, base = base, ext = ext, dir = dir, rel = rel,
    path = join(dir, f), root = root,
    nkey = natural_key(f),
    search = ((rel .. ' ' .. base):lower():gsub('[_%-]', ' ')),
  }
end

local function make_dir_entry(root, dir, d)
  return { kind = 'dir', name = d, base = d, path = join(dir, d), dir = dir, root = root, rel = '', nkey = natural_key(d) }
end

local function entry_from_path(p)
  return make_entry(root_for_path(p), dirname(p), basename(p))
end

-- Builds (step by step, a directory per step) the list of every sample under a root.
local function get_index(root)
  local idx = indexes[root.path]
  if idx then return idx end
  idx = { files = {}, done = false }
  idx.co = coroutine.create(function()
    local stack = { root.path }
    while #stack > 0 do
      local dir = table.remove(stack)
      local c = list_dir(dir)
      for _, f in ipairs(c.files) do idx.files[#idx.files + 1] = make_entry(root, dir, f) end
      for j = #c.dirs, 1, -1 do stack[#stack + 1] = join(dir, c.dirs[j]) end
      coroutine.yield()
    end
  end)
  indexes[root.path] = idx
  return idx
end

local function step_indexes(budget)
  local t0 = r.time_precise()
  local busy = false
  for _, idx in pairs(indexes) do
    while not idx.done and r.time_precise() - t0 < budget do
      local ok = coroutine.resume(idx.co)
      if not ok or coroutine.status(idx.co) == 'dead' then idx.done = true end
    end
    if not idx.done then busy = true end
  end
  return busy
end

local function refresh_all()
  for p in pairs(dircache) do r.EnumerateFiles(p, -1) end
  dircache, indexes, info = {}, {}, {}
  for _, root in ipairs(lib.roots) do root._missing = not dir_exists(root.path) end
end

local function load_info(e)
  local t = {}
  local f = io.open(e.path, 'rb')
  if f then t.size = f:seek('end'); f:close() end
  local src = r.PCM_Source_CreateFromFile(e.path)
  if src then
    t.len, t.qn = r.GetMediaSourceLength(src)
    t.sr = r.GetMediaSourceSampleRate(src)
    t.ch = r.GetMediaSourceNumChannels(src)
    if r.CF_GetMediaSourceBitDepth then t.bits = r.CF_GetMediaSourceBitDepth(src) end
    r.PCM_Source_Destroy(src)
  end
  info[e.path] = t
end

local function fmt_len(t)
  if not t or not t.len then return '' end
  if t.qn then
    local bars = math.floor(t.len / 4 * 100 + 0.5) / 100
    return bars == 1 and '1 bar' or ('%g bars'):format(bars)
  end
  local s = t.len
  if s < 10 then return ('%.2fs'):format(s) end
  if s < 60 then return ('%.1fs'):format(s) end
  return ('%d:%02d'):format(math.floor(s / 60), math.floor(s % 60))
end

local function fmt_format(e, t)
  if e.kind == 'midi' then return 'MIDI' end
  if not t or not t.sr or t.sr <= 0 then return '' end
  local sr = ('%gk'):format(math.floor(t.sr / 100 + 0.5) / 10)
  local ch = t.ch == 1 and 'Mono' or (t.ch == 2 and 'Stereo' or ((t.ch or 0) .. 'ch'))
  return sr .. '  ' .. ch
end

local function fmt_size(t)
  if not t or not t.size then return '' end
  local b = t.size
  if b < 1024 * 1024 then return ('%d KB'):format(math.max(1, math.floor(b / 1024 + 0.5))) end
  return ('%.1f MB'):format(b / 1024 / 1024)
end

------------------------------------------------------------------------
-- ImGui context & state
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
  loc = nil,          -- { kind = 'folder', root, path } | { kind = 'fav' } | { kind = 'recent' }
  list = {},
  list_dirty = true,
  list_t = 0,
  sel = 0,
  sel_path = nil,
  scroll_to_sel = false,
  sort_col = 1, sort_desc = false,
  reveal = nil,       -- folder the tree should expand to
  drag = nil,         -- sample being dragged out of the browser
  info_want = {},
  toast = nil, toast_t = 0,
  search_active = false,
  focus_search = false,
  compact = false,    -- narrow window (docked at the side): stacked layout
}

-- Below this width the browser stacks folders above the list instead of beside it.
local COMPACT_W = 600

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

local function dim_text(a) return with_alpha(settings.col_text, a or 0.45) end
local function root_color(root) return (root and root.color) or settings.col_accent end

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
-- Icons (drawn, so they look the same with any font)
------------------------------------------------------------------------
local function icon_play(dl, cx, cy, s, col)
  ImGui.DrawList_AddTriangleFilled(dl, cx - s * 0.35, cy - s * 0.45, cx - s * 0.35, cy + s * 0.45, cx + s * 0.45, cy, col)
end

local function icon_stop(dl, cx, cy, s, col)
  local h = s * 0.36
  ImGui.DrawList_AddRectFilled(dl, cx - h, cy - h, cx + h, cy + h, col, 2)
end

local function icon_star(dl, cx, cy, rad, col, filled)
  local pts = {}
  for i = 0, 9 do
    local a = -math.pi / 2 + i * math.pi / 5
    local rr = (i % 2 == 0) and rad or rad * 0.45
    pts[#pts + 1] = { cx + math.cos(a) * rr, cy + math.sin(a) * rr }
  end
  if filled then
    ImGui.DrawList_PathClear(dl)
    for i = 2, 10, 2 do ImGui.DrawList_PathLineTo(dl, pts[i][1], pts[i][2]) end
    ImGui.DrawList_PathFillConvex(dl, col)
    for i = 1, 9, 2 do
      local prev, nxt = pts[(i - 2) % 10 + 1], pts[i % 10 + 1]
      ImGui.DrawList_AddTriangleFilled(dl, pts[i][1], pts[i][2], nxt[1], nxt[2], prev[1], prev[2], col)
    end
  else
    ImGui.DrawList_PathClear(dl)
    for _, p in ipairs(pts) do ImGui.DrawList_PathLineTo(dl, p[1], p[2]) end
    ImGui.DrawList_PathStroke(dl, col, ImGui.DrawFlags_Closed, 1.2)
  end
end

local function icon_folder(dl, x, cy, s, col)
  local w, h = s, s * 0.78
  local y = cy - h / 2
  ImGui.DrawList_AddRectFilled(dl, x, y, x + w * 0.45, y + h * 0.3, col, 1.5)
  ImGui.DrawList_AddRectFilled(dl, x, y + h * 0.18, x + w, y + h, col, 2)
end

local function icon_wave(dl, x, cy, s, col)
  local hs = { 0.35, 0.8, 0.5, 1.0, 0.45 }
  local bw = s / 9
  for i, hh in ipairs(hs) do
    local bx = x + (i - 1) * bw * 2
    local half = s * 0.5 * hh
    ImGui.DrawList_AddRectFilled(dl, bx, cy - half, bx + bw, cy + half, col, bw / 2)
  end
end

-- Animated bars for the sample that's playing.
local function icon_playing(dl, x, cy, s, col)
  local t = ImGui.GetTime(ctx)
  local bw = s / 5.5
  for i = 0, 2 do
    local hh = 0.35 + 0.65 * math.abs(math.sin(t * 5 + i * 1.7))
    local bx = x + i * bw * 2
    ImGui.DrawList_AddRectFilled(dl, bx, cy + s * 0.5 - s * hh, bx + bw, cy + s * 0.5, col, 1)
  end
end

local function icon_midi(dl, x, cy, s, col)
  local h = s * 0.8
  local y = cy - h / 2
  ImGui.DrawList_AddRect(dl, x, y, x + s, y + h, col, 2, 0, 1.2)
  for i = 1, 3 do
    local kx = x + s * i / 4
    ImGui.DrawList_AddLine(dl, kx, y + 1, kx, y + h - 1, col, 1)
    ImGui.DrawList_AddRectFilled(dl, kx - s * 0.07, y, kx + s * 0.07, y + h * 0.55, col)
  end
end

local function icon_loop(dl, cx, cy, s, col)
  local rr = s * 0.38
  ImGui.DrawList_PathClear(dl)
  ImGui.DrawList_PathArcTo(dl, cx, cy, rr, math.pi * 0.15, math.pi * 1.75, 16)
  ImGui.DrawList_PathStroke(dl, col, 0, 1.6)
  local ax, ay = cx + math.cos(math.pi * 1.75) * rr, cy + math.sin(math.pi * 1.75) * rr
  ImGui.DrawList_AddTriangleFilled(dl, ax - s * 0.2, ay - s * 0.08, ax + s * 0.1, ay - s * 0.2, ax + s * 0.06, ay + s * 0.14, col)
end

local function icon_chevron_up(dl, cx, cy, s, col)
  ImGui.DrawList_PathClear(dl)
  ImGui.DrawList_PathLineTo(dl, cx - s * 0.32, cy + s * 0.16)
  ImGui.DrawList_PathLineTo(dl, cx, cy - s * 0.16)
  ImGui.DrawList_PathLineTo(dl, cx + s * 0.32, cy + s * 0.16)
  ImGui.DrawList_PathStroke(dl, col, 0, 1.8)
end

local function icon_refresh(dl, cx, cy, s, col)
  local rr = s * 0.34
  ImGui.DrawList_PathClear(dl)
  ImGui.DrawList_PathArcTo(dl, cx, cy, rr, math.pi * 0.25, math.pi * 1.85, 16)
  ImGui.DrawList_PathStroke(dl, col, 0, 1.6)
  local ax, ay = cx + math.cos(math.pi * 1.85) * rr, cy + math.sin(math.pi * 1.85) * rr
  ImGui.DrawList_AddTriangleFilled(dl, ax - s * 0.16, ay - s * 0.16, ax + s * 0.16, ay - s * 0.06, ax, ay + s * 0.16, col)
end

local function icon_plus(dl, cx, cy, s, col)
  local h = s * 0.32
  ImGui.DrawList_AddLine(dl, cx - h, cy, cx + h, cy, col, 1.8)
  ImGui.DrawList_AddLine(dl, cx, cy - h, cx, cy + h, col, 1.8)
end

local function icon_sidebar(dl, cx, cy, s, col)
  local w, h = s * 0.8, s * 0.64
  local x1, y1 = cx - w / 2, cy - h / 2
  ImGui.DrawList_AddRect(dl, x1, y1, x1 + w, y1 + h, col, 2, 0, 1.4)
  ImGui.DrawList_AddRectFilled(dl, x1, y1, x1 + w * 0.36, y1 + h, col, 2)
end

local function icon_clock(dl, cx, cy, s, col)
  local rr = s * 0.42
  ImGui.DrawList_AddCircle(dl, cx, cy, rr, col, 0, 1.4)
  ImGui.DrawList_AddLine(dl, cx, cy, cx, cy - rr * 0.6, col, 1.4)
  ImGui.DrawList_AddLine(dl, cx, cy, cx + rr * 0.5, cy, col, 1.4)
end

local function icon_search(dl, cx, cy, s, col)
  local rr = s * 0.3
  ImGui.DrawList_AddCircle(dl, cx - s * 0.08, cy - s * 0.08, rr, col, 0, 1.5)
  ImGui.DrawList_AddLine(dl, cx + rr * 0.55, cy + rr * 0.55, cx + s * 0.4, cy + s * 0.4, col, 1.8)
end

-- A square button with a drawn icon. `on` highlights it as an active toggle.
local function icon_gear(dl, cx, cy, sz, col)
  local ro, ri = sz * 0.42, sz * 0.3
  for i = 0, 7 do
    local a = i * math.pi / 4
    ImGui.DrawList_AddLine(dl, cx + math.cos(a) * ri, cy + math.sin(a) * ri,
      cx + math.cos(a) * ro, cy + math.sin(a) * ro, col, 2.2)
  end
  ImGui.DrawList_AddCircle(dl, cx, cy, ri, col, 0, 1.6)
  ImGui.DrawList_AddCircle(dl, cx, cy, sz * 0.11, col, 0, 1.3)
end

local function icon_button(id, draw, on, tip, size)
  size = size or ImGui.GetFrameHeight(ctx)
  local pressed = ImGui.InvisibleButton(ctx, id, size, size)
  local hovered, active = ImGui.IsItemHovered(ctx), ImGui.IsItemActive(ctx)
  local x1, y1 = ImGui.GetItemRectMin(ctx)
  local dl = ImGui.GetWindowDrawList(ctx)
  local a = settings.col_accent
  local bgc = on and with_alpha(a, active and 0.4 or (hovered and 0.3 or 0.2))
    or (active and with_alpha(a, 0.35) or (hovered and lighten(settings.col_frame, 0.08) or settings.col_frame))
  ImGui.DrawList_AddRectFilled(dl, x1, y1, x1 + size, y1 + size, bgc, 6)
  draw(dl, x1 + size / 2, y1 + size / 2, size * 0.62, on and a or (hovered and settings.col_text or dim_text(0.75)))
  if tip and hovered then ImGui.SetTooltip(ctx, tip) end
  return pressed
end

local function button_width(label)
  local fpx = ImGui.GetStyleVar(ctx, ImGui.StyleVar_FramePadding)
  return ImGui.CalcTextSize(ctx, label) + fpx * 2
end

-- Joined toggle buttons, e.g. All | Audio | MIDI. Returns the new value.
local function segmented(id, options, value)
  ImGui.PushStyleVar(ctx, ImGui.StyleVar_ItemSpacing, 2, 0)
  for i, o in ipairs(options) do
    if i > 1 then ImGui.SameLine(ctx) end
    local on = value == o[1]
    if on then
      ImGui.PushStyleColor(ctx, ImGui.Col_Button, with_alpha(settings.col_accent, 0.24))
      ImGui.PushStyleColor(ctx, ImGui.Col_ButtonHovered, with_alpha(settings.col_accent, 0.34))
      ImGui.PushStyleColor(ctx, ImGui.Col_Text, lighten(settings.col_accent, 0.35))
    end
    if ImGui.Button(ctx, o[2] .. '##' .. id .. i) then value = o[1] end
    if on then ImGui.PopStyleColor(ctx, 3) end
    if o[3] and ImGui.IsItemHovered(ctx) then ImGui.SetTooltip(ctx, o[3]) end
  end
  ImGui.PopStyleVar(ctx)
  return value
end

-- A button that looks like a lit segment when `on`. Returns true when clicked.
local function toggle_button(label, on, tip)
  if on then
    ImGui.PushStyleColor(ctx, ImGui.Col_Button, with_alpha(settings.col_accent, 0.24))
    ImGui.PushStyleColor(ctx, ImGui.Col_ButtonHovered, with_alpha(settings.col_accent, 0.34))
    ImGui.PushStyleColor(ctx, ImGui.Col_Text, lighten(settings.col_accent, 0.35))
  end
  local pressed = ImGui.Button(ctx, label)
  if on then ImGui.PopStyleColor(ctx, 3) end
  if tip and ImGui.IsItemHovered(ctx) then ImGui.SetTooltip(ctx, tip) end
  return pressed
end

local function segmented_width(options)
  local w = 0
  for _, o in ipairs(options) do w = w + button_width(o[2]) end
  return w + 2 * (#options - 1)
end

------------------------------------------------------------------------
-- Preview (SWS) & waveform
------------------------------------------------------------------------
local prev = {}   -- { h, src, path }
local trash = {}  -- sources to destroy a couple of frames after their preview stopped
local wave = nil  -- { path, src, state = 'build' | 'ready' | 'none', len, maxs, mins, n, peak }
local WAVE_POINTS = 1400

local function preview_release()
  if prev.src then trash[#trash + 1] = { src = prev.src, frame = state.frame } end
  prev = {}
end

local function preview_stop()
  if prev.h then r.CF_Preview_Stop(prev.h) end
  preview_release()
end

-- Current position of the preview, or nil if nothing is playing.
local function preview_pos()
  if not prev.h then return nil end
  local ok, pos = r.CF_Preview_GetValue(prev.h, 'D_POSITION')
  if not ok then preview_release() return nil end
  return pos
end

local function preview_play(e, start_pos)
  if not HAS_PREVIEW or not e or e.kind == 'dir' then return end
  preview_stop()
  local src = r.PCM_Source_CreateFromFile(e.path)
  if not src then toast('Could not open ' .. e.name) return end
  local h = r.CF_CreatePreview(src)
  if not h then r.PCM_Source_Destroy(src) return end
  r.CF_Preview_SetValue(h, 'D_VOLUME', settings.volume)
  r.CF_Preview_SetValue(h, 'B_LOOP', settings.loop and 1 or 0)
  if e.kind == 'midi' then
    -- MIDI has no sound of its own: play it through the selected track's instrument
    local tr = r.GetSelectedTrack(0, 0) or r.GetLastTouchedTrack()
    if tr then r.CF_Preview_SetOutputTrack(h, 0, tr) end
  end
  if start_pos and start_pos > 0 then r.CF_Preview_SetValue(h, 'D_POSITION', start_pos) end
  r.CF_Preview_Play(h)
  prev = { h = h, src = src, path = e.path }
end

local function empty_trash()
  for i = #trash, 1, -1 do
    if state.frame - trash[i].frame > 2 then
      r.PCM_Source_Destroy(trash[i].src)
      table.remove(trash, i)
    end
  end
end

local function wave_free()
  if wave and wave.src then r.PCM_Source_Destroy(wave.src) end
  wave = nil
end

local function wave_fetch()
  local w = wave
  local n, ch = WAVE_POINTS, w.ch
  local buf = r.new_array(n * ch * 2)
  local rv = r.PCM_Source_GetPeaks(w.src, n / w.len, 0, ch, n, 0, buf)
  local got = math.floor(rv) & 0xFFFFF
  local t = buf.table()
  local maxs, mins, peak = {}, {}, 0
  local min_off = n * ch
  for i = 1, got do
    local mx, mn = -1, 1
    for c = 1, ch do
      local hi, lo = t[(i - 1) * ch + c], t[min_off + (i - 1) * ch + c]
      if hi > mx then mx = hi end
      if lo < mn then mn = lo end
    end
    maxs[i], mins[i] = mx, mn
    peak = math.max(peak, math.abs(mx), math.abs(mn))
  end
  w.maxs, w.mins, w.n, w.peak = maxs, mins, got, peak
  w.state = got > 0 and 'ready' or 'none'
  r.PCM_Source_Destroy(w.src)
  w.src = nil
end

local function wave_load(e)
  wave_free()
  if not e or e.kind ~= 'audio' then return end
  wave = { path = e.path, state = 'none' }
  local src = r.PCM_Source_CreateFromFile(e.path)
  if not src then return end
  wave.src = src
  wave.len = r.GetMediaSourceLength(src)
  wave.ch = math.max(1, math.min(2, r.GetMediaSourceNumChannels(src)))
  if not wave.len or wave.len <= 0 then wave_free() return end
  if r.PCM_Source_BuildPeaks(src, 0) ~= 0 then wave.state = 'build' else wave_fetch() end
end

local function wave_step()
  if wave and wave.state == 'build' then
    if r.PCM_Source_BuildPeaks(wave.src, 1) == 0 then
      r.PCM_Source_BuildPeaks(wave.src, 2)
      wave_fetch()
    end
  end
end

------------------------------------------------------------------------
-- Inserting samples
------------------------------------------------------------------------
local function push_recent(path)
  for i = #lib.recent, 1, -1 do
    if lib.recent[i] == path then table.remove(lib.recent, i) end
  end
  table.insert(lib.recent, 1, path)
  while #lib.recent > 50 do table.remove(lib.recent) end
  save_lib()
end

-- track: nil = first selected / last touched track (a new track if there's none)
-- pos: nil = edit cursor
local function insert_sample(e, track, pos)
  if not e or e.kind == 'dir' then return false end
  r.Undo_BeginBlock()
  r.PreventUIRefresh(1)
  local old_cursor = r.GetCursorPosition()
  track = track or r.GetSelectedTrack(0, 0) or r.GetLastTouchedTrack()
  if not track then
    r.InsertTrackAtIndex(r.CountTracks(0), true)
    track = r.GetTrack(0, r.CountTracks(0) - 1)
  end
  r.SetOnlyTrackSelected(track)
  r.Main_OnCommand(40914, 0) -- Track: Set first selected track as last touched track
  if pos then r.SetEditCurPos(pos, false, false) end
  r.SelectAllMediaItems(0, false)
  r.InsertMedia(e.path, 0)
  if pos then r.SetEditCurPos(old_cursor, false, false) end
  r.PreventUIRefresh(-1)
  r.UpdateArrange()
  r.Undo_EndBlock('Insert sample: ' .. e.name, -1)
  push_recent(e.path)
  toast('Inserted ' .. display_name(e.base))
  return true
end

-- Drop at the mouse: arrange view = on that track at the mouse position,
-- track panel / mixer = on that track at the edit cursor, empty arrange = new track.
local function drop_target()
  local mx, my = r.GetMousePosition()
  local tr, what = r.GetThingFromPoint(mx, my)
  what = what or ''
  if tr == r.GetMasterTrack(0) then return nil end
  if what:match('^arrange') then
    return { track = tr, at_mouse = true, label = tr and nil or 'New track' }
  end
  if tr and (what:match('^tcp') or what:match('^mcp')) then return { track = tr, at_mouse = false } end
  return nil
end

local function track_label(tr)
  local num = r.GetMediaTrackInfo_Value(tr, 'IP_TRACKNUMBER')
  local _, name = r.GetSetMediaTrackInfo_String(tr, 'P_NAME', '', false)
  return ('Track %d'):format(math.floor(num)) .. (name ~= '' and (': ' .. name) or '')
end

local function handle_drag()
  local e = state.drag
  if not e then return end
  local over_us = ImGui.IsWindowHovered(ctx, ImGui.HoveredFlags_AnyWindow | ImGui.HoveredFlags_AllowWhenBlockedByActiveItem)
  local target = not over_us and drop_target()
  local down = ImGui.IsMouseDown(ctx, 0)
  if r.JS_Mouse_GetState then down = (r.JS_Mouse_GetState(1) & 1) == 1 end
  if down then
    if ImGui.BeginTooltip(ctx) then
      ImGui.Text(ctx, display_name(e.base))
      if target then
        local where = target.track and track_label(target.track) or target.label
        ImGui.TextColored(ctx, settings.col_accent, '-> ' .. where .. (target.at_mouse and '' or '  (at edit cursor)'))
      else
        ImGui.TextDisabled(ctx, 'Drop on a track')
      end
      ImGui.EndTooltip(ctx)
    end
    return
  end
  state.drag = nil
  if not target then return end
  local pos
  if target.at_mouse then
    local cur = r.GetCursorPosition()
    r.Main_OnCommand(40513, 0) -- View: Move edit cursor to mouse cursor (snaps to grid if snapping is on)
    pos = r.GetCursorPosition()
    r.SetEditCurPos(cur, false, false)
  end
  insert_sample(e, target.track, pos)
end

------------------------------------------------------------------------
-- Library editing
------------------------------------------------------------------------
local function navigate(root, path)
  state.loc = { kind = 'folder', root = root, path = path }
  state.query = ''
  state.sel, state.sel_path = 0, nil
  state.list_dirty = true
  state.reveal = path
  settings.last_root, settings.last_path = root.path, path
end

local function add_root(path)
  path = normalize_path(path)
  if path == '' then return end
  for _, root in ipairs(lib.roots) do
    if root.path == path then toast('Already in your library.') return end
  end
  if not dir_exists(path) then toast('Folder not found: ' .. path) return end
  local root = { path = path, name = basename(path), color = FOLDER_COLORS[(#lib.roots % #FOLDER_COLORS) + 1] }
  lib.roots[#lib.roots + 1] = root
  save_lib()
  navigate(root, path)
  toast('Added ' .. root.name)
end

-- Opens a blocking OS dialog, so it must run outside the ImGui frame (see loop).
local function run_folder_dialog()
  if r.JS_Dialog_BrowseForFolder then
    local start = state.loc and state.loc.path or ''
    local rv, folder = r.JS_Dialog_BrowseForFolder('Add a sample folder', start)
    if rv == 1 and folder and folder ~= '' then add_root(folder) end
  else
    local ok, folder = r.GetUserInputs('Add a sample folder', 1, 'Folder path:,extrawidth=420', '')
    if ok then add_root(folder) end
  end
end

-- Buttons only ask for the dialog; loop() opens it before the next frame starts.
-- Opening it mid-frame leaves ImGui windows open while the dialog blocks.
local function browse_for_folder() state.want_browse = true end

local function remove_root(root)
  for i, rt in ipairs(lib.roots) do
    if rt == root then table.remove(lib.roots, i) break end
  end
  indexes[root.path] = nil
  if state.loc and state.loc.root == root then state.loc = nil; state.list_dirty = true end
  save_lib()
  toast('Removed ' .. root.name .. ' from the library (your files are untouched).')
end

local function move_root(root, d)
  for i, rt in ipairs(lib.roots) do
    if rt == root then
      local j = i + d
      if j >= 1 and j <= #lib.roots then lib.roots[i], lib.roots[j] = lib.roots[j], lib.roots[i] end
      break
    end
  end
  save_lib()
end

local function toggle_favorite(e)
  if lib.favorites[e.path] then lib.favorites[e.path] = nil else lib.favorites[e.path] = true end
  save_lib()
  if state.loc and state.loc.kind == 'fav' then state.list_dirty = true end
end

local function reveal_in_file_manager(path, is_file)
  if is_file and r.CF_LocateInExplorer then r.CF_LocateInExplorer(path) return end
  local dir = is_file and dirname(path) or path
  if r.CF_ShellExecute then r.CF_ShellExecute(dir)
  elseif IS_MAC then os.execute('open "' .. dir .. '"')
  elseif IS_WIN then os.execute('explorer "' .. dir .. '"') end
end

local function count_table(t)
  local n = 0
  for _ in pairs(t) do n = n + 1 end
  return n
end

------------------------------------------------------------------------
-- The list on the right
------------------------------------------------------------------------
local SORT_NAME, SORT_FOLDER, SORT_LEN, SORT_FORMAT, SORT_SIZE = 1, 2, 3, 4, 5

local function sort_list(list)
  local col, desc = state.sort_col, state.sort_desc
  local function key(e)
    if col == SORT_LEN then local t = info[e.path]; return t and t.len or -1 end
    if col == SORT_SIZE then local t = info[e.path]; return t and t.size or -1 end
    if col == SORT_FOLDER then return natural_key(e.rel or '') end
    if col == SORT_FORMAT then local t = info[e.path]; return (e.kind == 'midi' and 0 or 1) * 1e7 + (t and t.sr or 0) end
    return e.nkey
  end
  table.sort(list, function(a, b)
    local ad, bd = a.kind == 'dir', b.kind == 'dir'
    if ad ~= bd then return ad end
    local ka, kb = key(a), key(b)
    if ka ~= kb then
      if desc then return ka > kb end
      return ka < kb
    end
    return a.path < b.path
  end)
end

local function query_words()
  local words = {}
  for w in state.query:lower():gsub('[_%-]', ' '):gmatch('%S+') do words[#words + 1] = w end
  return words
end

local function matches(e, words)
  for _, w in ipairs(words) do
    if not e.search:find(w, 1, true) then return false end
  end
  return true
end

local function type_ok(e)
  local f = settings.type_filter
  return f == 'all' or e.kind == f
end

local function searching() return trim(state.query) ~= '' end

local function rebuild_list()
  local list = {}
  local loc = state.loc
  local words = query_words()
  state.indexing = false
  if loc and loc.kind == 'folder' then
    if #words == 0 then
      local c = list_dir(loc.path)
      for _, d in ipairs(c.dirs) do list[#list + 1] = make_dir_entry(loc.root, loc.path, d) end
      for _, f in ipairs(c.files) do
        local e = make_entry(loc.root, loc.path, f)
        if type_ok(e) then list[#list + 1] = e end
      end
    else
      local roots = settings.search_scope == 'all' and lib.roots or { loc.root }
      for _, root in ipairs(roots) do
        local idx = get_index(root)
        if not idx.done then state.indexing = true end
        local in_folder = settings.search_scope ~= 'all' and loc.path ~= root.path
        for _, e in ipairs(idx.files) do
          if type_ok(e) and (not in_folder or is_inside(e.dir, loc.path)) and matches(e, words) then
            list[#list + 1] = e
          end
        end
      end
    end
    sort_list(list)
  elseif loc and (loc.kind == 'fav' or loc.kind == 'recent') then
    local paths = {}
    if loc.kind == 'fav' then
      for p in pairs(lib.favorites) do paths[#paths + 1] = p end
    else
      paths = lib.recent
    end
    for _, p in ipairs(paths) do
      local e = entry_from_path(p)
      if type_ok(e) and matches(e, words) then list[#list + 1] = e end
    end
    if loc.kind == 'fav' then sort_list(list) end
  end
  state.list = list
  state.info_bg = {}
  if state.sort_col == SORT_LEN or state.sort_col == SORT_SIZE or state.sort_col == SORT_FORMAT then
    for _, e in ipairs(list) do
      if e.kind ~= 'dir' and info[e.path] == nil then state.info_bg[#state.info_bg + 1] = e end
    end
  end
  -- keep the same sample selected if it's still there
  state.sel = 0
  if state.sel_path then
    for i, e in ipairs(list) do
      if e.path == state.sel_path then state.sel = i break end
    end
  end
  state.list_dirty = false
  state.list_t = r.time_precise()
end

local function select_index(i, play)
  local e = state.list[i]
  if not e then return end
  local changed = state.sel_path ~= e.path
  state.sel, state.sel_path = i, e.path
  if e.kind == 'dir' then return end
  if changed then wave_load(e) end
  if play then preview_play(e) end
end

local function open_entry(e)
  if not e then return end
  if e.kind == 'dir' then navigate(e.root or root_for_path(e.path), e.path)
  else insert_sample(e) end
end

local function go_up()
  local loc = state.loc
  if not loc or loc.kind ~= 'folder' or loc.path == loc.root.path then return end
  local from = loc.path
  navigate(loc.root, dirname(loc.path))
  state.sel_path = from -- select the folder we came from
end

------------------------------------------------------------------------
-- Sidebar
------------------------------------------------------------------------
local function section_label(text)
  ImGui.PushFont(ctx, nil, fs(FS.tiny))
  ImGui.TextColored(ctx, dim_text(0.5), text)
  ImGui.PopFont(ctx)
end

local rename_root_target, rename_buf = nil, ''

local function draw_root_menu(root)
  if ImGui.MenuItem(ctx, 'Rename...') then
    rename_root_target, rename_buf = root, root.name
    state.open_rename = true
  end
  if ImGui.BeginMenu(ctx, 'Color') then
    for i, c in ipairs(FOLDER_COLORS) do
      if i > 1 then ImGui.SameLine(ctx) end
      if ImGui.ColorButton(ctx, '##col' .. i, c, ImGui.ColorEditFlags_NoTooltip, 20, 20) then
        root.color = c
        save_lib()
        ImGui.CloseCurrentPopup(ctx)
      end
    end
    ImGui.EndMenu(ctx)
  end
  if ImGui.MenuItem(ctx, 'Show in ' .. FILE_MANAGER) then reveal_in_file_manager(root.path) end
  if ImGui.MenuItem(ctx, 'Rescan') then refresh_all(); state.list_dirty = true end
  ImGui.Separator(ctx)
  if ImGui.MenuItem(ctx, 'Move up') then move_root(root, -1) end
  if ImGui.MenuItem(ctx, 'Move down') then move_root(root, 1) end
  ImGui.Separator(ctx)
  if ImGui.MenuItem(ctx, 'Remove from library') then remove_root(root) end
end

local function draw_folder_menu(root, path)
  if ImGui.MenuItem(ctx, 'Show in ' .. FILE_MANAGER) then reveal_in_file_manager(path) end
  if ImGui.MenuItem(ctx, 'Add as library folder') then add_root(path) end
end

local TREE_FLAGS = ImGui.TreeNodeFlags_OpenOnArrow | ImGui.TreeNodeFlags_OpenOnDoubleClick
  | ImGui.TreeNodeFlags_SpanAvailWidth | ImGui.TreeNodeFlags_FramePadding

local function draw_tree_node(root, path, label, is_root)
  local c = list_dir(path)
  local loc = state.loc
  local flags = TREE_FLAGS
  if #c.dirs == 0 then flags = flags | ImGui.TreeNodeFlags_Leaf end
  if loc and loc.kind == 'folder' and loc.path == path then flags = flags | ImGui.TreeNodeFlags_Selected end
  if state.reveal and state.reveal ~= path and is_inside(state.reveal, path) then
    ImGui.SetNextItemOpen(ctx, true)
  end

  local icon_w = ImGui.GetTextLineHeight(ctx)
  local pad = (' '):rep(math.ceil((icon_w + 6) / math.max(1, (ImGui.CalcTextSize(ctx, ' ')))))
  if is_root and root._missing then ImGui.PushStyleColor(ctx, ImGui.Col_Text, dim_text(0.4)) end
  local open = ImGui.TreeNodeEx(ctx, path, pad .. label, flags)
  if is_root and root._missing then ImGui.PopStyleColor(ctx) end

  local x1, y1 = ImGui.GetItemRectMin(ctx)
  local _, y2 = ImGui.GetItemRectMax(ctx)
  local ix = x1 + ImGui.GetTreeNodeToLabelSpacing(ctx)
  local cy = (y1 + y2) / 2
  local dl = ImGui.GetWindowDrawList(ctx)
  local col = root_color(root)
  if is_root then
    ImGui.DrawList_AddCircleFilled(dl, ix + icon_w * 0.4, cy, icon_w * 0.28, root._missing and with_alpha(col, 0.35) or col)
  else
    icon_folder(dl, ix, cy, icon_w * 0.85, with_alpha(col, 0.7))
  end

  if ImGui.IsItemClicked(ctx, 0) and not ImGui.IsItemToggledOpen(ctx) then navigate(root, path) end
  if is_root and root._missing and ImGui.IsItemHovered(ctx) then
    ImGui.SetTooltip(ctx, 'Folder not found (is the drive connected?)\n' .. root.path)
  end
  if ImGui.BeginPopupContextItem(ctx) then
    if is_root then draw_root_menu(root) else draw_folder_menu(root, path) end
    ImGui.EndPopup(ctx)
  end

  if open then
    for _, d in ipairs(c.dirs) do draw_tree_node(root, join(path, d), display_name(d), false) end
    ImGui.TreePop(ctx)
  end
end

-- A full-width sidebar row with an icon, a label and a count on the right.
local function sidebar_row(id, label, count, selected, draw_icon)
  local h = ImGui.GetFrameHeight(ctx)
  local pressed = ImGui.Selectable(ctx, '##' .. id, selected, 0, 0, h)
  local x1, y1 = ImGui.GetItemRectMin(ctx)
  local x2, y2 = ImGui.GetItemRectMax(ctx)
  local dl = ImGui.GetWindowDrawList(ctx)
  local lh = ImGui.GetTextLineHeight(ctx)
  local cy = (y1 + y2) / 2
  draw_icon(dl, x1 + 10 + lh * 0.45, cy, lh)
  ImGui.DrawList_AddText(dl, x1 + 18 + lh, cy - lh / 2, settings.col_text, label)
  if count and count > 0 then
    local ct = tostring(count)
    ImGui.DrawList_AddText(dl, x2 - 8 - ImGui.CalcTextSize(ctx, ct), cy - lh / 2, dim_text(0.4), ct)
  end
  return pressed
end

local function accept_folder_drop()
  if ImGui.BeginDragDropTarget(ctx) then
    local rv, count = ImGui.AcceptDragDropPayloadFiles(ctx)
    if rv then
      for i = 0, count - 1 do
        local _, f = ImGui.GetDragDropPayloadFile(ctx, i)
        local ext = (f:match('%.([^./\\]+)$') or ''):lower()
        if not (AUDIO_EXT[ext] or MIDI_EXT[ext]) and dir_exists(f) then add_root(f) end
      end
    end
    ImGui.EndDragDropTarget(ctx)
  end
end

local function draw_sidebar(w, h)
  ImGui.PushStyleColor(ctx, ImGui.Col_ChildBg, settings.col_panel)
  local visible = ImGui.BeginChild(ctx, '##sidebar', w, h, ImGui.ChildFlags_AlwaysUseWindowPadding)
  ImGui.PopStyleColor(ctx)
  if visible then
    ImGui.PushStyleVar(ctx, ImGui.StyleVar_ItemSpacing, 6, 2)
    ImGui.PushStyleVar(ctx, ImGui.StyleVar_FramePadding, 6, 4)

    -- Library header with a "+" button on the right
    local fh = ImGui.GetFrameHeight(ctx)
    ImGui.AlignTextToFramePadding(ctx)
    section_label('LIBRARY')
    ImGui.SameLine(ctx, ImGui.GetWindowWidth(ctx) - ImGui.GetStyleVar(ctx, ImGui.StyleVar_WindowPadding) - fh)
    if icon_button('##add', icon_plus, false, 'Add a sample folder', fh) then browse_for_folder() end
    ImGui.Dummy(ctx, 0, 2)

    for _, root in ipairs(lib.roots) do
      draw_tree_node(root, root.path, root.name, true)
    end
    state.reveal = nil

    ImGui.Dummy(ctx, 0, 12)
    section_label('COLLECTIONS')
    ImGui.Dummy(ctx, 0, 2)
    local loc = state.loc
    local nfav = count_table(lib.favorites)
    if sidebar_row('fav', 'Favorites', nfav, loc and loc.kind == 'fav', function(dl, cx, cy, s)
      icon_star(dl, cx, cy, s * 0.45, THEME.star, true)
    end) then
      state.loc, state.query, state.list_dirty, state.sel = { kind = 'fav' }, '', true, 0
    end
    if sidebar_row('recent', 'Recently used', #lib.recent, loc and loc.kind == 'recent', function(dl, cx, cy, s)
      icon_clock(dl, cx, cy, s, dim_text(0.8))
    end) then
      state.loc, state.query, state.list_dirty, state.sel = { kind = 'recent' }, '', true, 0
    end

    ImGui.Dummy(ctx, 0, 12)
    ImGui.PushFont(ctx, nil, fs(FS.small))
    ImGui.PushStyleColor(ctx, ImGui.Col_Text, dim_text(0.3))
    ImGui.TextWrapped(ctx, 'Tip: drag folders here from ' .. FILE_MANAGER)
    ImGui.PopStyleColor(ctx)
    ImGui.PopFont(ctx)

    ImGui.PopStyleVar(ctx, 2)
  end
  if visible then ImGui.EndChild(ctx) end -- ReaImGui: only when BeginChild returned true
  accept_folder_drop()
end

local function draw_splitter(h)
  ImGui.SameLine(ctx, 0, 0)
  ImGui.InvisibleButton(ctx, '##split', 10, h)
  local hovered, active = ImGui.IsItemHovered(ctx), ImGui.IsItemActive(ctx)
  if hovered or active then ImGui.SetMouseCursor(ctx, ImGui.MouseCursor_ResizeEW) end
  if active then
    local dx = ImGui.GetMouseDelta(ctx)
    settings.sidebar_w = math.max(150, math.min(600, settings.sidebar_w + dx))
  end
  if hovered or active then
    local x1, y1 = ImGui.GetItemRectMin(ctx)
    local dl = ImGui.GetWindowDrawList(ctx)
    ImGui.DrawList_AddLine(dl, x1 + 5, y1 + 8, x1 + 5, y1 + h - 8, with_alpha(settings.col_accent, active and 0.9 or 0.5), 2)
  end
  ImGui.SameLine(ctx, 0, 0)
end

-- Drag handle under the folder panel in the stacked layout.
local SPLIT_H = 8
local function draw_hsplitter(max_h)
  ImGui.InvisibleButton(ctx, '##hsplit', ImGui.GetContentRegionAvail(ctx), SPLIT_H)
  local hovered, active = ImGui.IsItemHovered(ctx), ImGui.IsItemActive(ctx)
  if hovered or active then ImGui.SetMouseCursor(ctx, ImGui.MouseCursor_ResizeNS) end
  if active then
    local _, dy = ImGui.GetMouseDelta(ctx)
    settings.tree_h = math.max(80, math.min(max_h, settings.tree_h + dy))
  end
  local x1, y1 = ImGui.GetItemRectMin(ctx)
  local x2 = ImGui.GetItemRectMax(ctx)
  local cx, cy = (x1 + x2) / 2, y1 + SPLIT_H / 2
  local col = (hovered or active) and with_alpha(settings.col_accent, active and 0.9 or 0.6) or dim_text(0.18)
  ImGui.DrawList_AddLine(ImGui.GetWindowDrawList(ctx), cx - 18, cy, cx + 18, cy, col, 2)
end

------------------------------------------------------------------------
-- Top bar: breadcrumb, search, filters
------------------------------------------------------------------------
local function draw_breadcrumb(max_w)
  local loc = state.loc
  local crumbs = {}
  if not loc then
    crumbs[1] = { label = 'Library' }
  elseif loc.kind == 'fav' then
    crumbs[1] = { label = 'Favorites' }
  elseif loc.kind == 'recent' then
    crumbs[1] = { label = 'Recently used' }
  else
    crumbs[1] = { label = loc.root.name, path = loc.root.path }
    if loc.path ~= loc.root.path then
      local acc = loc.root.path
      for part in loc.path:sub(#loc.root.path + 2):gmatch('[^/\\]+') do
        acc = join(acc, part)
        crumbs[#crumbs + 1] = { label = display_name(part), path = acc }
      end
    end
  end

  -- drop crumbs from the left until it fits
  local sep_w = ImGui.CalcTextSize(ctx, '  /  ')
  local function total(from)
    local w = from > 1 and ImGui.CalcTextSize(ctx, '...') + sep_w or 0
    for i = from, #crumbs do w = w + ImGui.CalcTextSize(ctx, crumbs[i].label) + (i > from and sep_w or 0) end
    return w
  end
  local first = 1
  while first < #crumbs and total(first) > max_w do first = first + 1 end

  ImGui.AlignTextToFramePadding(ctx)
  if first > 1 then
    ImGui.TextColored(ctx, dim_text(0.4), '...')
    ImGui.SameLine(ctx, 0, 0)
    ImGui.TextColored(ctx, dim_text(0.3), '  /  ')
    ImGui.SameLine(ctx, 0, 0)
  end
  for i = first, #crumbs do
    local c = crumbs[i]
    if i > first then
      ImGui.SameLine(ctx, 0, 0)
      ImGui.TextColored(ctx, dim_text(0.3), '  /  ')
      ImGui.SameLine(ctx, 0, 0)
    end
    local last = i == #crumbs
    local col = last and settings.col_text or dim_text(0.6)
    ImGui.TextColored(ctx, col, c.label)
    if c.path and not last and loc and loc.kind == 'folder' then
      if ImGui.IsItemHovered(ctx) then
        ImGui.SetMouseCursor(ctx, ImGui.MouseCursor_Hand)
        local x1, y1 = ImGui.GetItemRectMin(ctx)
        local x2, y2 = ImGui.GetItemRectMax(ctx)
        ImGui.DrawList_AddLine(ImGui.GetWindowDrawList(ctx), x1, y2, x2, y2, dim_text(0.4), 1)
      end
      if ImGui.IsItemClicked(ctx, 0) then navigate(loc.root, c.path) end
    end
  end
end

local TYPE_OPTIONS = { { 'all', 'All' }, { 'audio', 'Audio' }, { 'midi', 'MIDI' } }
local SCOPE_OPTIONS = {
  { 'folder', 'This folder', 'Search this folder and its subfolders' },
  { 'all', 'Everywhere', 'Search all your library folders' },
}

local function draw_topbar()
  local fh = ImGui.GetFrameHeight(ctx)
  local sp = ImGui.GetStyleVar(ctx, ImGui.StyleVar_ItemSpacing)

  -- row 1: sidebar toggle, up, breadcrumb ..., refresh, settings
  if icon_button('##sidebar', icon_sidebar, settings.show_sidebar, 'Show / hide folders') then
    settings.show_sidebar = not settings.show_sidebar
  end
  ImGui.SameLine(ctx)
  local can_up = state.loc and state.loc.kind == 'folder' and state.loc.path ~= state.loc.root.path
  ImGui.BeginDisabled(ctx, not can_up)
  if icon_button('##up', icon_chevron_up, false, 'Parent folder (Backspace)') then go_up() end
  ImGui.EndDisabled(ctx)
  ImGui.SameLine(ctx, 0, 12)
  local avail = ImGui.GetContentRegionAvail(ctx)
  draw_breadcrumb(avail - (fh + sp) * 2 - 12)
  ImGui.SameLine(ctx, ImGui.GetWindowWidth(ctx) - fh * 2 - sp)
  if icon_button('##refresh', icon_refresh, false, 'Rescan folders') then
    refresh_all()
    state.list_dirty = true
    toast('Rescanned your folders.')
  end
  ImGui.SameLine(ctx, ImGui.GetWindowWidth(ctx) - fh)
  if icon_button('##settings', icon_gear, false, 'Settings') then state.open_settings = true end

  -- row 2: search, scope, type filter
  -- (narrow window: search gets its own row, the filters go on the row below)
  local type_w = segmented_width(TYPE_OPTIONS)
  local scope_w = segmented_width(SCOPE_OPTIONS)
  avail = ImGui.GetContentRegionAvail(ctx)
  local row_x = ImGui.GetCursorPosX(ctx)
  local compact = state.compact
  local in_folder = state.loc and state.loc.kind == 'folder'
  local show_scope
  if compact then
    show_scope = in_folder and scope_w + sp + type_w <= avail
  else
    show_scope = in_folder and avail > 520
  end
  local search_w = compact and avail or (avail - type_w - sp - (show_scope and (scope_w + sp) or 0))

  if state.focus_search or state.frame <= 2 then
    ImGui.SetKeyboardFocusHere(ctx)
    state.focus_search = false
  end
  ImGui.SetNextItemWidth(ctx, search_w)
  local fpx, fpy = ImGui.GetStyleVar(ctx, ImGui.StyleVar_FramePadding)
  ImGui.PushStyleVar(ctx, ImGui.StyleVar_FramePadding, fpx + fh * 0.7, fpy)
  local hint = 'Search samples...'
  if state.loc and state.loc.kind == 'folder' then
    hint = settings.search_scope == 'all' and 'Search all folders...' or ('Search in ' .. basename(state.loc.path) .. '...')
  end
  local changed
  changed, state.query = ImGui.InputTextWithHint(ctx, '##search', hint, state.query)
  ImGui.PopStyleVar(ctx)
  state.search_active = ImGui.IsItemActive(ctx)
  do
    local x1, y1 = ImGui.GetItemRectMin(ctx)
    local _, y2 = ImGui.GetItemRectMax(ctx)
    local dl = ImGui.GetWindowDrawList(ctx)
    icon_search(dl, x1 + fh * 0.5, (y1 + y2) / 2, fh * 0.62, state.search_active and settings.col_accent or dim_text(0.5))
    if state.search_active then
      local x2 = ImGui.GetItemRectMax(ctx)
      ImGui.DrawList_AddRect(dl, x1, y1, x2, y2, with_alpha(settings.col_accent, 0.7), 6, 0, 1.2)
    end
  end
  if changed then state.list_dirty = true; state.sel = 0 end

  if show_scope then
    if not compact then ImGui.SameLine(ctx) end
    local v = segmented('scope', SCOPE_OPTIONS, settings.search_scope)
    if v ~= settings.search_scope then settings.search_scope = v; state.list_dirty = true end
  end
  if compact then
    if show_scope then ImGui.SameLine(ctx, row_x + avail - type_w) end
  else
    ImGui.SameLine(ctx)
  end
  local t = segmented('type', TYPE_OPTIONS, settings.type_filter)
  if t ~= settings.type_filter then settings.type_filter = t; state.list_dirty = true end
end

------------------------------------------------------------------------
-- Sample table
------------------------------------------------------------------------
local TABLE_FLAGS = ImGui.TableFlags_ScrollY | ImGui.TableFlags_Sortable | ImGui.TableFlags_Resizable
  | ImGui.TableFlags_Hideable | ImGui.TableFlags_Reorderable | ImGui.TableFlags_RowBg
  | ImGui.TableFlags_BordersInnerV | ImGui.TableFlags_PadOuterX

local function update_sort()
  if not ImGui.TableNeedSort(ctx) then return end
  local ok, _, user_id, dir = ImGui.TableGetColumnSortSpecs(ctx, 0)
  if ok then
    state.sort_col = user_id
    state.sort_desc = dir == ImGui.SortDirection_Descending
    state.list_dirty = true
  end
end

local function entry_location(e)
  return (e.root and e.root.name or '') .. (e.rel ~= '' and ((e.root and '  /  ' or '') .. display_name(e.rel)) or '')
end

local function draw_row(dl, e, i, row_h, two_line)
  local line_h = ImGui.GetTextLineHeight(ctx)
  local selected = state.sel == i
  local playing = state.play_pos ~= nil and prev.path == e.path

  ImGui.TableNextRow(ctx, 0, row_h)
  ImGui.TableNextColumn(ctx)
  local x0, y0 = ImGui.GetCursorScreenPos(ctx)
  local cy = y0 + row_h / 2
  local text_y = cy - line_h / 2
  local flags = ImGui.SelectableFlags_SpanAllColumns | ImGui.SelectableFlags_AllowDoubleClick
  local pressed = ImGui.Selectable(ctx, '##row' .. i, selected, flags, 0, row_h)
  local star_x2 = x0 + line_h + 6
  local star_hovered = ImGui.IsItemHovered(ctx) and ImGui.GetMousePos(ctx) < star_x2

  if pressed then
    local mx = ImGui.GetMousePos(ctx)
    if e.kind ~= 'dir' and mx < star_x2 then
      toggle_favorite(e)
    elseif ImGui.IsMouseDoubleClicked(ctx, 0) then
      open_entry(e)
    else
      local replay = e.kind ~= 'dir' and settings.autoplay
      select_index(i, replay)
    end
  end
  if e.kind ~= 'dir' and ImGui.IsItemActive(ctx) and ImGui.IsMouseDragging(ctx, 0, 6) and not state.drag then
    state.drag = e
    if state.sel ~= i then select_index(i, false) end
  end
  if ImGui.BeginPopupContextItem(ctx, '##ctx' .. i) then
    if e.kind == 'dir' then
      if ImGui.MenuItem(ctx, 'Open') then open_entry(e) end
      if ImGui.MenuItem(ctx, 'Show in ' .. FILE_MANAGER) then reveal_in_file_manager(e.path) end
      if ImGui.MenuItem(ctx, 'Add as library folder') then add_root(e.path) end
    else
      if ImGui.MenuItem(ctx, 'Insert at edit cursor', 'Enter') then insert_sample(e) end
      if ImGui.MenuItem(ctx, lib.favorites[e.path] and 'Remove from Favorites' or 'Add to Favorites') then toggle_favorite(e) end
      if ImGui.MenuItem(ctx, 'Show in ' .. FILE_MANAGER) then reveal_in_file_manager(e.path, true) end
      if e.rel and e.root and (searching() or (state.loc and state.loc.kind ~= 'folder')) then
        if ImGui.MenuItem(ctx, 'Go to folder') then
          navigate(e.root, e.dir)
          state.sel_path = e.path
        end
      end
    end
    ImGui.EndPopup(ctx)
  end

  -- column 0: favorite star / folder
  local col = root_color(e.root)
  if e.kind == 'dir' then
    icon_folder(dl, x0 + 2, cy, line_h * 0.95, with_alpha(col, 0.85))
  else
    local fav = lib.favorites[e.path]
    local hov = star_hovered
    if fav then
      icon_star(dl, x0 + line_h / 2 + 1, cy, line_h * 0.42, THEME.star, true)
    elseif hov or selected then
      icon_star(dl, x0 + line_h / 2 + 1, cy, line_h * 0.42, dim_text(hov and 0.8 or 0.3), false)
    end
  end

  -- column 1: name (narrow window: the folder goes on a second line)
  if ImGui.TableNextColumn(ctx) then
    local x = ImGui.GetCursorScreenPos(ctx)
    if e.kind == 'dir' then
      ImGui.DrawList_AddText(dl, x, text_y, settings.col_text, display_name(e.name))
    else
      local cy, text_y = cy, text_y
      if two_line then
        text_y = y0 + (row_h - line_h * 2 - 2) / 2
        cy = text_y + line_h / 2
        ImGui.DrawList_AddText(dl, x + line_h + 6, text_y + line_h + 2, dim_text(0.4), entry_location(e))
      end
      if playing then
        icon_playing(dl, x, cy, line_h * 0.8, settings.col_accent)
      elseif e.kind == 'midi' then
        icon_midi(dl, x, cy, line_h * 0.85, with_alpha(col, 0.9))
      else
        icon_wave(dl, x, cy, line_h * 0.85, with_alpha(col, 0.9))
      end
      local tx = x + line_h + 6
      local name = display_name(e.base)
      ImGui.DrawList_AddText(dl, tx, text_y, playing and lighten(settings.col_accent, 0.3) or settings.col_text, name)
      if settings.show_ext and e.ext ~= '' then
        local bx = tx + ImGui.CalcTextSize(ctx, name) + 8
        local ext = e.ext:upper()
        ImGui.PushFont(ctx, nil, fs(FS.tiny))
        local ew, eh = ImGui.CalcTextSize(ctx, ext)
        ImGui.DrawList_AddRectFilled(dl, bx, cy - eh / 2 - 2, bx + ew + 8, cy + eh / 2 + 2, with_alpha(settings.col_text, 0.07), 4)
        ImGui.DrawList_AddText(dl, bx + 4, cy - eh / 2, dim_text(0.5), ext)
        ImGui.PopFont(ctx)
      end
    end
  end

  -- column 2: folder (search results, favorites, recent)
  if ImGui.TableNextColumn(ctx) and e.kind ~= 'dir' then
    local x = ImGui.GetCursorScreenPos(ctx)
    ImGui.DrawList_AddText(dl, x, text_y, dim_text(0.45), entry_location(e))
  end

  -- columns 3-5: length, format, size (loaded lazily)
  local t
  if e.kind ~= 'dir' then
    t = info[e.path]
    if t == nil then state.info_want[#state.info_want + 1] = e end
  end
  for c = 1, 3 do
    if ImGui.TableNextColumn(ctx) and t then
      local x = ImGui.GetCursorScreenPos(ctx)
      local s = c == 1 and fmt_len(t) or (c == 2 and fmt_format(e, t) or fmt_size(t))
      ImGui.DrawList_AddText(dl, x, text_y, dim_text(c == 1 and 0.7 or 0.45), s)
    end
  end
end

local function draw_table(h)
  local list = state.list
  local fh = ImGui.GetFrameHeight(ctx)
  local compact = state.compact
  local show_folder = searching() or (state.loc and state.loc.kind ~= 'folder')
  -- Narrow window: no Folder column; the folder shows under the name instead.
  local two_line = compact and show_folder
  local lh0 = ImGui.GetTextLineHeight(ctx)
  local row_h = math.floor(two_line and (lh0 * 2 + 14) or (lh0 + 12))
  -- The narrow layout is its own table, so each keeps its own column widths and hidden columns.
  local hide_narrow = compact and ImGui.TableColumnFlags_DefaultHide or 0
  ImGui.PushStyleVar(ctx, ImGui.StyleVar_CellPadding, compact and 6 or 8, 0)
  ImGui.PushStyleVar(ctx, ImGui.StyleVar_ItemSpacing, 8, 0)
  if ImGui.BeginTable(ctx, compact and '##samples_narrow' or '##samples', 6, TABLE_FLAGS, 0, h) then
    local lh = ImGui.GetTextLineHeight(ctx)
    local ch_w = ImGui.CalcTextSize(ctx, '0')
    ImGui.TableSetupColumn(ctx, '', ImGui.TableColumnFlags_WidthFixed | ImGui.TableColumnFlags_NoSort
      | ImGui.TableColumnFlags_NoResize | ImGui.TableColumnFlags_NoHide | ImGui.TableColumnFlags_NoReorder
      | ImGui.TableColumnFlags_NoHeaderLabel, lh + 4, 0)
    ImGui.TableSetupColumn(ctx, 'Name', ImGui.TableColumnFlags_WidthStretch | ImGui.TableColumnFlags_DefaultSort
      | ImGui.TableColumnFlags_NoHide, 3, SORT_NAME)
    ImGui.TableSetupColumn(ctx, 'Folder', ImGui.TableColumnFlags_WidthStretch, 1.6, SORT_FOLDER)
    ImGui.TableSetupColumn(ctx, 'Length', ImGui.TableColumnFlags_WidthFixed | ImGui.TableColumnFlags_PreferSortDescending, ch_w * 8, SORT_LEN)
    ImGui.TableSetupColumn(ctx, 'Format', ImGui.TableColumnFlags_WidthFixed | hide_narrow, ch_w * 12, SORT_FORMAT)
    ImGui.TableSetupColumn(ctx, 'Size', ImGui.TableColumnFlags_WidthFixed | ImGui.TableColumnFlags_PreferSortDescending
      | hide_narrow, ch_w * 8, SORT_SIZE)
    ImGui.TableSetupScrollFreeze(ctx, 0, 1)
    ImGui.TableSetColumnEnabled(ctx, 2, (show_folder and not compact) and true or false)
    update_sort()

    ImGui.PushStyleColor(ctx, ImGui.Col_Text, dim_text(0.55))
    ImGui.TableHeadersRow(ctx)
    ImGui.PopStyleColor(ctx)

    local dl = ImGui.GetWindowDrawList(ctx)
    ImGui.ListClipper_Begin(clipper, #list, row_h)
    if state.scroll_to_sel and state.sel > 0 then ImGui.ListClipper_IncludeItemByIndex(clipper, state.sel - 1) end
    while ImGui.ListClipper_Step(clipper) do
      local s, e = ImGui.ListClipper_GetDisplayRange(clipper)
      for i = s + 1, e do
        draw_row(dl, list[i], i, row_h, two_line)
        if state.scroll_to_sel and i == state.sel then
          ImGui.SetScrollHereY(ctx, 0.5)
          state.scroll_to_sel = false
        end
      end
    end
    state.scroll_to_sel = false

    if #list == 0 then
      ImGui.TableNextRow(ctx)
      ImGui.TableSetColumnIndex(ctx, 1)
      ImGui.Dummy(ctx, 0, 24)
      local msg
      if state.indexing then msg = 'Searching...'
      elseif searching() then msg = 'No samples match "' .. trim(state.query) .. '".'
      elseif state.loc and state.loc.kind == 'fav' then msg = 'No favorites yet. Click the star next to a sample to add it.'
      elseif state.loc and state.loc.kind == 'recent' then msg = 'Samples you insert will show up here.'
      elseif state.loc and state.loc.root._missing then msg = 'This folder can\'t be found. Is the drive connected?'
      else msg = 'This folder has no samples.' end
      ImGui.PushStyleColor(ctx, ImGui.Col_Text, dim_text(0.45))
      ImGui.TextWrapped(ctx, msg)
      ImGui.PopStyleColor(ctx)
    end
    ImGui.EndTable(ctx)
  end
  ImGui.PopStyleVar(ctx, 2)
end

------------------------------------------------------------------------
-- Preview panel
------------------------------------------------------------------------
local function draw_waveform(dl, x1, y1, x2, y2, e, pos)
  local col = root_color(e and e.root)
  ImGui.DrawList_AddRectFilled(dl, x1, y1, x2, y2, with_alpha(settings.col_bg, 0.9), 6)
  local mid = (y1 + y2) / 2
  local half = (y2 - y1) / 2 - 6
  local w = math.floor(x2 - x1 - 12)
  local wx = x1 + 6
  if not e or not wave or wave.path ~= e.path or wave.state ~= 'ready' or w <= 0 then
    ImGui.DrawList_AddLine(dl, wx, mid, wx + w, mid, dim_text(0.15), 1)
    if wave and wave.state == 'build' then
      local tw = ImGui.CalcTextSize(ctx, 'Loading waveform...')
      ImGui.DrawList_AddText(dl, (x1 + x2 - tw) / 2, mid - ImGui.GetTextLineHeight(ctx) - 4, dim_text(0.4), 'Loading waveform...')
    end
    return
  end
  local n = wave.n
  local scale = half / math.max(wave.peak, 0.05)
  local play_x = pos and wave.len > 0 and wx + w * (pos / wave.len)
  local col_played, col_rest = col, with_alpha(col, pos and 0.4 or 0.75)
  for px = 0, w - 1 do
    local i1 = math.floor(px * n / w) + 1
    local i2 = math.max(i1, math.floor((px + 1) * n / w))
    local mx, mn = -1, 1
    for i = i1, math.min(i2, n) do
      if wave.maxs[i] > mx then mx = wave.maxs[i] end
      if wave.mins[i] < mn then mn = wave.mins[i] end
    end
    local ya, yb = mid - mx * scale, mid - mn * scale
    if yb - ya < 1 then ya, yb = mid - 0.5, mid + 0.5 end
    local x = wx + px + 0.5
    ImGui.DrawList_AddLine(dl, x, ya, x, yb, (play_x and x <= play_x) and col_played or col_rest, 1)
  end
  if play_x then
    ImGui.DrawList_AddLine(dl, play_x, y1 + 3, play_x, y2 - 3, settings.col_text, 1.5)
  end
end

local function draw_preview_panel(h)
  local e = state.list[state.sel]
  if e and e.kind == 'dir' then e = nil end
  ImGui.PushStyleColor(ctx, ImGui.Col_ChildBg, settings.col_panel)
  local visible = ImGui.BeginChild(ctx, '##preview', 0, h, ImGui.ChildFlags_AlwaysUseWindowPadding,
    ImGui.WindowFlags_NoScrollbar | ImGui.WindowFlags_NoScrollWithMouse)
  ImGui.PopStyleColor(ctx)
  if visible then
    local dl = ImGui.GetWindowDrawList(ctx)
    local fh = ImGui.GetFrameHeight(ctx)
    local sp = ImGui.GetStyleVar(ctx, ImGui.StyleVar_ItemSpacing)
    local pos = e and prev.path == e.path and state.play_pos or nil
    local compact = state.compact

    -- title + details (narrow window: on two lines)
    if e then
      local t = info[e.path]
      if t == nil then load_info(e); t = info[e.path] end
      ImGui.TextColored(ctx, settings.col_text, display_name(e.base))
      local details = {}
      local function add(s) if s and s ~= '' then details[#details + 1] = s end end
      add(fmt_len(t))
      add(fmt_format(e, t))
      if t and t.bits and t.bits > 0 then add(t.bits .. '-bit') end
      add(fmt_size(t))
      add(e.ext:upper())
      if not compact then ImGui.SameLine(ctx, 0, 12) end
      ImGui.TextColored(ctx, dim_text(0.45), table.concat(details, '   '))
    else
      ImGui.TextColored(ctx, dim_text(0.4), 'Select a sample to preview it')
      if compact then
        if HAS_PREVIEW then ImGui.NewLine(ctx) else ImGui.TextColored(ctx, THEME.error, 'Install SWS to preview') end
      end
    end
    if e and e.kind == 'audio' and (not wave or wave.path ~= e.path) then wave_load(e) end

    -- waveform (click to play from there)
    local _, avail_h = ImGui.GetContentRegionAvail(ctx)
    local wave_h = math.max(24, avail_h - fh - sp)
    local avail_w = ImGui.GetContentRegionAvail(ctx)
    ImGui.InvisibleButton(ctx, '##wave', avail_w, wave_h)
    local x1, y1 = ImGui.GetItemRectMin(ctx)
    local x2, y2 = ImGui.GetItemRectMax(ctx)
    draw_waveform(dl, x1, y1, x2, y2, e, pos)
    if e and e.kind == 'audio' and wave and wave.path == e.path and wave.state == 'ready' and ImGui.IsItemHovered(ctx) then
      local mx = ImGui.GetMousePos(ctx)
      local frac = math.max(0, math.min(1, (mx - x1 - 6) / (x2 - x1 - 12)))
      ImGui.DrawList_AddLine(dl, mx, y1 + 3, mx, y2 - 3, dim_text(0.35), 1)
      if ImGui.IsItemClicked(ctx, 0) then
        local at = frac * wave.len
        if pos then r.CF_Preview_SetValue(prev.h, 'D_POSITION', at) else preview_play(e, at) end
      end
    end
    if e and ImGui.IsItemActive(ctx) and ImGui.IsMouseDragging(ctx, 0, 6) and not state.drag then state.drag = e end

    -- transport
    ImGui.BeginDisabled(ctx, not e or not HAS_PREVIEW)
    if icon_button('##play', pos and icon_stop or icon_play, pos ~= nil, pos and 'Stop (Space)' or 'Play (Space)') then
      if pos then preview_stop() else preview_play(e) end
    end
    ImGui.EndDisabled(ctx)
    ImGui.SameLine(ctx)
    if icon_button('##loop', icon_loop, settings.loop, 'Loop preview') then
      settings.loop = not settings.loop
      if prev.h then r.CF_Preview_SetValue(prev.h, 'B_LOOP', settings.loop and 1 or 0) end
    end
    -- Narrow window: shorter label, the volume slider takes the free space,
    -- and Auto-play is dropped (it's also in Settings) if there's no room.
    local insert_w = button_width('Insert')
    local right_w = fh + sp + insert_w
    local auto_label = compact and 'Auto' or 'Auto-play'
    local auto_w = button_width(auto_label)
    local vol_w = math.min(160, math.max(80, avail_w * 0.18))
    local show_auto = true
    if compact then
      local rest = avail_w - (fh + sp) * 2 - right_w - sp
      show_auto = rest - auto_w - sp >= 70
      vol_w = rest - (show_auto and (auto_w + sp) or 0)
    end
    if show_auto then
      ImGui.SameLine(ctx)
      if toggle_button(auto_label .. '##auto', settings.autoplay, 'Play samples when you select them') then
        settings.autoplay = not settings.autoplay
      end
    end
    if vol_w >= 40 then
      ImGui.SameLine(ctx, 0, compact and sp or 14)
      ImGui.SetNextItemWidth(ctx, vol_w)
      local vol_pct = math.floor(settings.volume * 100 + 0.5)
      local changed
      changed, vol_pct = ImGui.SliderInt(ctx, '##vol', vol_pct, 0, 100, compact and '%d%%' or 'Vol %d%%')
      if ImGui.IsItemHovered(ctx) then ImGui.SetTooltip(ctx, 'Preview volume') end
      if changed then
        settings.volume = vol_pct / 100
        if prev.h then r.CF_Preview_SetValue(prev.h, 'D_VOLUME', settings.volume) end
      end
    end

    if not HAS_PREVIEW and not compact then
      ImGui.SameLine(ctx, 0, 14)
      ImGui.AlignTextToFramePadding(ctx)
      ImGui.TextColored(ctx, THEME.error, 'Install SWS to preview')
    end

    ImGui.SameLine(ctx, ImGui.GetWindowWidth(ctx) - ImGui.GetStyleVar(ctx, ImGui.StyleVar_WindowPadding) - insert_w - fh - sp)
    ImGui.BeginDisabled(ctx, not e)
    local fav = e and lib.favorites[e.path]
    if icon_button('##fav', function(d, cx, cy, s, c) icon_star(d, cx, cy, s * 0.5, fav and THEME.star or c, fav) end,
        false, fav and 'Remove from Favorites' or 'Add to Favorites') then
      toggle_favorite(e)
    end
    ImGui.SameLine(ctx)
    ImGui.PushStyleColor(ctx, ImGui.Col_Button, with_alpha(settings.col_accent, 0.85))
    ImGui.PushStyleColor(ctx, ImGui.Col_ButtonHovered, lighten(settings.col_accent, 0.15))
    ImGui.PushStyleColor(ctx, ImGui.Col_Text, THEME.on_accent)
    if ImGui.Button(ctx, 'Insert') then insert_sample(e) end
    ImGui.PopStyleColor(ctx, 3)
    if ImGui.IsItemHovered(ctx, ImGui.HoveredFlags_AllowWhenDisabled) then
      ImGui.SetTooltip(ctx, 'Insert on the selected track at the edit cursor (Enter)\nor drag the sample onto a track.')
    end
    ImGui.EndDisabled(ctx)
  end
  if visible then ImGui.EndChild(ctx) end -- ReaImGui: only when BeginChild returned true
end

------------------------------------------------------------------------
-- Footer
------------------------------------------------------------------------
local function draw_footer()
  local start_x = ImGui.GetCursorPosX(ctx)
  local avail = ImGui.GetContentRegionAvail(ctx)
  ImGui.PushFont(ctx, nil, fs(FS.small))
  local credit_pre, credit_name = 'Created by ', 'Hasy Miller'
  local credit_w = ImGui.CalcTextSize(ctx, credit_pre) + ImGui.CalcTextSize(ctx, credit_name)
  -- Narrow window: drop the credit and the shortcut hints so the count stays readable.
  local show_credit = avail - credit_w >= 200
  local credit_x = show_credit and (start_x + avail - credit_w) or (start_x + avail + 16)

  local text, col
  if state.toast and r.time_precise() - state.toast_t < 4 then
    text, col = state.toast, settings.col_accent
  else
    col = dim_text(0.45)
    local n_dirs, n_files = 0, 0
    for _, e in ipairs(state.list) do
      if e.kind == 'dir' then n_dirs = n_dirs + 1 else n_files = n_files + 1 end
    end
    local parts = {}
    if n_dirs > 0 then parts[#parts + 1] = n_dirs .. (n_dirs == 1 and ' folder' or ' folders') end
    parts[#parts + 1] = n_files .. (n_files == 1 and ' sample' or ' samples')
    text = table.concat(parts, ', ')
    if state.indexing then
      local total = 0
      for _, idx in pairs(indexes) do total = total + #idx.files end
      text = text .. ('   |   indexing... %d files'):format(total)
    elseif not state.compact then
      text = text .. '   |   Double-click or Enter: insert   |   Drag onto a track   |   Space: play / stop'
    end
  end
  ImGui.AlignTextToFramePadding(ctx)
  local cx, cy = ImGui.GetCursorScreenPos(ctx)
  ImGui.PushClipRect(ctx, cx, cy, cx + (credit_x - start_x - 16), cy + ImGui.GetFrameHeight(ctx), true)
  ImGui.TextColored(ctx, col, text)
  ImGui.PopClipRect(ctx)

  if show_credit then
    ImGui.SameLine(ctx, credit_x)
    ImGui.TextDisabled(ctx, credit_pre)
    ImGui.SameLine(ctx, 0, 0)
    ImGui.TextColored(ctx, settings.col_accent, credit_name)
  end
  ImGui.PopFont(ctx)
end

------------------------------------------------------------------------
-- Empty library
------------------------------------------------------------------------
local function draw_empty_state(h)
  local w = ImGui.GetContentRegionAvail(ctx)
  local visible = ImGui.BeginChild(ctx, '##empty', w, h)
  if visible then
    local dl = ImGui.GetWindowDrawList(ctx)
    local x0, y0 = ImGui.GetCursorScreenPos(ctx)
    local lh = ImGui.GetTextLineHeight(ctx)
    local cy = y0 + h * 0.38
    local cx = x0 + w / 2
    icon_folder(dl, cx - lh * 1.6, cy - lh * 2.2, lh * 3.2, with_alpha(settings.col_accent, 0.85))
    -- Centered text, wrapped to the panel width. Returns the y below it.
    local function centered(text, y, col)
      local line = ''
      local function flush()
        local tw = ImGui.CalcTextSize(ctx, line)
        ImGui.DrawList_AddText(dl, cx - tw / 2, y, col, line)
        y = y + lh + 2
      end
      for word in text:gmatch('%S+') do
        local try = line == '' and word or (line .. ' ' .. word)
        if line ~= '' and ImGui.CalcTextSize(ctx, try) > w - 32 then
          flush()
          line = word
        else
          line = try
        end
      end
      if line ~= '' then flush() end
      return y
    end
    local y = centered('Your sample library is empty', cy + lh * 0.4, settings.col_text)
    y = centered('Add the folders where you keep your samples. Nothing is copied or moved.', y + lh * 0.5, dim_text(0.5))
    local bw = button_width('Add sample folder')
    local by = y + lh * 0.7
    ImGui.SetCursorScreenPos(ctx, cx - bw / 2, by)
    ImGui.PushStyleColor(ctx, ImGui.Col_Button, with_alpha(settings.col_accent, 0.85))
    ImGui.PushStyleColor(ctx, ImGui.Col_ButtonHovered, lighten(settings.col_accent, 0.15))
    ImGui.PushStyleColor(ctx, ImGui.Col_Text, THEME.on_accent)
    if ImGui.Button(ctx, 'Add sample folder') then browse_for_folder() end
    ImGui.PopStyleColor(ctx, 3)
    centered('or drag folders here from ' .. FILE_MANAGER, by + ImGui.GetFrameHeight(ctx) + 10, dim_text(0.35))
  end
  if visible then ImGui.EndChild(ctx) end -- ReaImGui: only when BeginChild returned true
  accept_folder_drop()
end

------------------------------------------------------------------------
-- Modals
------------------------------------------------------------------------
local function enter_pressed_on_last_item()
  return ImGui.IsItemDeactivated(ctx)
    and (ImGui.IsKeyPressed(ctx, ImGui.Key_Enter) or ImGui.IsKeyPressed(ctx, ImGui.Key_KeypadEnter))
end

local function draw_rename_modal()
  if state.open_rename then
    state.open_rename = false
    state.rename_focus = true
    ImGui.OpenPopup(ctx, 'Rename folder')
  end
  if ImGui.BeginPopupModal(ctx, 'Rename folder', true, ImGui.WindowFlags_AlwaysAutoResize) then
    local root = rename_root_target
    ImGui.TextDisabled(ctx, root and root.path or '')
    if state.rename_focus then ImGui.SetKeyboardFocusHere(ctx); state.rename_focus = false end
    ImGui.SetNextItemWidth(ctx, 380)
    local _
    _, rename_buf = ImGui.InputText(ctx, '##rename', rename_buf, ImGui.InputTextFlags_AutoSelectAll)
    local enter = enter_pressed_on_last_item()
    if ImGui.Button(ctx, 'OK') or enter then
      if root then
        local n = trim(rename_buf)
        root.name = n ~= '' and n or basename(root.path)
        save_lib()
      end
      ImGui.CloseCurrentPopup(ctx)
    end
    ImGui.SameLine(ctx)
    if ImGui.Button(ctx, 'Use folder name') then rename_buf = root and basename(root.path) or '' end
    ImGui.SameLine(ctx)
    if ImGui.Button(ctx, 'Cancel') or ImGui.IsKeyPressed(ctx, ImGui.Key_Escape) then ImGui.CloseCurrentPopup(ctx) end
    ImGui.EndPopup(ctx)
  end
end

local function draw_settings_modal()
  if state.open_settings then
    state.open_settings = false
    ImGui.OpenPopup(ctx, 'Settings')
  end
  if not ImGui.BeginPopupModal(ctx, 'Settings', true, ImGui.WindowFlags_AlwaysAutoResize) then return end
  local s = settings
  local _, rv
  local W = 240

  ImGui.SeparatorText(ctx, 'List')
  ImGui.SetNextItemWidth(ctx, W); _, s.font_size = ImGui.SliderInt(ctx, 'Font size', s.font_size, 11, 22)
  rv, s.clean_names = ImGui.Checkbox(ctx, 'Show underscores as spaces', s.clean_names)
  _, s.show_ext = ImGui.Checkbox(ctx, 'Show file type badges (WAV, MP3...)', s.show_ext)
  rv, s.hide_clutter = ImGui.Checkbox(ctx, 'Hide "peaks" folders and hidden files', s.hide_clutter)
  if rv then refresh_all(); state.list_dirty = true end
  ImGui.TextDisabled(ctx, 'Tip: right-click a column header to show or hide columns.')

  ImGui.SeparatorText(ctx, 'Preview')
  _, s.autoplay = ImGui.Checkbox(ctx, 'Play samples when you select them', s.autoplay)
  if not HAS_PREVIEW then
    ImGui.TextColored(ctx, THEME.error, 'The SWS extension is not installed: previewing is disabled.')
  end
  ImGui.TextDisabled(ctx, 'MIDI files play through the selected track\'s instrument.')

  ImGui.SeparatorText(ctx, 'Colors')
  local cflags = ImGui.ColorEditFlags_NoInputs
  local color_rows = {
    { 'col_accent', 'Accent' }, { 'col_bg', 'Background' }, { 'col_panel', 'Panels' },
    { 'col_frame', 'Buttons / fields' }, { 'col_text', 'Text' },
  }
  for i, c in ipairs(color_rows) do
    if i % 2 == 0 then ImGui.SameLine(ctx, 170) end
    _, s[c[1]] = ImGui.ColorEdit4(ctx, c[2], s[c[1]], cflags)
  end
  if ImGui.Button(ctx, 'Reset colors') then
    for k, v in pairs(DEFAULT_COLORS) do s[k] = v end
  end

  ImGui.Separator(ctx)
  if ImGui.Button(ctx, 'Open data folder') then reveal_in_file_manager(DATA_DIR) end
  ImGui.SameLine(ctx)
  ImGui.AlignTextToFramePadding(ctx)
  ImGui.TextDisabled(ctx, SCRIPT_NAME .. ' v' .. VERSION)
  ImGui.SameLine(ctx, ImGui.GetWindowWidth(ctx) - button_width('Done') - 16)
  if ImGui.Button(ctx, 'Done') or ImGui.IsKeyPressed(ctx, ImGui.Key_Escape) then
    save_settings()
    ImGui.CloseCurrentPopup(ctx)
  end
  ImGui.EndPopup(ctx)
end

------------------------------------------------------------------------
-- Keyboard
------------------------------------------------------------------------
local function any_popup_open()
  return ImGui.IsPopupOpen(ctx, '', ImGui.PopupFlags_AnyPopupId | ImGui.PopupFlags_AnyPopupLevel)
end

local function handle_keys(popup_was_open)
  if popup_was_open or any_popup_open() then return end
  if not ImGui.IsWindowFocused(ctx, ImGui.FocusedFlags_RootAndChildWindows) then return end
  local list, n = state.list, #state.list
  local typing = state.search_active

  local function move(d)
    if n == 0 then return end
    local i = state.sel < 1 and (d > 0 and 1 or n) or math.max(1, math.min(n, state.sel + d))
    local e = list[i]
    select_index(i, settings.autoplay and e and e.kind ~= 'dir')
    state.scroll_to_sel = true
  end

  if ImGui.IsKeyDown(ctx, ImGui.Mod_Ctrl) and ImGui.IsKeyPressed(ctx, ImGui.Key_F) then state.focus_search = true end
  if ImGui.IsKeyPressed(ctx, ImGui.Key_DownArrow) then move(1) end
  if ImGui.IsKeyPressed(ctx, ImGui.Key_UpArrow) then move(-1) end
  if ImGui.IsKeyPressed(ctx, ImGui.Key_PageDown) then move(10) end
  if ImGui.IsKeyPressed(ctx, ImGui.Key_PageUp) then move(-10) end
  if ImGui.IsKeyPressed(ctx, ImGui.Key_Enter) or ImGui.IsKeyPressed(ctx, ImGui.Key_KeypadEnter) then
    open_entry(list[state.sel])
  end
  if ImGui.IsKeyPressed(ctx, ImGui.Key_Escape) then
    if state.query ~= '' then state.query = ''; state.list_dirty = true
    else preview_stop() end
  end
  if not typing or state.query == '' then
    if ImGui.IsKeyPressed(ctx, ImGui.Key_Backspace, false) and not typing then go_up() end
    if ImGui.IsKeyPressed(ctx, ImGui.Key_LeftArrow) and state.query == '' then go_up() end
    if ImGui.IsKeyPressed(ctx, ImGui.Key_RightArrow) and state.query == '' then
      local e = list[state.sel]
      if e and e.kind == 'dir' then open_entry(e) end
    end
  end
  if not typing and ImGui.IsKeyPressed(ctx, ImGui.Key_Space, false) then
    local e = list[state.sel]
    if preview_pos() then preview_stop() elseif e and e.kind ~= 'dir' then preview_play(e) end
  end
end

------------------------------------------------------------------------
-- Main window
------------------------------------------------------------------------
local function restore_location()
  for _, root in ipairs(lib.roots) do root._missing = not dir_exists(root.path) end
  if settings.last_root then
    for _, root in ipairs(lib.roots) do
      if root.path == settings.last_root then
        local p = settings.last_path
        if not (p and is_inside(p, root.path) and dir_exists(p)) then p = root.path end
        navigate(root, p)
        return
      end
    end
  end
  if lib.roots[1] then navigate(lib.roots[1], lib.roots[1].path) end
end

local WINDOW_FLAGS = ImGui.WindowFlags_NoScrollbar | ImGui.WindowFlags_NoScrollWithMouse | ImGui.WindowFlags_NoCollapse

local function draw_main()
  ImGui.SetNextWindowSize(ctx, 420, 760, ImGui.Cond_FirstUseEver)
  ImGui.SetNextWindowSizeConstraints(ctx, 260, 320, 1e5, 1e5)
  local visible, open = ImGui.Begin(ctx, SCRIPT_NAME .. '###hasy_sample_browser', true, WINDOW_FLAGS)
  if not open then state.open = false end
  if visible then
    local popup_was_open = any_popup_open()
    local footer_h = ImGui.GetFrameHeightWithSpacing(ctx)
    local _, avail_h = ImGui.GetContentRegionAvail(ctx)
    local body_h = avail_h - footer_h

    if state.list_dirty or (state.indexing and r.time_precise() - state.list_t > 0.3) then rebuild_list() end

    local win_w = ImGui.GetContentRegionAvail(ctx)
    state.compact = win_w < COMPACT_W

    if #lib.roots == 0 then
      draw_empty_state(body_h)
    else
      local content_h = body_h
      if settings.show_sidebar and state.compact then
        -- Narrow window (docked at the side): folders on top, list below.
        local _, spy = ImGui.GetStyleVar(ctx, ImGui.StyleVar_ItemSpacing)
        local max_tree = math.max(80, body_h - 280)
        local th = math.max(80, math.min(settings.tree_h, max_tree))
        draw_sidebar(0, th)
        draw_hsplitter(max_tree)
        content_h = body_h - th - SPLIT_H - spy * 2
      elseif settings.show_sidebar then
        local sw = math.min(settings.sidebar_w, win_w * 0.6)
        draw_sidebar(sw, body_h)
        draw_splitter(body_h)
      end
      if ImGui.BeginChild(ctx, '##content', 0, content_h, ImGui.ChildFlags_None,
          ImGui.WindowFlags_NoScrollbar | ImGui.WindowFlags_NoScrollWithMouse) then
        draw_topbar()
        local fh = ImGui.GetFrameHeight(ctx)
        local lh = ImGui.GetTextLineHeight(ctx)
        local sp = ImGui.GetStyleVar(ctx, ImGui.StyleVar_ItemSpacing)
        local _, spy = ImGui.GetStyleVar(ctx, ImGui.StyleVar_ItemSpacing)
        local preview_h = lh + fh * 2 + 64 + sp * 3 + 24
        if state.compact then preview_h = preview_h + lh + spy end -- details on their own line
        local _, ch = ImGui.GetContentRegionAvail(ctx)
        -- The preview only shows while an audio file is selected; otherwise the list gets the room.
        local sel = state.list[state.sel]
        local show_preview = sel ~= nil and sel.kind == 'audio'
        if show_preview and not state.preview_shown then state.scroll_to_sel = true end -- keep the row in view
        state.preview_shown = show_preview
        if show_preview then
          draw_table(ch - preview_h - sp)
          draw_preview_panel(preview_h)
        else
          draw_table(ch)
        end
        ImGui.EndChild(ctx) -- ReaImGui: only when BeginChild returned true
      end
    end
    draw_footer()

    draw_rename_modal()
    draw_settings_modal()
    handle_drag()
    handle_keys(popup_was_open)
    ImGui.End(ctx) -- ReaImGui: End only when Begin returned true (a hidden docker returns false)
  end
end

-- Loads length/format/size for visible rows first, then (when sorting by one of
-- those columns) for the rest of the list, re-sorting now and then.
local function process_info(budget)
  local t0 = r.time_precise()
  for _, e in ipairs(state.info_want) do
    if info[e.path] == nil then load_info(e) end
    if r.time_precise() - t0 > budget then break end
  end
  state.info_want = {}
  local bg = state.info_bg
  if bg and #bg > 0 then
    while #bg > 0 and r.time_precise() - t0 < budget do
      local e = table.remove(bg)
      if info[e.path] == nil then load_info(e) end
    end
    if #bg == 0 or r.time_precise() - state.list_t > 0.6 then state.list_dirty = true end
  end
end

local function frame()
  if state.want_browse then
    state.want_browse = false
    run_folder_dialog()
  end
  state.frame = state.frame + 1
  empty_trash()
  wave_step()
  state.play_pos = preview_pos()
  if step_indexes(0.008) then state.indexing = true end

  ImGui.PushFont(ctx, nil, settings.font_size)
  local n_colors, n_vars = push_theme()
  draw_main()
  ImGui.PopStyleVar(ctx, n_vars)
  ImGui.PopStyleColor(ctx, n_colors)
  ImGui.PopFont(ctx)

  process_info(0.006)
end

-- If a frame fails, ReaImGui only reports the window left open, not the
-- Lua error behind it. Save the real error so it can be reported.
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
    return
  end
  if state.open then r.defer(loop) end
end

local function on_exit()
  if prev.h then r.CF_Preview_Stop(prev.h) end
  save_settings()
  if r.set_action_options then r.set_action_options(8) end
end

restore_location()
-- Running the action again while it's open closes it (toggle).
if r.set_action_options then r.set_action_options(1 | 4) end
r.atexit(on_exit)
r.defer(loop)
