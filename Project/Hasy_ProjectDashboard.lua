-- @description Project Dashboard - recent projects, pins, templates and new projects in one place
-- @author Hasy Miller
-- @version 0.2.6
-- @changelog
--   Shared look with the other Hasy scripts: same theme and a consistent type scale.
-- @link GitHub https://github.com/liineindustries/reaper-scripts-hasy
-- @about
--   A start screen for REAPER.
--   See your recent projects with cover art, tempo, meter and track count,
--   pin the ones you're working on, continue the last one with a click,
--   and start new projects from your templates with a name, tempo and folder.
--
--   Requires ReaImGui 0.10+. js_ReaScriptAPI (optional) adds a native folder picker.

local r = reaper
local SCRIPT_NAME = 'Project Dashboard'
local VERSION = '0.2.6'

if not r.ImGui_GetBuiltinPath then
  r.MB('Project Dashboard needs ReaImGui 0.10 or newer.\nInstall it with ReaPack (ReaTeam Extensions).', SCRIPT_NAME, 0)
  return
end
package.path = r.ImGui_GetBuiltinPath() .. '/?.lua'
local ImGui = require 'imgui' '0.10'

local OS = r.GetOS()
local IS_MAC = OS:find('OSX') ~= nil or OS:find('macOS') ~= nil
local IS_WIN = OS:find('Win') ~= nil
local SEP = IS_WIN and '\\' or '/'
local FILE_MANAGER = IS_MAC and 'Finder' or (IS_WIN and 'Explorer' or 'file manager')

local CMD_NEW_PROJECT = 40023
local CMD_NEW_TAB = 40859

------------------------------------------------------------------------
-- Paths & persistence
------------------------------------------------------------------------
local DATA_DIR = r.GetResourcePath() .. '/Data/hasy_ProjectDashboard'
local LIB_FILE = DATA_DIR .. '/library.lua'
local SETTINGS_FILE = DATA_DIR .. '/settings.lua'
local CACHE_FILE = DATA_DIR .. '/cache.lua'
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
-- Settings & library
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
  close_after_open = true,
  new_tab = false,         -- open projects in a new project tab
  sort = 'recent',         -- 'recent' | 'saved' | 'name'
  sidebar_w = 176,         -- left panel width (drag its edge)
  view = 'recent',         -- 'recent' | 'pinned' | 'templates' | 'folder:<id>'
  inspector_w = 270,
  project_folder = nil,    -- where new projects go (nil: REAPER's default project path)
  hide_missing = false,    -- hide projects whose file is gone
}
for k, v in pairs(DEFAULT_COLORS) do DEFAULT_SETTINGS[k] = v end

local settings = read_table(SETTINGS_FILE) or {}
for k, v in pairs(DEFAULT_SETTINGS) do
  if settings[k] == nil then settings[k] = v end
end
local function save_settings() write_table(SETTINGS_FILE, settings) end

local lib = read_table(LIB_FILE) or {}
lib.pins = lib.pins or {}     -- paths, in the order you pinned them
lib.hidden = lib.hidden or {} -- [path] = save time when removed from the list (comes back once saved again)
lib.covers = lib.covers or {} -- [path] = your image, or false to ignore the image in the project folder
lib.names = lib.names or {}   -- [pkey] = the name you gave a project here (the file keeps its name)
lib.used = lib.used or {}     -- [pkey] = when the project was last open in REAPER (seen while the dashboard runs)
-- Your own folders. They only exist here: nothing on disk is moved or renamed.
-- { id = n, name = '...', color = 0xRRGGBBAA | nil, items = { paths, newest first } }
lib.folders = lib.folders or {}
lib.next_folder = lib.next_folder or 1
local function save_lib() write_table(LIB_FILE, lib) end

-- Facts read from each .rpp file, so the list fills in instantly next time.
local cache = read_table(CACHE_FILE) or {}
local cache_dirty = false

------------------------------------------------------------------------
-- Small helpers
------------------------------------------------------------------------
local function trim(s) return (s:gsub('^%s+', ''):gsub('%s+$', '')) end
local function basename(p) return p:match('([^/\\]+)$') or p end
local function dirname(p) return p:match('^(.*)[/\\][^/\\]+$') or p end
local function stem(p) return (basename(p):gsub('%.[^%.]+$', '')) end

-- Key for comparing paths (Windows paths aren't case-sensitive).
local function pkey(p)
  if not p or p == '' then return '' end
  p = p:gsub('[/\\]', SEP)
  if IS_WIN then p = p:lower() end
  return p
end

local function file_exists(p)
  local f = p and io.open(p, 'rb')
  if f then f:close() return true end
  return false
end

local function dir_exists(p)
  if not p or p == '' then return false end
  return r.EnumerateFiles(p, 0) ~= nil or r.EnumerateSubdirectories(p, 0) ~= nil
end

local function reveal_in_file_manager(path, is_file)
  if is_file and r.CF_LocateInExplorer then r.CF_LocateInExplorer(path) return end
  local dir = is_file and dirname(path) or path
  if is_file and IS_MAC then os.execute('open -R "' .. path .. '"') return end
  if is_file and IS_WIN then os.execute('explorer /select,"' .. path .. '"') return end
  if r.CF_ShellExecute then r.CF_ShellExecute(dir)
  elseif IS_MAC then os.execute('open "' .. dir .. '"')
  elseif IS_WIN then os.execute('explorer "' .. dir .. '"')
  else os.execute('xdg-open "' .. dir .. '" &') end
end

local function fmt_age(ts)
  if not ts then return '' end
  local t, n = os.date('*t', ts), os.date('*t')
  local function noon(x) return os.time({ year = x.year, month = x.month, day = x.day, hour = 12 }) end
  local days = math.floor((noon(n) - noon(t)) / 86400 + 0.5)
  if days <= 0 then return 'Today' end
  if days == 1 then return 'Yesterday' end
  if days < 7 then return os.date('%A', ts) end
  if t.year == n.year then return (os.date('%b %d', ts):gsub(' 0', ' ')) end
  return (os.date('%b %d, %Y', ts):gsub(' 0', ' '))
end

local function fmt_date(ts)
  if not ts then return '-' end
  return (os.date('%b %d, %Y  %H:%M', ts):gsub(' 0(%d),', ' %1,'))
end

local function fmt_len(sec)
  if not sec or sec <= 0 then return '-' end
  sec = math.floor(sec + 0.5)
  local h, m, s = sec // 3600, (sec // 60) % 60, sec % 60
  if h > 0 then return ('%d:%02d:%02d'):format(h, m, s) end
  return ('%d:%02d'):format(m, s)
end

local function fmt_size(b)
  if not b then return '-' end
  if b < 1024 * 1024 then return ('%.0f KB'):format(b / 1024) end
  return ('%.1f MB'):format(b / 1024 / 1024)
end

local function fmt_bpm(bpm)
  if not bpm then return nil end
  if math.abs(bpm - math.floor(bpm + 0.5)) < 0.005 then return ('%d BPM'):format(math.floor(bpm + 0.5)) end
  return (('%.2f BPM'):format(bpm):gsub('0 BPM$', ' BPM'))
end

local function plural(n, word) return n .. ' ' .. word .. (n == 1 and '' or 's') end

------------------------------------------------------------------------
-- Reading .rpp files
------------------------------------------------------------------------
-- Track names can be "quoted", 'quoted', `quoted` or a bare word.
local function rpp_string(s)
  local q = s:sub(1, 1)
  if q == '"' or q == "'" or q == '`' then return s:match('^' .. q .. '(.-)' .. q) or s:sub(2) end
  return s:match('^(%S+)') or s
end

local function native_color(n)
  if not n or n & 0x1000000 == 0 then return nil end
  local cr, cg, cb = r.ColorFromNative(n & 0xFFFFFF)
  return (cr << 24) | (cg << 16) | (cb << 8) | 0xFF
end

local MAX_TRACK_LIST = 64

-- Runs inside a coroutine and yields every few thousand lines, so big projects don't stall REAPER.
-- Returns the facts table, or 'missing' when the file can't be opened.
local function parse_rpp(path)
  local f = io.open(path, 'rb')
  if not f then return 'missing' end
  local size = f:seek('end'); f:seek('set', 0)
  local first = f:read('l') or ''
  local sig = size .. '|' .. first
  local old = cache[path]
  if old and old.sig == sig then f:close() return old end
  if not first:find('^%s*<REAPER_PROJECT') then f:close() return { sig = sig, size = size, bad = true } end

  local t = { sig = sig, size = size, tracks = 0, items = 0, length = 0, track_list = {} }
  t.saved = tonumber(first:match('^%s*<REAPER_PROJECT%s+%S+%s+%b""%s+(%d+)')
    or first:match('^%s*<REAPER_PROJECT%s+%S+%s+%S+%s+(%d+)'))
  if t.saved and t.saved < 100000000 then t.saved = nil end -- not a timestamp

  local notes, in_notes = {}, false
  local track, depth = nil, 0
  local in_item, item_pos = false, nil
  local n = 0
  for line in f:lines() do
    n = n + 1
    if n % 3000 == 0 then coroutine.yield() end
    local ind = #line:match('^ *')
    if ind == 2 then
      local c = line:sub(3, 3)
      in_notes = false
      if c == '<' then
        track, in_item = nil, false
        if line:find('^  <TRACK') then
          t.tracks = t.tracks + 1
          if #t.track_list < MAX_TRACK_LIST then
            track = { depth = depth }
            t.track_list[#t.track_list + 1] = track
          else
            track = { depth = depth } -- still follow folder depth
          end
        elseif line:find('^  <NOTES') then
          in_notes = true
        end
      elseif c ~= '>' then
        local key, rest = line:match('^  (%u+)%s+(.*)$')
        if key == 'TEMPO' then
          local bpm, num, den = rest:match('^(%S+)%s+(%d+)%s+(%d+)')
          t.bpm, t.num, t.den = tonumber(bpm), tonumber(num), tonumber(den)
        elseif key == 'SAMPLERATE' then
          t.srate = tonumber(rest:match('^(%d+)'))
        end
      end
    elseif in_notes and ind == 4 and line:sub(5, 5) == '|' then
      if #notes < 8 then notes[#notes + 1] = line:sub(6) end
    elseif track and ind == 4 then
      local c = line:sub(5, 5)
      if c == '<' then
        if line:find('^    <ITEM') then
          t.items = t.items + 1
          in_item, item_pos = true, nil
        else
          in_item = false
        end
      elseif c ~= '>' then
        local key, rest = line:match('^    (%u+)%s+(.*)$')
        if key == 'NAME' and track.name == nil then
          track.name = rpp_string(rest)
        elseif key == 'PEAKCOL' then
          track.col = native_color(tonumber(rest:match('^(%-?%d+)')))
        elseif key == 'ISBUS' then
          local a, b = rest:match('^(%-?%d+)%s+(%-?%d+)')
          a, b = tonumber(a), tonumber(b)
          if a and a ~= 0 and b then depth = math.max(0, depth + b) end
        end
      end
    elseif in_item and ind == 6 then
      local key, v = line:match('^      (%u+) (%S+)')
      if key == 'POSITION' then item_pos = tonumber(v)
      elseif key == 'LENGTH' and item_pos then
        local len = tonumber(v)
        if len then t.length = math.max(t.length, item_pos + len) end
      end
    end
  end
  f:close()

  -- Notes: first non-empty lines.
  local kept = {}
  for _, l in ipairs(notes) do
    l = trim(l)
    if l ~= '' then kept[#kept + 1] = l end
  end
  if #kept > 0 then t.notes = table.concat(kept, '\n') end
  return t
end

local IMAGE_EXT = { png = true, jpg = true, jpeg = true }
local COVER_NAMES = { cover = 1, artwork = 2, art = 3, folder = 4, front = 5 }

-- Looks for cover.png / artwork.jpg / folder.jpg... in the project folder.
local function find_folder_cover(dir)
  local best, best_rank = nil, 99
  local i = 0
  while true do
    local fn = r.EnumerateFiles(dir, i)
    if not fn then break end
    local base, ext = fn:lower():match('^(.-)%.(%w+)$')
    if base and IMAGE_EXT[ext] then
      local rank = COVER_NAMES[base]
      if rank and rank < best_rank then best, best_rank = dir .. SEP .. fn, rank end
    end
    i = i + 1
    if i > 400 then break end
  end
  return best
end

------------------------------------------------------------------------
-- Projects, recent list & templates
------------------------------------------------------------------------
local info = {}          -- [path] = facts from the .rpp
local missing = {}       -- [path] = true when the file is gone
local folder_cover = {}  -- [path] = image path | false
local checked = {}       -- [path] = time we last read the file
local entries = {}       -- [path] = { path, name, dir, template }

for path, t in pairs(cache) do info[path] = t end

local function entry_for(path, is_template)
  local e = entries[path]
  if not e then
    e = { path = path, file_name = stem(path), dir = dirname(path), template = is_template or nil }
    e.name = (not is_template and lib.names[pkey(path)]) or e.file_name
    e.folder = basename(e.dir)
    entries[path] = e
  end
  return e
end

local work = { queue = {}, queued = {} }

local function want_info(path, force)
  if work.queued[path] then return end
  if not force and checked[path] and r.time_precise() - checked[path] < 20 then return end
  work.queued[path] = true
  work.queue[#work.queue + 1] = path
end

local function step_work(budget)
  local t0 = r.time_precise()
  while r.time_precise() - t0 < budget do
    if not work.co then
      local path = table.remove(work.queue, 1)
      if not path then return end
      work.cur = path
      work.co = coroutine.create(parse_rpp)
      work.first = true
    end
    local ok, res
    if work.first then
      work.first = false
      ok, res = coroutine.resume(work.co, work.cur)
    else
      ok, res = coroutine.resume(work.co)
    end
    if not ok or coroutine.status(work.co) == 'dead' then
      local path = work.cur
      if not ok then
        info[path] = { bad = true }
      elseif res == 'missing' then
        missing[path] = true
      else
        missing[path] = nil
        if info[path] ~= res then
          info[path] = res
          if not res.bad then cache[path] = res; cache_dirty = true end
        end
      end
      if not missing[path] then folder_cover[path] = find_folder_cover(dirname(path)) or false end
      checked[path] = r.time_precise()
      work.queued[path] = nil
      work.co, work.cur = nil, nil
    end
  end
end

-- REAPER keeps its recent projects in reaper.ini under [Recent], oldest first:
-- each project you open is added at the end (the highest number). We list newest first.
local function read_recent()
  local list = {}
  local f = io.open(r.get_ini_file(), 'r')
  if not f then return list end
  local in_sec = false
  for line in f:lines() do
    if line:sub(1, 1) == '[' then
      if in_sec then break end
      in_sec = line:lower():find('^%[recent%]') ~= nil
    elseif in_sec then
      local k, v = line:match('^[Rr]ecent(%d+)=(.+)$')
      if k then list[#list + 1] = { n = tonumber(k), path = trim(v) } end
    end
  end
  f:close()
  table.sort(list, function(a, b) return a.n > b.n end)
  local paths, seen = {}, {}
  for _, it in ipairs(list) do
    local k = pkey(it.path)
    if it.path ~= '' and not seen[k] then
      seen[k] = true
      paths[#paths + 1] = it.path
    end
  end
  return paths
end

local function scan_templates()
  local root = r.GetResourcePath() .. SEP .. 'ProjectTemplates'
  local out = {}
  local function walk(dir, rel, level)
    local i = 0
    while true do
      local fn = r.EnumerateFiles(dir, i)
      if not fn then break end
      if fn:lower():match('%.rpp$') then
        local e = entry_for(dir .. SEP .. fn, true)
        e.sub = rel
        out[#out + 1] = e
      end
      i = i + 1
    end
    if level >= 4 then return end
    i = 0
    while true do
      local d = r.EnumerateSubdirectories(dir, i)
      if not d then break end
      if d:sub(1, 1) ~= '.' and d:lower() ~= 'backups' then
        walk(dir .. SEP .. d, rel and (rel .. ' / ' .. d) or d, level + 1)
      end
      i = i + 1
    end
  end
  walk(root, nil, 0)
  table.sort(out, function(a, b) return a.name:lower() < b.name:lower() end)
  return out, root
end

local function default_project_folder()
  if settings.project_folder and settings.project_folder ~= '' then return settings.project_folder end
  if r.get_config_var_string then
    local ok, p = r.get_config_var_string('defsavepath')
    if ok and p and p ~= '' then return p end
  end
  local home = os.getenv('HOME') or os.getenv('USERPROFILE') or ''
  return home .. SEP .. 'Documents' .. SEP .. 'REAPER Media'
end

------------------------------------------------------------------------
-- ImGui context & state
------------------------------------------------------------------------
local ctx = ImGui.CreateContext(SCRIPT_NAME)
do -- we handle arrow keys ourselves
  local flags = ImGui.GetConfigVar(ctx, ImGui.ConfigVar_Flags)
  ImGui.SetConfigVar(ctx, ImGui.ConfigVar_Flags, flags & ~ImGui.ConfigFlags_NavEnableKeyboard)
end

local font_bold
do
  local ok, f = pcall(ImGui.CreateFont, 'sans-serif', ImGui.FontFlags_Bold)
  if ok and f then font_bold = f; ImGui.Attach(ctx, font_bold) end
end

local state = {
  open = true,
  page = 'browse',     -- 'browse' | 'new'
  query = '',
  recent = {},         -- paths from reaper.ini
  recent_sig = '',
  recent_t = -1e9,
  templates = nil,
  templates_t = -1e9,
  template_root = nil,
  list = {},
  sel = {},            -- [view] = path
  scroll_to_sel = false,
  open_projects = {},  -- [pkey] = ReaProject
  active_key = '',
  toast = nil, toast_t = 0,
  focus_search = false,
  search_active = false,
  compact = false,
  new = nil,           -- new-project form
}

local COMPACT_W = 640   -- below this: no sidebar, details under the list
local images = {}       -- [path] = ImGui image | false
local image_loads = 0   -- images created this frame

-- Runs `fn` at the start of the next frame, outside ImGui drawing
-- (opening projects and native dialogs block while they're up).
local function later(fn, ...)
  state.pending = { fn = fn, args = table.pack(...) }
end

local function toast(msg)
  state.toast = msg
  state.toast_t = r.time_precise()
end

local function get_image(path)
  local v = images[path]
  if v == nil then
    if image_loads >= 2 then return nil end -- spread loading over frames
    image_loads = image_loads + 1
    local ok, img = false, nil
    if file_exists(path) then ok, img = pcall(ImGui.CreateImage, path) end
    if ok and img then ImGui.Attach(ctx, img); v = img else v = false end
    images[path] = v
  end
  return v or nil
end

local function cover_image(e)
  local c = lib.covers[e.path]
  if c == false then return nil end
  if type(c) == 'string' then return get_image(c) end
  local fc = folder_cover[e.path]
  if fc then return get_image(fc) end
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

local function darken(c, amt)
  local cr, cg, cb, ca = unpack_col(c)
  local function f(v) return math.floor(v * (1 - amt)) end
  return pack_col(f(cr), f(cg), f(cb), ca)
end

local function dim_text(a) return with_alpha(settings.col_text, a or 0.45) end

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


-- Text in another size (and optionally bold).
local function text_sized(text, mult, bold, col)
  ImGui.PushFont(ctx, bold and font_bold or nil, fs(mult))
  if col then ImGui.TextColored(ctx, col, text) else ImGui.Text(ctx, text) end
  ImGui.PopFont(ctx)
end

local function eyebrow(text)
  ImGui.PushFont(ctx, font_bold, fs(FS.tiny))
  ImGui.TextColored(ctx, dim_text(0.5), text:upper())
  ImGui.PopFont(ctx)
end

-- Cuts text to fit `w` pixels with an ellipsis.
local function fit_text(text, w)
  if ImGui.CalcTextSize(ctx, text) <= w then return text end
  local lo, hi = 0, #text
  while lo < hi do
    local mid = (lo + hi + 1) // 2
    if ImGui.CalcTextSize(ctx, text:sub(1, mid) .. '…') <= w then lo = mid else hi = mid - 1 end
  end
  -- don't cut a UTF-8 character in half
  while lo > 0 and (text:byte(lo + 1) or 0) & 0xC0 == 0x80 do lo = lo - 1 end
  return text:sub(1, lo) .. '…'
end

local function button_width(label)
  local fpx = ImGui.GetStyleVar(ctx, ImGui.StyleVar_FramePadding)
  return ImGui.CalcTextSize(ctx, label) + fpx * 2
end

local function primary_button(label, w, h)
  local a = settings.col_accent
  ImGui.PushStyleColor(ctx, ImGui.Col_Button, a)
  ImGui.PushStyleColor(ctx, ImGui.Col_ButtonHovered, lighten(a, 0.15))
  ImGui.PushStyleColor(ctx, ImGui.Col_ButtonActive, lighten(a, 0.28))
  ImGui.PushStyleColor(ctx, ImGui.Col_Text, THEME.on_accent)
  local pressed = ImGui.Button(ctx, label, w or 0, h or 0)
  ImGui.PopStyleColor(ctx, 4)
  return pressed
end

-- A button without a background, for secondary actions.
local function link_button(label, col)
  ImGui.PushStyleColor(ctx, ImGui.Col_Button, 0)
  ImGui.PushStyleColor(ctx, ImGui.Col_ButtonHovered, with_alpha(settings.col_text, 0.06))
  ImGui.PushStyleColor(ctx, ImGui.Col_ButtonActive, with_alpha(settings.col_text, 0.1))
  ImGui.PushStyleColor(ctx, ImGui.Col_Text, col or dim_text(0.7))
  local pressed = ImGui.Button(ctx, label)
  ImGui.PopStyleColor(ctx, 4)
  return pressed
end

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

local function segmented_width(options)
  local w = 0
  for _, o in ipairs(options) do w = w + button_width(o[2]) end
  return w + 2 * (#options - 1)
end

-- A button that looks lit while `on`. Returns true when clicked.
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

------------------------------------------------------------------------
-- Icons (drawn, so they look the same with any font)
------------------------------------------------------------------------
local function icon_clock(dl, cx, cy, s, col)
  local rr = s * 0.42
  ImGui.DrawList_AddCircle(dl, cx, cy, rr, col, 0, 1.4)
  ImGui.DrawList_AddLine(dl, cx, cy, cx, cy - rr * 0.6, col, 1.4)
  ImGui.DrawList_AddLine(dl, cx, cy, cx + rr * 0.5, cy, col, 1.4)
end

local function icon_pin(dl, cx, cy, s, col, filled)
  local hw = s * 0.22
  local top, mid = cy - s * 0.42, cy + s * 0.08
  if filled then
    ImGui.DrawList_AddRectFilled(dl, cx - hw, top, cx + hw, mid, col, 2)
  else
    ImGui.DrawList_AddRect(dl, cx - hw, top, cx + hw, mid, col, 2, 0, 1.3)
  end
  ImGui.DrawList_AddLine(dl, cx - hw * 1.6, mid, cx + hw * 1.6, mid, col, 1.5)
  ImGui.DrawList_AddLine(dl, cx, mid, cx, cy + s * 0.45, col, 1.4)
end

local function icon_template(dl, cx, cy, s, col)
  local h = s * 0.4
  ImGui.DrawList_AddRect(dl, cx - h, cy - h, cx + h, cy + h, col, 2, 0, 1.3)
  ImGui.DrawList_AddLine(dl, cx - h, cy - h * 0.3, cx + h, cy - h * 0.3, col, 1.3)
  ImGui.DrawList_AddLine(dl, cx - h * 0.2, cy - h * 0.3, cx - h * 0.2, cy + h, col, 1.3)
end

local function icon_gear(dl, cx, cy, s, col)
  local ro, ri = s * 0.42, s * 0.3
  for i = 0, 7 do
    local a = i * math.pi / 4
    ImGui.DrawList_AddLine(dl, cx + math.cos(a) * ri, cy + math.sin(a) * ri,
      cx + math.cos(a) * ro, cy + math.sin(a) * ro, col, 2.2)
  end
  ImGui.DrawList_AddCircle(dl, cx, cy, ri, col, 0, 1.6)
  ImGui.DrawList_AddCircle(dl, cx, cy, s * 0.11, col, 0, 1.3)
end

local function icon_plus(dl, cx, cy, s, col)
  local h = s * 0.32
  ImGui.DrawList_AddLine(dl, cx - h, cy, cx + h, cy, col, 1.8)
  ImGui.DrawList_AddLine(dl, cx, cy - h, cx, cy + h, col, 1.8)
end

local function icon_open(dl, cx, cy, s, col)
  local w, h = s * 0.8, s * 0.62
  local x, y = cx - w / 2, cy - h / 2
  ImGui.DrawList_AddRect(dl, x, y + h * 0.18, x + w, y + h, col, 2, 0, 1.4)
  ImGui.DrawList_AddLine(dl, x + 1, y + 1, x + w * 0.42, y + 1, col, 1.6)
end

local function icon_folder(dl, cx, cy, s, col, filled)
  local w, h = s * 0.84, s * 0.6
  local x, y = cx - w / 2, cy - h / 2 + s * 0.06
  ImGui.DrawList_AddRectFilled(dl, x, y - s * 0.12, x + w * 0.42, y + 2, col, 2)
  if filled then
    ImGui.DrawList_AddRectFilled(dl, x, y, x + w, y + h, col, 2)
  else
    ImGui.DrawList_AddRect(dl, x, y, x + w, y + h, col, 2, 0, 1.4)
  end
end

local function icon_button(id, draw, tip, size)
  size = size or ImGui.GetFrameHeight(ctx)
  local pressed = ImGui.InvisibleButton(ctx, id, size, size)
  local hovered, active = ImGui.IsItemHovered(ctx), ImGui.IsItemActive(ctx)
  local x1, y1 = ImGui.GetItemRectMin(ctx)
  local dl = ImGui.GetWindowDrawList(ctx)
  local bgc = active and with_alpha(settings.col_accent, 0.35)
    or (hovered and lighten(settings.col_frame, 0.08) or settings.col_frame)
  ImGui.DrawList_AddRectFilled(dl, x1, y1, x1 + size, y1 + size, bgc, 6)
  draw(dl, x1 + size / 2, y1 + size / 2, size * 0.62, hovered and settings.col_text or dim_text(0.75))
  if tip and hovered then ImGui.SetTooltip(ctx, tip) end
  return pressed
end

------------------------------------------------------------------------
-- Cover art
------------------------------------------------------------------------
local function icon_wave(dl, cx, cy, s, col)
  local hs = { 0.35, 0.7, 1.0, 0.55, 0.8, 0.4 }
  local bw = s / (#hs * 2 - 1)
  local x = cx - s / 2
  for i, hh in ipairs(hs) do
    local bx = x + (i - 1) * bw * 2
    local half = s * 0.5 * hh
    ImGui.DrawList_AddRectFilled(dl, bx, cy - half, bx + bw, cy + half, col, bw / 2)
  end
end

-- Your image if there is one, otherwise a plain grey square with an icon.
local function draw_cover(dl, x1, y1, size, e)
  local x2, y2 = x1 + size, y1 + size
  local rounding = size > 60 and 6 or 4
  local img = cover_image(e)
  if img then
    local iw, ih = ImGui.Image_GetSize(img)
    local u0, v0, u1, v1 = 0, 0, 1, 1
    if iw > ih then local d = (1 - ih / iw) / 2; u0, u1 = d, 1 - d
    elseif ih > iw then local d = (1 - iw / ih) / 2; v0, v1 = d, 1 - d end
    ImGui.DrawList_AddImageRounded(dl, img, x1, y1, x2, y2, u0, v0, u1, v1, 0xFFFFFFFF, rounding)
    return
  end
  ImGui.DrawList_AddRectFilled(dl, x1, y1, x2, y2, lighten(settings.col_frame, 0.03), rounding)
  local cx, cy, s, col = x1 + size / 2, y1 + size / 2, size * 0.36, dim_text(0.35)
  if e.template then icon_template(dl, cx, cy, s, col) else icon_wave(dl, cx, cy, s, col) end
end

local function set_cover(e, path)
  lib.covers[e.path] = path
  images[path] = nil -- reload, in case the file changed
  save_lib()
  toast('New cover for ' .. e.name)
end

-- Dropping an image file from Finder/Explorer onto the last item sets it as the cover.
local function accept_cover_drop(e)
  if not ImGui.BeginDragDropTarget(ctx) then return end
  local rv, count = ImGui.AcceptDragDropPayloadFiles(ctx)
  if rv then
    for i = 0, count - 1 do
      local _, fn = ImGui.GetDragDropPayloadFile(ctx, i)
      local ext = fn and fn:lower():match('%.(%w+)$')
      if ext and IMAGE_EXT[ext] then set_cover(e, fn) break end
    end
  end
  ImGui.EndDragDropTarget(ctx)
end

-- A cover as a layout item. With `editable`, click it to choose an image or drop one on it.
local function cover_item(e, size, editable)
  local x, y = ImGui.GetCursorScreenPos(ctx)
  local clicked = false
  if editable then
    clicked = ImGui.InvisibleButton(ctx, '##cover', size, size)
  else
    ImGui.Dummy(ctx, size, size)
  end
  local hovered = ImGui.IsItemHovered(ctx)
  if ImGui.IsItemVisible(ctx) then
    local dl = ImGui.GetWindowDrawList(ctx)
    draw_cover(dl, x, y, size, e)
    if editable and hovered then
      ImGui.DrawList_AddRect(dl, x, y, x + size, y + size, with_alpha(settings.col_accent, 0.8), size > 60 and 6 or 4, 0, 1.5)
    end
  end
  if editable then
    if hovered then
      ImGui.SetMouseCursor(ctx, ImGui.MouseCursor_Hand)
      ImGui.SetTooltip(ctx, 'Click to choose a cover image, or drop one here')
    end
    accept_cover_drop(e)
  end
  return clicked
end

------------------------------------------------------------------------
-- Actions
------------------------------------------------------------------------
local function refresh_open_projects()
  local open = {}
  local i = 0
  while true do
    local p, fn = r.EnumProjects(i)
    if not p then break end
    if fn and fn ~= '' then open[pkey(fn)] = p end
    i = i + 1
  end
  -- REAPER doesn't record when a project was opened, so note it ourselves:
  -- a project that's open counts as in use now, and keeps that time once it's closed.
  local t, changed = os.time(), false
  for k in pairs(state.open_projects) do
    if not open[k] then lib.used[k] = t; changed = true end -- just closed
  end
  for k in pairs(open) do
    if not state.open_projects[k] then lib.used[k] = t; changed = true end -- just opened
  end
  state.open_projects = open
  local _, fn = r.EnumProjects(-1)
  state.active_key = pkey(fn)
  if changed then
    save_lib()
    state.recent_t = -1e9 -- re-sort the recent list
  end
end

-- When a project was last used: now if it's open, else the later of when we
-- saw it open and when it was last saved.
local function last_used(path)
  local k = pkey(path)
  if state.open_projects[k] then return os.time() + (k == state.active_key and 1 or 0) end
  local t = info[path]
  return math.max(lib.used[k] or 0, t and t.saved or 0)
end

-- Sorts paths by last use, newest first (ties keep their order).
local function by_last_use(paths)
  local items = {}
  for i, p in ipairs(paths) do items[i] = { p = p, i = i, t = last_used(p) } end
  table.sort(items, function(a, b)
    if a.t ~= b.t then return a.t > b.t end
    return a.i < b.i
  end)
  local out = {}
  for i, it in ipairs(items) do out[i] = it.p end
  return out
end

local function is_pinned(path)
  local k = pkey(path)
  for i, p in ipairs(lib.pins) do
    if pkey(p) == k then return i end
  end
end

local function toggle_pin(path)
  local i = is_pinned(path)
  if i then table.remove(lib.pins, i); toast('Unpinned ' .. stem(path))
  else lib.pins[#lib.pins + 1] = path; toast('Pinned ' .. stem(path)) end
  save_lib()
end

-- Folders ------------------------------------------------------------
local FOLDER_COLORS = {
  0x2EC4A6FF, 0x4F9DEBFF, 0x9B7BF0FF, 0xE36BB0FF,
  0xE0705AFF, 0xE8A24AFF, 0xD9CC4FFF, 0x7CC36EFF,
}

-- The folder id when `v` is a folder view, else nil.
local function folder_view(v)
  return v and tonumber(tostring(v):match('^folder:(%d+)$'))
end

local function find_folder(id)
  if not id then return end
  for i, f in ipairs(lib.folders) do
    if f.id == id then return f, i end
  end
end

-- The folder a project is in (a project is in one folder at most).
local function folder_of(path)
  local k = pkey(path)
  for _, f in ipairs(lib.folders) do
    for i, p in ipairs(f.items) do
      if pkey(p) == k then return f, i end
    end
  end
end

-- Moves a project into folder `id`; with no id, takes it out of its folder.
local function move_to_folder(path, id)
  local cur, i = folder_of(path)
  if cur and cur.id == id then return end
  if cur then table.remove(cur.items, i) end
  local f = find_folder(id)
  if f then
    table.insert(f.items, 1, path)
    toast('Moved ' .. stem(path) .. ' to ' .. f.name)
  elseif cur then
    toast('Took ' .. stem(path) .. ' out of ' .. cur.name)
  end
  save_lib()
end

local function create_folder(name, path)
  local f = { id = lib.next_folder, name = name, items = {} }
  lib.next_folder = lib.next_folder + 1
  lib.folders[#lib.folders + 1] = f
  if path then move_to_folder(path, f.id) else save_lib(); toast('Created folder ' .. name) end
  return f
end

local function delete_folder(id)
  local f, i = find_folder(id)
  if not f then return end
  table.remove(lib.folders, i)
  save_lib()
  if folder_view(settings.view) == id then settings.view = 'recent' end
  toast('Deleted folder ' .. f.name .. ' (the projects themselves are untouched)')
end

-- Opens the name box for a new folder (optionally putting `assign` in it) or a rename.
local function ask_folder_name(id, assign)
  local f = find_folder(id)
  state.folder_edit = { id = f and f.id, name = f and f.name or '', assign = assign }
  state.open_folder_popup = true
end

if folder_view(settings.view) and not find_folder(folder_view(settings.view)) then settings.view = 'recent' end

-- Renaming: only the name shown here changes. The .rpp file keeps its name,
-- so nothing breaks in REAPER (media paths, recent list, backups).
local function rename_project(e, name)
  name = name and name:gsub('^%s+', ''):gsub('%s+$', '') or ''
  if name == '' or name == e.file_name then
    lib.names[pkey(e.path)] = nil
    e.name = e.file_name
    toast('Showing ' .. e.file_name .. ' by its file name')
  else
    lib.names[pkey(e.path)] = name
    e.name = name
    toast('Renamed to ' .. name .. ' (the file keeps its name)')
  end
  save_lib()
end

local function ask_rename(e)
  if not e or e.template then return end
  state.rename = { e = e, name = e.name }
  state.open_rename_popup = true
end

local function remove_from_list(e)
  local t = info[e.path]
  lib.hidden[e.path] = (t and t.saved) or 0
  local i = is_pinned(e.path)
  if i then table.remove(lib.pins, i) end
  save_lib()
  toast('Removed ' .. e.name .. ' from the list')
end

local function is_hidden(path)
  local h = lib.hidden[path]
  if h == nil then return false end
  local t = info[path]
  if t and t.saved and h ~= 0 and t.saved > h then -- saved again since: show it again
    lib.hidden[path] = nil
    save_lib()
    return false
  end
  return true
end

local function after_open()
  if settings.close_after_open then state.open = false end
end

local function open_project(path, new_tab)
  if new_tab == nil then new_tab = settings.new_tab end
  if not file_exists(path) then
    missing[path] = true
    toast('File not found: ' .. path)
    return
  end
  refresh_open_projects()
  local proj = state.open_projects[pkey(path)]
  if proj then
    r.SelectProjectInstance(proj)
    toast('Switched to ' .. stem(path))
    after_open()
    return
  end
  if new_tab then r.Main_OnCommand(CMD_NEW_TAB, 0) end
  r.Main_openProject(path)
  local _, fn = r.EnumProjects(-1)
  if pkey(fn) == pkey(path) then
    toast('Opened ' .. stem(path))
    state.recent_t = -1e9 -- re-read the recent list
    after_open()
  end
end

local function open_file_dialog()
  local start = state.recent[1] and dirname(state.recent[1]) or ''
  local ok, path = r.GetUserFileNameForRead(start, 'Open project', '*.rpp;*.RPP')
  if ok and path and path ~= '' then open_project(path) end
end

local function choose_cover(e)
  local ok, path = r.GetUserFileNameForRead(e.dir, 'Choose a cover image for ' .. e.name, '*.png;*.jpg;*.jpeg')
  if ok and path and path ~= '' then set_cover(e, path) end
end

------------------------------------------------------------------------
-- New project
------------------------------------------------------------------------
local METERS = { { 4, 4 }, { 3, 4 }, { 2, 4 }, { 5, 4 }, { 6, 8 }, { 7, 8 }, { 9, 8 }, { 12, 8 } }

local function new_form(template_path)
  state.new = {
    name = '',
    template = template_path,  -- nil: REAPER's default new project
    bpm = 120, num = 4, den = 4,
    folder = default_project_folder(),
    new_tab = settings.new_tab,
    error = nil,
    focus = true,
    tempo_from = nil,          -- template whose tempo we filled in
  }
  state.page = 'new'
  if not state.templates then state.templates_t = -1e9 end
end

local function safe_name(s)
  s = trim((s or ''):gsub('[\\/:%*%?"<>|%c]', '-'))
  s = s:gsub('^%.+', '')
  return s
end

local function apply_tempo(bpm, num, den)
  local cnt = r.CountTempoTimeSigMarkers(0)
  if cnt > 0 then
    local _, timepos, _, _, _, _, _, linear = r.GetTempoTimeSigMarker(0, 0)
    r.SetTempoTimeSigMarker(0, 0, timepos, -1, -1, bpm, num, den, linear)
  else
    local cur_num, cur_den = r.TimeMap_GetTimeSigAtTime(0, 0)
    if cur_num == num and cur_den == den then
      r.SetCurrentBPM(0, bpm, false)
    else
      r.SetTempoTimeSigMarker(0, -1, 0, -1, -1, bpm, num, den, false)
    end
  end
  r.UpdateTimeline()
end

local function create_project()
  local f = state.new
  f.error = nil
  local name = safe_name(f.name)
  if name == '' then f.error = 'Give the project a name.' return end
  local base = trim(f.folder or '')
  if base == '' then f.error = 'Choose a folder for the project.' return end
  local dir = base .. SEP .. name
  local rpp = dir .. SEP .. name .. '.rpp'
  if file_exists(rpp) then f.error = 'There\'s already a project called "' .. name .. '" in that folder.' return end
  if f.template and not file_exists(f.template) then f.error = 'The template file is missing.' return end

  -- 1. A fresh project, in a new tab or in this one (REAPER asks to save the current one).
  if f.new_tab then
    r.Main_OnCommand(CMD_NEW_TAB, 0)
  else
    r.Main_OnCommand(CMD_NEW_PROJECT, 0)
    -- Cancelled the save prompt: the old project is still here and still unsaved.
    if r.IsProjectDirty(0) ~= 0 then
      f.error = 'Cancelled: the current project is still open.'
      return
    end
  end
  -- The project in front is now new and empty, so loading the template asks nothing.
  if f.template then r.Main_openProject('template:' .. f.template) end

  -- 2. Tempo and meter.
  r.Undo_BeginBlock()
  apply_tempo(f.bpm, f.num, f.den)
  r.Undo_EndBlock('Set tempo and time signature', -1)

  -- 3. Save it into its own folder.
  r.RecursiveCreateDirectory(dir, 0)
  r.Main_SaveProjectEx(0, rpp, 0)
  if not file_exists(rpp) then
    f.error = 'Couldn\'t save to ' .. dir .. '. Check that the folder is writable.'
    return
  end
  local _, cur = r.EnumProjects(-1)
  if pkey(cur) ~= pkey(rpp) then r.Main_openProject('noprompt:' .. rpp) end

  settings.project_folder = base
  settings.new_tab = f.new_tab
  save_settings()
  state.recent_t = -1e9
  state.page = 'browse'
  state.view_set = 'recent'
  state.sel.recent = rpp
  toast('Created ' .. name)
  after_open()
end

local function browse_folder()
  local f = state.new
  if r.JS_Dialog_BrowseForFolder then
    local rv, folder = r.JS_Dialog_BrowseForFolder('Where should new projects go?', f.folder)
    if rv == 1 and folder and folder ~= '' then f.folder = folder end
  else
    -- Without js_ReaScriptAPI: pick any file inside the folder.
    local ok, path = r.GetUserFileNameForRead(f.folder, 'Pick any file in the folder for new projects', '')
    if ok and path ~= '' then f.folder = dirname(path) end
  end
end

------------------------------------------------------------------------
-- Lists
------------------------------------------------------------------------
local function query_words()
  local words = {}
  for w in state.query:lower():gmatch('%S+') do words[#words + 1] = w end
  return words
end

local function matches(e, words)
  if #words == 0 then return true end
  local t = info[e.path]
  local hay = (e.name .. ' ' .. (e.file_name or '') .. ' ' .. e.folder .. ' ' .. (e.sub or '') .. ' ' .. ((t and t.notes) or '')):lower()
  for _, w in ipairs(words) do
    if not hay:find(w, 1, true) then return false end
  end
  return true
end

local function view() return settings.view end

local function build_list()
  local v = view()
  local fid = folder_view(v)
  local words = query_words()
  local src = {}
  if v == 'templates' then
    src = state.templates or {}
  elseif v == 'pinned' then
    for _, p in ipairs(lib.pins) do src[#src + 1] = entry_for(p) end
  elseif fid then
    local f = find_folder(fid)
    if f then
      for _, p in ipairs(f.items) do src[#src + 1] = entry_for(p) end
    end
  else
    for _, p in ipairs(state.recent) do
      if not is_hidden(p) then src[#src + 1] = entry_for(p) end
    end
  end
  -- Check every file (not just the visible rows) so missing ones can be counted and hidden.
  local n_missing = 0
  if v ~= 'templates' then
    for _, e in ipairs(src) do
      want_info(e.path)
      if missing[e.path] then n_missing = n_missing + 1 end
    end
  end
  state.n_missing = n_missing
  local hide = settings.hide_missing and v ~= 'templates'
  local list = {}
  for i, e in ipairs(src) do
    if matches(e, words) and not (hide and missing[e.path]) then
      e._order = i
      list[#list + 1] = e
    end
  end
  local s = settings.sort
  if fid and s == 'recent' then
    -- in a folder: last used first, then the rest as added
    for _, e in ipairs(list) do e._used = last_used(e.path) end
    table.sort(list, function(a, b)
      if a._used ~= b._used then return a._used > b._used end
      return a._order < b._order
    end)
  elseif v ~= 'templates' and s == 'saved' then
    table.sort(list, function(a, b)
      local ta, tb = info[a.path] and info[a.path].saved or 0, info[b.path] and info[b.path].saved or 0
      if ta ~= tb then return ta > tb end
      return a._order < b._order
    end)
  elseif s == 'name' then
    table.sort(list, function(a, b) return a.name:lower() < b.name:lower() end)
  end
  state.list = list
  return list
end

local function selected_entry()
  local key = state.sel[view()]
  if key then
    for i, e in ipairs(state.list) do
      if e.path == key then return e, i end
    end
  end
  local e = state.list[1]
  if e then state.sel[view()] = e.path end
  return e, e and 1 or nil
end

local function select_index(i)
  local e = state.list[i]
  if e then
    state.sel[view()] = e.path
    state.scroll_to_sel = true
  end
end

local function activate(e)
  if not e then return end
  if e.template then new_form(e.path) else later(open_project, e.path) end
end

local function refresh(now)
  if now - state.recent_t > 3 then
    state.recent_t = now
    local paths = read_recent()
    local sig = table.concat(paths, '\n')
    if sig ~= state.recent_sig then
      state.recent_sig = sig
      state.recent_raw = paths
      for _, p in ipairs(paths) do want_info(p) end
    end
    -- REAPER's own order isn't reliable, so sort by when each was last used
    state.recent = by_last_use(state.recent_raw or {})
  end
  if (view() == 'templates' or state.page == 'new') and now - state.templates_t > 10 then
    state.templates_t = now
    state.templates, state.template_root = scan_templates()
  end
end

------------------------------------------------------------------------
-- Drawing: pieces
------------------------------------------------------------------------
local function summary(e, t)
  if missing[e.path] then return 'File not found' end
  if not t then return 'Reading…' end
  if t.bad then return 'Not a REAPER project file' end
  local parts = { plural(t.tracks, 'track') }
  if t.bpm then parts[#parts + 1] = fmt_bpm(t.bpm) end
  if t.num and t.den then parts[#parts + 1] = t.num .. '/' .. t.den end
  return table.concat(parts, ' · ')
end

local function draw_context_menu(e)
  if not ImGui.BeginPopupContextItem(ctx) then return end
  state.sel[view()] = e.path
  if e.template then
    if ImGui.MenuItem(ctx, 'New project from this template') then new_form(e.path) end
    if ImGui.MenuItem(ctx, 'Open the template file to edit it') then later(open_project, e.path) end
  else
    if ImGui.MenuItem(ctx, 'Open') then later(open_project, e.path, false) end
    if ImGui.MenuItem(ctx, 'Open in new tab') then later(open_project, e.path, true) end
    ImGui.Separator(ctx)
    if ImGui.MenuItem(ctx, is_pinned(e.path) and 'Unpin' or 'Pin') then toggle_pin(e.path) end
    if ImGui.MenuItem(ctx, 'Rename…', 'F2') then ask_rename(e) end
    if e.name ~= e.file_name and ImGui.MenuItem(ctx, 'Use the file name again') then rename_project(e, nil) end
    local cur = folder_of(e.path)
    if ImGui.BeginMenu(ctx, cur and 'Move to folder' or 'Add to folder') then
      for _, f in ipairs(lib.folders) do
        if ImGui.MenuItem(ctx, f.name .. '##mf' .. f.id, nil, cur == f) then move_to_folder(e.path, f.id) end
      end
      if #lib.folders > 0 then ImGui.Separator(ctx) end
      if ImGui.MenuItem(ctx, 'New folder…') then ask_folder_name(nil, e.path) end
      if cur then
        ImGui.Separator(ctx)
        if ImGui.MenuItem(ctx, 'Take out of "' .. cur.name .. '"') then move_to_folder(e.path, nil) end
      end
      ImGui.EndMenu(ctx)
    end
  end
  if ImGui.MenuItem(ctx, 'Show in ' .. FILE_MANAGER) then reveal_in_file_manager(e.path, true) end
  if ImGui.MenuItem(ctx, 'Copy path') then ImGui.SetClipboardText(ctx, e.path) end
  ImGui.Separator(ctx)
  if ImGui.MenuItem(ctx, 'Choose cover image…') then later(choose_cover, e) end
  local c = lib.covers[e.path]
  if type(c) == 'string' then
    if ImGui.MenuItem(ctx, 'Remove cover image') then lib.covers[e.path] = nil; save_lib() end
  elseif c == false then
    if folder_cover[e.path] and ImGui.MenuItem(ctx, 'Use the image in the project folder') then
      lib.covers[e.path] = nil; save_lib()
    end
  elseif folder_cover[e.path] then
    if ImGui.MenuItem(ctx, 'Don\'t use the image in the project folder') then lib.covers[e.path] = false; save_lib() end
  end
  if not e.template and view() == 'recent' then
    ImGui.Separator(ctx)
    if ImGui.MenuItem(ctx, 'Remove from list') then remove_from_list(e) end
  end
  ImGui.EndPopup(ctx)
end

local function pill(dl, x2, cy, text, col)
  ImGui.PushFont(ctx, font_bold, fs(FS.tiny))
  local tw, th = ImGui.CalcTextSize(ctx, text)
  local px, py = 6, 2
  local x1 = x2 - tw - px * 2
  ImGui.DrawList_AddRectFilled(dl, x1, cy - th / 2 - py, x2, cy + th / 2 + py, with_alpha(col, 0.18), 99)
  ImGui.DrawList_AddText(dl, x1 + px, cy - th / 2, col, text)
  ImGui.PopFont(ctx)
  return x1
end

local function draw_row(e, i, selected)
  local lh = ImGui.GetTextLineHeight(ctx)
  local row_h = math.max(48, math.floor(lh * 2 + 18))
  local pressed = ImGui.Selectable(ctx, '##row' .. i, selected,
    ImGui.SelectableFlags_AllowDoubleClick | ImGui.SelectableFlags_AllowOverlap, 0, row_h)
  local hovered = ImGui.IsItemHovered(ctx)
  if pressed then state.sel[view()] = e.path end
  if not e.template and ImGui.BeginDragDropSource(ctx) then -- drag onto a folder in the sidebar
    ImGui.SetDragDropPayload(ctx, 'HASY_PD_PROJECT', e.path)
    ImGui.Text(ctx, e.name)
    ImGui.TextColored(ctx, dim_text(0.5), 'Drop on a folder')
    ImGui.EndDragDropSource(ctx)
  end
  accept_cover_drop(e)
  if hovered and ImGui.IsMouseDoubleClicked(ctx, ImGui.MouseButton_Left) then activate(e) end
  draw_context_menu(e)
  if state.scroll_to_sel and selected then
    ImGui.SetScrollHereY(ctx, 0.5)
    state.scroll_to_sel = false
  end
  if not ImGui.IsItemVisible(ctx) then return end
  want_info(e.path)

  local dl = ImGui.GetWindowDrawList(ctx)
  local x1, y1 = ImGui.GetItemRectMin(ctx)
  local x2, y2 = ImGui.GetItemRectMax(ctx)
  if selected then ImGui.DrawList_AddRectFilled(dl, x1, y1 + 3, x1 + 3, y2 - 3, settings.col_accent, 2) end
  local t = info[e.path]
  local gone = missing[e.path]

  local th = row_h - 12
  draw_cover(dl, x1 + 10, y1 + 6, th, e)
  local tx = x1 + 10 + th + 12

  -- right side: age + badges
  local cy = (y1 + y2) / 2
  local right = x2 - 10
  local when = t and t.saved
  if not e.template and settings.sort == 'recent' and not state.open_projects[pkey(e.path)] then
    local u = lib.used[pkey(e.path)]
    if u and u > (when or 0) then when = u end
  end
  local age = e.template and (e.sub or '') or fmt_age(when)
  if age ~= '' then
    ImGui.PushFont(ctx, nil, fs(FS.small))
    local aw = ImGui.CalcTextSize(ctx, age)
    local max_aw = math.max(40, (x2 - tx) * 0.3)
    if aw > max_aw then age = fit_text(age, max_aw); aw = ImGui.CalcTextSize(ctx, age) end
    ImGui.DrawList_AddText(dl, right - aw, cy - ImGui.GetTextLineHeight(ctx) / 2, dim_text(0.5), age)
    ImGui.PopFont(ctx)
    right = right - aw - 10
  end
  if not e.template then
    if state.open_projects[pkey(e.path)] then
      right = pill(dl, right, cy, pkey(e.path) == state.active_key and 'CURRENT' or 'OPEN', settings.col_accent) - 8
    end
    if view() ~= 'pinned' and is_pinned(e.path) then
      icon_pin(dl, right - 6, cy, lh * 0.85, dim_text(0.55), true)
      right = right - 18
    end
  end

  local text_w = math.max(20, right - tx - 4)
  local name_col = gone and dim_text(0.45) or settings.col_text
  ImGui.PushFont(ctx, font_bold, fs(FS.body))
  local nlh = ImGui.GetTextLineHeight(ctx)
  local ny = cy - (nlh + lh * 0.85 + 2) / 2
  ImGui.DrawList_AddText(dl, tx, ny, name_col, fit_text(e.name, text_w))
  ImGui.PopFont(ctx)
  ImGui.PushFont(ctx, nil, fs(FS.small))
  local sub = summary(e, t)
  ImGui.DrawList_AddText(dl, tx, ny + nlh + 2, gone and THEME.error or dim_text(0.5), fit_text(sub, text_w))
  ImGui.PopFont(ctx)
end

local function draw_list(w, h)
  if not ImGui.BeginChild(ctx, '##list', w, h) then return end
  local list = state.list
  local sel = state.sel[view()]
  ImGui.PushStyleVar(ctx, ImGui.StyleVar_ItemSpacing, 0, 2)
  for i, e in ipairs(list) do
    ImGui.PushID(ctx, i)
    draw_row(e, i, e.path == sel)
    ImGui.PopID(ctx)
  end
  ImGui.PopStyleVar(ctx)

  if #list == 0 then
    ImGui.Dummy(ctx, 0, 24)
    local msg
    if state.query ~= '' then msg = 'Nothing matches "' .. state.query .. '".'
    elseif settings.hide_missing and (state.n_missing or 0) > 0 and view() ~= 'templates' then
      msg = 'Every project here has a missing file, and those are hidden.\nTurn off "Hide missing" to see them.'
    elseif view() == 'pinned' then msg = 'Nothing pinned yet.\nRight-click a project, or use Pin in its details, to keep it here.'
    elseif folder_view(view()) then
      msg = 'This folder is empty.\nIn Recent or Pinned, right-click a project > Add to folder,\nor drag it onto this folder in the sidebar.'
    elseif view() == 'templates' then
      msg = 'No project templates yet.\nIn REAPER: File > Project templates > Save project as template…'
    else msg = 'No recent projects yet.\nOpen or create one and it shows up here.' end
    ImGui.PushTextWrapPos(ctx, 0)
    ImGui.TextColored(ctx, dim_text(0.5), msg)
    ImGui.PopTextWrapPos(ctx)
  end
  ImGui.EndChild(ctx)
end

local function meta_row(label, value, col_x)
  ImGui.TextColored(ctx, dim_text(0.5), label)
  ImGui.SameLine(ctx, col_x)
  ImGui.Text(ctx, value)
end

-- Little picture of the first tracks, with their colors and folder indents.
local function draw_track_map(e, t, w, max_rows)
  if not t or not t.track_list or #t.track_list == 0 then return end
  local dl = ImGui.GetWindowDrawList(ctx)
  ImGui.PushFont(ctx, nil, fs(FS.small))
  local lh = ImGui.GetTextLineHeight(ctx)
  local rows = math.min(#t.track_list, max_rows)
  local x, y = ImGui.GetCursorScreenPos(ctx)
  for i = 1, rows do
    local tr = t.track_list[i]
    local ry = y + (i - 1) * (lh + 3)
    local indent = math.min(tr.depth or 0, 4) * 10
    local col = tr.col or dim_text(0.25)
    ImGui.DrawList_AddRectFilled(dl, x + indent, ry + 2, x + indent + 4, ry + lh - 2, col, 2)
    local name = (tr.name and tr.name ~= '') and tr.name or ('Track ' .. i)
    ImGui.DrawList_AddText(dl, x + indent + 10, ry, tr.name and dim_text(0.8) or dim_text(0.4),
      fit_text(name, w - indent - 10))
  end
  ImGui.Dummy(ctx, w, rows * (lh + 3))
  if t.tracks > rows then ImGui.TextColored(ctx, dim_text(0.4), '+ ' .. plural(t.tracks - rows, 'more track')) end
  ImGui.PopFont(ctx)
end

-- Which of your folders the project is in.
local function folder_picker(e, w)
  local cur = folder_of(e.path)
  ImGui.AlignTextToFramePadding(ctx)
  ImGui.TextColored(ctx, dim_text(0.5), 'Folder')
  ImGui.SameLine(ctx)
  ImGui.SetNextItemWidth(ctx, math.max(60, w - (ImGui.GetCursorPosX(ctx) - ImGui.GetCursorStartPos(ctx))))
  if ImGui.BeginCombo(ctx, '##folderpick', cur and cur.name or 'None') then
    if ImGui.Selectable(ctx, 'None', cur == nil) then move_to_folder(e.path, nil) end
    for _, f in ipairs(lib.folders) do
      if ImGui.Selectable(ctx, f.name .. '##pf' .. f.id, cur == f) then move_to_folder(e.path, f.id) end
    end
    ImGui.Separator(ctx)
    if ImGui.Selectable(ctx, 'New folder…') then ask_folder_name(nil, e.path) end
    ImGui.EndCombo(ctx)
  end
end

local function draw_details(e, w, compact)
  local t = info[e.path]
  want_info(e.path)
  local gone = missing[e.path]
  local sp = ImGui.GetStyleVar(ctx, ImGui.StyleVar_ItemSpacing)

  if compact then
    -- cover beside the name, everything else below
    local size = 76
    if cover_item(e, size, true) then later(choose_cover, e) end
    ImGui.SameLine(ctx, 0, 12)
    ImGui.BeginGroup(ctx)
    eyebrow(e.template and 'Template' or 'Selected project')
    ImGui.PushFont(ctx, font_bold, fs(FS.head))
    ImGui.Text(ctx, fit_text(e.name, w - size - 14))
    ImGui.PopFont(ctx)
    ImGui.PushFont(ctx, nil, fs(FS.small))
    ImGui.TextColored(ctx, gone and THEME.error or dim_text(0.55), fit_text(summary(e, t), w - size - 14))
    ImGui.PopFont(ctx)
    ImGui.EndGroup(ctx)
  else
    eyebrow(e.template and 'Selected template' or 'Selected project')
    if cover_item(e, math.min(w, 240), true) then later(choose_cover, e) end
    local c = lib.covers[e.path]
    local custom = type(c) == 'string'
    local from_folder = c == nil and folder_cover[e.path]
    ImGui.PushFont(ctx, nil, fs(FS.small))
    ImGui.PushStyleVar(ctx, ImGui.StyleVar_FramePadding, 4, 1)
    if link_button(custom and 'Change cover…' or 'Add cover image…') then later(choose_cover, e) end
    if custom then
      ImGui.SameLine(ctx, 0, 2)
      if link_button('Remove') then lib.covers[e.path] = nil; save_lib() end
    elseif from_folder then
      ImGui.SameLine(ctx, 0, 6)
      ImGui.AlignTextToFramePadding(ctx)
      ImGui.TextColored(ctx, dim_text(0.35), fit_text('from ' .. basename(folder_cover[e.path]), math.max(20, w - 140)))
    end
    ImGui.PopStyleVar(ctx)
    ImGui.PopFont(ctx)
    ImGui.PushFont(ctx, font_bold, fs(FS.head))
    ImGui.PushTextWrapPos(ctx, ImGui.GetCursorPosX(ctx) + w)
    ImGui.Text(ctx, e.name)
    ImGui.PopTextWrapPos(ctx)
    ImGui.PopFont(ctx)
    if e.name ~= e.file_name then
      ImGui.PushFont(ctx, nil, fs(FS.small))
      ImGui.TextColored(ctx, dim_text(0.4), fit_text('File: ' .. basename(e.path), w))
      ImGui.PopFont(ctx)
    end
  end

  local sub = (t and t.notes and t.notes:match('^[^\n]+')) or (e.template and e.sub) or e.folder
  if sub and sub ~= e.name and not compact then
    ImGui.PushFont(ctx, nil, fs(FS.small))
    ImGui.PushTextWrapPos(ctx, ImGui.GetCursorPosX(ctx) + w)
    ImGui.TextColored(ctx, dim_text(0.55), sub)
    ImGui.PopTextWrapPos(ctx)
    ImGui.PopFont(ctx)
  end

  -- actions
  ImGui.Dummy(ctx, 0, 2)
  if e.template then
    if primary_button('Use template  →', w) then new_form(e.path) end
    if link_button('Edit template file') then later(open_project, e.path) end
  else
    local is_open = state.open_projects[pkey(e.path)]
    local label = is_open and (pkey(e.path) == state.active_key and 'Go to project  →' or 'Switch to tab  →') or 'Open project  →'
    if gone then ImGui.BeginDisabled(ctx) end
    if primary_button(label, w) then later(open_project, e.path) end
    if gone then ImGui.EndDisabled(ctx) end
    if not is_open then
      local rv, v = ImGui.Checkbox(ctx, 'Open in new tab', settings.new_tab)
      if rv then settings.new_tab = v; save_settings() end
    end
    local pinned = is_pinned(e.path)
    local pin_label = pinned and 'Unpin' or 'Pin project'
    if link_button(pin_label) then toggle_pin(e.path) end
    ImGui.SameLine(ctx, 0, 2)
    if link_button('Rename…') then ask_rename(e) end
    local row_w = button_width(pin_label) + button_width('Rename…') + button_width('Show in ' .. FILE_MANAGER) + 4
    if row_w <= w then ImGui.SameLine(ctx, 0, 2) end
  end
  if not e.template then
    if link_button('Show in ' .. FILE_MANAGER) then reveal_in_file_manager(e.path, true) end
    folder_picker(e, w)
  end

  -- facts
  if t and not t.bad then
    ImGui.Dummy(ctx, 0, 2)
    ImGui.PushFont(ctx, nil, fs(FS.small))
    local col_x = ImGui.GetCursorPosX(ctx) + math.min(110, w * 0.45)
    if compact then col_x = ImGui.GetCursorPosX(ctx) + math.min(100, w * 0.4) end
    meta_row('Tracks', tostring(t.tracks), col_x)
    meta_row('Tempo', fmt_bpm(t.bpm) or '-', col_x)
    meta_row('Time signature', (t.num and t.den) and (t.num .. '/' .. t.den) or '-', col_x)
    if t.srate and t.srate > 0 then meta_row('Sample rate', ('%g kHz'):format(t.srate / 1000), col_x) end
    if not e.template then
      meta_row('Length', fmt_len(t.length), col_x)
      meta_row('Items', tostring(t.items), col_x)
    end
    meta_row('Last saved', fmt_date(t.saved), col_x)
    meta_row('File size', fmt_size(t.size), col_x)
    ImGui.PopFont(ctx)

    if t.notes and t.notes:find('\n') and not compact then
      ImGui.Dummy(ctx, 0, 2)
      eyebrow('Notes')
      ImGui.PushFont(ctx, nil, fs(FS.small))
      ImGui.PushTextWrapPos(ctx, ImGui.GetCursorPosX(ctx) + w)
      ImGui.TextColored(ctx, dim_text(0.7), t.notes)
      ImGui.PopTextWrapPos(ctx)
      ImGui.PopFont(ctx)
    end

    if #t.track_list > 0 then
      ImGui.Dummy(ctx, 0, 2)
      eyebrow('Tracks')
      draw_track_map(e, t, w, compact and 8 or 14)
    end
  end

  ImGui.Dummy(ctx, 0, sp)
  ImGui.PushFont(ctx, nil, fs(FS.tiny))
  ImGui.PushTextWrapPos(ctx, ImGui.GetCursorPosX(ctx) + w)
  ImGui.TextColored(ctx, dim_text(0.4), e.path)
  ImGui.PopTextWrapPos(ctx)
  ImGui.PopFont(ctx)
end

local function draw_inspector(w, h, compact)
  ImGui.PushStyleColor(ctx, ImGui.Col_ChildBg, settings.col_panel)
  ImGui.PushStyleVar(ctx, ImGui.StyleVar_WindowPadding, 14, 14)
  local visible = ImGui.BeginChild(ctx, '##inspector', w, h, ImGui.ChildFlags_AlwaysUseWindowPadding)
  ImGui.PopStyleVar(ctx)
  ImGui.PopStyleColor(ctx)
  if visible then
    local e = selected_entry()
    local iw = ImGui.GetContentRegionAvail(ctx)
    if e then
      draw_details(e, iw, compact)
    else
      ImGui.TextColored(ctx, dim_text(0.45), 'Select a project to see its details.')
    end
  end
  if visible then ImGui.EndChild(ctx) end -- ReaImGui: only when BeginChild returned true
end

-- "Pick up where you left off": the newest recent project that isn't the one in front.
local function resume_candidate()
  for _, p in ipairs(state.recent) do
    if not is_hidden(p) and pkey(p) ~= state.active_key and not missing[p] then return entry_for(p) end
  end
end

local function draw_resume(w)
  local e = resume_candidate()
  if not e then return 0 end
  want_info(e.path)
  local t = info[e.path]
  local narrow = w < 460
  local cover = narrow and 56 or 76
  local h = cover + 28
  ImGui.PushStyleColor(ctx, ImGui.Col_ChildBg, settings.col_panel)
  ImGui.PushStyleVar(ctx, ImGui.StyleVar_WindowPadding, 14, 14)
  if ImGui.BeginChild(ctx, '##resume', w, h, ImGui.ChildFlags_AlwaysUseWindowPadding,
      ImGui.WindowFlags_NoScrollbar | ImGui.WindowFlags_NoScrollWithMouse) then
    local inner = ImGui.GetContentRegionAvail(ctx)
    local btn = 'Continue  →'
    local bw = button_width(btn)
    local show_btn = inner - cover - bw - 24 > 120
    cover_item(e, cover)
    if ImGui.IsItemHovered(ctx) and ImGui.IsMouseDoubleClicked(ctx, ImGui.MouseButton_Left) then later(open_project, e.path) end
    ImGui.SameLine(ctx, 0, 14)
    ImGui.BeginGroup(ctx)
    local tw = inner - cover - 14 - (show_btn and (bw + 12) or 0)
    local lh = ImGui.GetTextLineHeight(ctx)
    ImGui.Dummy(ctx, 0, math.max(0, (cover - lh * 3.2) / 2 - 4))
    eyebrow('Pick up where you left off')
    ImGui.PushFont(ctx, font_bold, fs(narrow and FS.head or FS.display))
    ImGui.Text(ctx, fit_text(e.name, tw))
    ImGui.PopFont(ctx)
    ImGui.PushFont(ctx, nil, fs(FS.small))
    local line = summary(e, t)
    if t and t.saved then line = line .. ' · saved ' .. fmt_age(t.saved):lower() end
    ImGui.TextColored(ctx, dim_text(0.55), fit_text(line, tw))
    ImGui.PopFont(ctx)
    ImGui.EndGroup(ctx)
    if not show_btn then
      -- narrow: the whole card opens it
      local x1, y1 = ImGui.GetWindowPos(ctx)
      local ww, wh = ImGui.GetWindowSize(ctx)
      if ImGui.IsMouseHoveringRect(ctx, x1, y1, x1 + ww, y1 + wh) then
        ImGui.SetMouseCursor(ctx, ImGui.MouseCursor_Hand)
        if ImGui.IsMouseClicked(ctx, ImGui.MouseButton_Left) then later(open_project, e.path) end
      end
    else
      local sx, sy = ImGui.GetCursorStartPos(ctx)
      ImGui.SameLine(ctx, sx + inner - bw)
      ImGui.SetCursorPosY(ctx, sy + (cover - ImGui.GetFrameHeight(ctx)) / 2)
      if primary_button(btn) then later(open_project, e.path) end
    end
    ImGui.EndChild(ctx) -- ReaImGui: only when BeginChild returned true
  end
  ImGui.PopStyleVar(ctx)
  ImGui.PopStyleColor(ctx)
  return h
end

------------------------------------------------------------------------
-- Drawing: layout
------------------------------------------------------------------------
local VIEWS = {
  { 'recent', 'Recent', icon_clock },
  { 'pinned', 'Pinned', icon_pin },
  { 'templates', 'Templates', icon_template },
}

local function set_view(v)
  if settings.view ~= v then
    settings.view = v
    state.query = ''
    state.scroll_to_sel = true
  end
  state.page = 'browse'
end

local function view_count(v)
  if v == 'pinned' then return #lib.pins end
  if v == 'templates' then return state.templates and #state.templates or nil end
  local n = 0
  for _, p in ipairs(state.recent) do if not is_hidden(p) then n = n + 1 end end
  return n
end

-- Accepts a project dragged from the list: into folder `f`, or a new folder when f is nil.
local function folder_drop_target(f)
  if not ImGui.BeginDragDropTarget(ctx) then return end
  local ok, path = ImGui.AcceptDragDropPayload(ctx, 'HASY_PD_PROJECT')
  if ok and path and path ~= '' then
    if f then move_to_folder(path, f.id) else ask_folder_name(nil, path) end
  end
  ImGui.EndDragDropTarget(ctx)
end

local function swap_folders(i, j)
  local fl = lib.folders
  if fl[i] and fl[j] then fl[i], fl[j] = fl[j], fl[i]; save_lib() end
end

local function draw_folder_menu(f)
  if not ImGui.BeginPopupContextItem(ctx) then return end
  local _, i = find_folder(f.id)
  i = i or 0
  if ImGui.MenuItem(ctx, 'Rename…') then ask_folder_name(f.id) end
  if ImGui.BeginMenu(ctx, 'Color') then
    for k, c in ipairs(FOLDER_COLORS) do
      if (k - 1) % 4 ~= 0 then ImGui.SameLine(ctx) end
      if ImGui.ColorButton(ctx, '##fc' .. k, c, ImGui.ColorEditFlags_NoTooltip, 22, 22) then
        f.color = c
        save_lib()
      end
    end
    if ImGui.MenuItem(ctx, 'No color', nil, f.color == nil) then f.color = nil; save_lib() end
    ImGui.EndMenu(ctx)
  end
  -- reordering waits for the next frame, so the sidebar isn't changed while it's drawn
  if ImGui.MenuItem(ctx, 'Move up', nil, false, i > 1) then later(swap_folders, i, i - 1) end
  if ImGui.MenuItem(ctx, 'Move down', nil, false, i < #lib.folders) then later(swap_folders, i, i + 1) end
  ImGui.Separator(ctx)
  if ImGui.BeginMenu(ctx, 'Delete folder') then
    ImGui.TextDisabled(ctx, 'Only the folder goes. The projects and their files stay.')
    if ImGui.MenuItem(ctx, 'Delete "' .. f.name .. '"') then later(delete_folder, f.id) end
    ImGui.EndMenu(ctx)
  end
  ImGui.EndPopup(ctx)
end

local function draw_sidebar(w, h)
  ImGui.PushStyleColor(ctx, ImGui.Col_ChildBg, settings.col_panel)
  ImGui.PushStyleVar(ctx, ImGui.StyleVar_WindowPadding, 10, 16)
  local visible = ImGui.BeginChild(ctx, '##sidebar', w, h, ImGui.ChildFlags_AlwaysUseWindowPadding,
    ImGui.WindowFlags_NoScrollbar)
  ImGui.PopStyleVar(ctx)
  ImGui.PopStyleColor(ctx)
  if visible then
    ImGui.Indent(ctx, 6)
    ImGui.PushFont(ctx, font_bold, fs(FS.body))
    ImGui.Text(ctx, 'R E A P E R')
    ImGui.PopFont(ctx)
    ImGui.PushFont(ctx, nil, fs(FS.small))
    ImGui.TextColored(ctx, dim_text(0.45), 'Project dashboard')
    ImGui.PopFont(ctx)
    ImGui.Unindent(ctx, 6)
    ImGui.Dummy(ctx, 0, 8)

    local lh = ImGui.GetTextLineHeight(ctx)
    local row_h = lh + 14
    ImGui.PushStyleVar(ctx, ImGui.StyleVar_ItemSpacing, 0, 3)
    ImGui.PushStyleVar(ctx, ImGui.StyleVar_SelectableTextAlign, 0, 0.5)
    for _, v in ipairs(VIEWS) do
      local on = state.page == 'browse' and view() == v[1]
      if ImGui.Selectable(ctx, '##nav' .. v[1], on, 0, 0, row_h) then set_view(v[1]) end
      local dl = ImGui.GetWindowDrawList(ctx)
      local x1, y1 = ImGui.GetItemRectMin(ctx)
      local x2, y2 = ImGui.GetItemRectMax(ctx)
      local cy = (y1 + y2) / 2
      local col = on and lighten(settings.col_accent, 0.3) or dim_text(0.8)
      v[3](dl, x1 + 16, cy, lh * 0.95, col, on)
      ImGui.DrawList_AddText(dl, x1 + 32, cy - lh / 2, on and settings.col_text or dim_text(0.8), v[2])
      local n = view_count(v[1])
      if n and n > 0 then
        local s = tostring(n)
        local cw = ImGui.CalcTextSize(ctx, s)
        ImGui.DrawList_AddText(dl, x2 - cw - 10, cy - lh / 2, dim_text(0.35), s)
      end
    end
    ImGui.PopStyleVar(ctx, 2)

    -- folders
    ImGui.Dummy(ctx, 0, 6)
    local fh = ImGui.GetFrameHeight(ctx)
    local bottom_h = fh * 2 + 8 + lh * 2
    local start_x = ImGui.GetCursorPosX(ctx)
    local inner_w = ImGui.GetContentRegionAvail(ctx)
    local plus = math.floor(fh * 0.8)
    ImGui.SetCursorPosX(ctx, start_x + 6)
    local hy = ImGui.GetCursorPosY(ctx)
    ImGui.SetCursorPosY(ctx, hy + math.max(0, (plus - lh * 0.74) / 2))
    eyebrow('Folders')
    ImGui.SameLine(ctx, start_x + inner_w - plus)
    ImGui.SetCursorPosY(ctx, hy)
    if icon_button('##newfolder', icon_plus, 'New folder (or drop a project here)', plus) then ask_folder_name(nil) end
    folder_drop_target(nil)
    ImGui.Dummy(ctx, 0, 2)

    local _, avail_h = ImGui.GetContentRegionAvail(ctx)
    ImGui.PushStyleColor(ctx, ImGui.Col_ChildBg, 0)
    if ImGui.BeginChild(ctx, '##folderlist', 0, math.max(row_h, avail_h - bottom_h)) then
      ImGui.PushStyleVar(ctx, ImGui.StyleVar_ItemSpacing, 0, 3)
      if #lib.folders == 0 then
        ImGui.PushFont(ctx, nil, fs(FS.small))
        ImGui.Indent(ctx, 6)
        ImGui.PushTextWrapPos(ctx, 0)
        ImGui.TextColored(ctx, dim_text(0.35), 'Group projects your way. Nothing moves on disk.')
        ImGui.PopTextWrapPos(ctx)
        ImGui.Unindent(ctx, 6)
        ImGui.PopFont(ctx)
      end
      for _, f in ipairs(lib.folders) do
        local v = 'folder:' .. f.id
        local on = state.page == 'browse' and view() == v
        if ImGui.Selectable(ctx, '##navf' .. f.id, on, 0, 0, row_h) then set_view(v) end
        folder_drop_target(f)
        draw_folder_menu(f)
        local dl = ImGui.GetWindowDrawList(ctx)
        local x1, y1 = ImGui.GetItemRectMin(ctx)
        local x2, y2 = ImGui.GetItemRectMax(ctx)
        local cy = (y1 + y2) / 2
        local icol = f.color or (on and lighten(settings.col_accent, 0.3) or dim_text(0.8))
        icon_folder(dl, x1 + 16, cy, lh * 0.95, icol, on or f.color ~= nil)
        local s = tostring(#f.items)
        local cw = ImGui.CalcTextSize(ctx, s)
        ImGui.DrawList_AddText(dl, x2 - cw - 10, cy - lh / 2, dim_text(0.35), s)
        ImGui.DrawList_AddText(dl, x1 + 32, cy - lh / 2, on and settings.col_text or dim_text(0.8),
          fit_text(f.name, math.max(10, x2 - x1 - 32 - cw - 18)))
      end
      ImGui.PopStyleVar(ctx)
      ImGui.EndChild(ctx) -- ReaImGui: only when BeginChild returned true
    end
    ImGui.PopStyleColor(ctx)

    -- bottom
    ImGui.PushFont(ctx, nil, fs(FS.small))
    ImGui.TextColored(ctx, dim_text(0.35), 'Your projects.')
    ImGui.TextColored(ctx, dim_text(0.35), 'Ready when you are.')
    ImGui.PopFont(ctx)
    local bw = ImGui.GetContentRegionAvail(ctx)
    if ImGui.Button(ctx, 'Settings', bw) then state.open_settings = true end
  end
  if visible then ImGui.EndChild(ctx) end -- ReaImGui: only when BeginChild returned true
end

local SORTS = {
  { 'recent', 'Recent', 'Last used first' },
  { 'saved', 'Saved', 'Most recently saved first' },
  { 'name', 'A–Z', 'By name' },
}

local function draw_search(w)
  if state.focus_search then ImGui.SetKeyboardFocusHere(ctx); state.focus_search = false end
  ImGui.SetNextItemWidth(ctx, w)
  local hint = view() == 'templates' and 'Search templates…' or 'Search projects…'
  local _
  _, state.query = ImGui.InputTextWithHint(ctx, '##search', hint, state.query)
  state.search_active = ImGui.IsItemActive(ctx)
end

local function draw_heading(w)
  local titles = {
    recent = { 'My Studio', 'Pick up where you left off.' },
    pinned = { 'Pinned', 'The projects you keep coming back to.' },
    templates = { 'Templates', 'Start something new from a template.' },
  }
  local t = titles[view()]
  local f = find_folder(folder_view(view()))
  if f then
    t = { f.name, (#f.items == 0 and 'An empty folder.' or plural(#f.items, 'project') .. ' in this folder.')
      .. ' Nothing here moves on disk.' }
  end
  t = t or titles.recent
  local b1, b2 = 'Open file…', '+  New project'
  local bw = button_width(b1) + button_width(b2) + 8
  local fit_buttons = w - bw > 220
  local x0, y0 = ImGui.GetCursorPos(ctx)
  ImGui.BeginGroup(ctx)
  ImGui.PushFont(ctx, font_bold, fs(FS.display))
  ImGui.Text(ctx, t[1])
  ImGui.PopFont(ctx)
  ImGui.TextColored(ctx, dim_text(0.5), t[2])
  ImGui.EndGroup(ctx)
  if fit_buttons then
    -- Place both buttons explicitly, centered on the heading. (SameLine would put the
    -- second one back at the line's top, so they'd sit at different heights.)
    local _, gh = ImGui.GetItemRectSize(ctx)
    local by = y0 + math.max(0, (gh - ImGui.GetFrameHeight(ctx)) / 2)
    local bx = ImGui.GetCursorStartPos(ctx) + w - bw
    ImGui.SetCursorPos(ctx, bx, by)
    if ImGui.Button(ctx, b1) then state.want_open_file = true end
    ImGui.SetCursorPos(ctx, bx + button_width(b1) + 8, by)
    if primary_button(b2) then new_form(nil) end
    ImGui.SetCursorPos(ctx, x0, y0 + math.max(gh, ImGui.GetFrameHeight(ctx)))
    ImGui.Dummy(ctx, 0, 0)
  end
end

-- Narrow window: tabs and small buttons instead of the sidebar.
local function draw_compact_top(w)
  local opts = { { 'recent', 'Recent' }, { 'pinned', 'Pinned' }, { 'templates', 'Templates' } }
  local fh = ImGui.GetFrameHeight(ctx)
  local icons_w = fh * 4 + 8 * 3
  local seg_w = segmented_width(opts)
  local cur = state.page == 'browse' and view() or nil
  local v = segmented('views', opts, cur)
  if v ~= cur then set_view(v) end
  local x = ImGui.GetCursorStartPos(ctx) + w - icons_w
  if seg_w + 8 <= w - icons_w then ImGui.SameLine(ctx, x) else ImGui.SetCursorPosX(ctx, x) end
  local fid = folder_view(view())
  if icon_button('##folders', icon_folder, 'Folders') then ImGui.OpenPopup(ctx, 'folders_menu') end
  if fid then -- lit while a folder is shown
    local x1, y1 = ImGui.GetItemRectMin(ctx)
    local x2, y2 = ImGui.GetItemRectMax(ctx)
    ImGui.DrawList_AddRect(ImGui.GetWindowDrawList(ctx), x1, y1, x2, y2, settings.col_accent, 6, 0, 1.5)
  end
  if ImGui.BeginPopup(ctx, 'folders_menu') then
    for _, f in ipairs(lib.folders) do
      if ImGui.MenuItem(ctx, f.name .. '##cf' .. f.id, tostring(#f.items), fid == f.id) then set_view('folder:' .. f.id) end
    end
    if #lib.folders > 0 then ImGui.Separator(ctx) end
    if ImGui.MenuItem(ctx, 'New folder…') then ask_folder_name(nil) end
    ImGui.EndPopup(ctx)
  end
  ImGui.SameLine(ctx)
  if icon_button('##new', icon_plus, 'New project') then new_form(nil) end
  ImGui.SameLine(ctx)
  if icon_button('##openfile', icon_open, 'Open a project file…') then state.want_open_file = true end
  ImGui.SameLine(ctx)
  if icon_button('##settings', icon_gear, 'Settings') then state.open_settings = true end
end

local function draw_browse(w, h)
  local sp = ImGui.GetStyleVar(ctx, ImGui.StyleVar_ItemSpacing)
  local _, spy = ImGui.GetStyleVar(ctx, ImGui.StyleVar_ItemSpacing)
  local y0 = ImGui.GetCursorPosY(ctx)
  local compact = state.compact

  if not compact then
    draw_heading(w)
    ImGui.Dummy(ctx, 0, 4)
  end
  build_list()
  local tall_enough = h > (compact and 520 or 460)
  if view() == 'recent' and state.query == '' and tall_enough then
    if draw_resume(w) > 0 then ImGui.Dummy(ctx, 0, 4) end
  end

  -- section bar: title, sort, search
  ImGui.AlignTextToFramePadding(ctx)
  local cur_folder = find_folder(folder_view(view()))
  local section = cur_folder and cur_folder.name
    or ({ recent = 'Recent projects', pinned = 'Pinned projects', templates = 'Project templates' })[view()]
    or 'Projects'
  local sorts = view() == 'templates' and { SORTS[3] } or SORTS
  local search_w = math.min(220, math.max(120, w * 0.3))
  local sort_w = (view() ~= 'templates') and segmented_width(sorts) or 0
  local title_w = ImGui.CalcTextSize(ctx, section)
  -- "Hide missing" only shows up when some project files are gone (or while it's on).
  local show_miss = view() ~= 'templates' and ((state.n_missing or 0) > 0 or settings.hide_missing)
  local miss_label = ('Hide missing (%d)##hidemissing'):format(state.n_missing or 0)
  local miss_w = show_miss and (button_width(miss_label:match('^(.-)##')) + sp) or 0
  local function miss_button()
    local tip = settings.hide_missing and 'Hidden: projects whose file can\'t be found. Click to show them.'
      or 'Hide projects whose file can\'t be found'
    if toggle_button(miss_label, settings.hide_missing, tip) then
      settings.hide_missing = not settings.hide_missing
      save_settings()
    end
  end
  local function sort_buttons()
    local s = segmented('sort', sorts, settings.sort)
    if s ~= settings.sort then settings.sort = s; save_settings() end
  end
  if title_w + miss_w + sort_w + search_w + sp * 3 <= w then
    ImGui.PushFont(ctx, font_bold, fs(FS.body))
    ImGui.Text(ctx, section)
    ImGui.PopFont(ctx)
    ImGui.SameLine(ctx, ImGui.GetCursorStartPos(ctx) + w - search_w - (sort_w > 0 and (sort_w + sp) or 0) - miss_w)
    if show_miss then miss_button(); ImGui.SameLine(ctx) end
    if sort_w > 0 then sort_buttons(); ImGui.SameLine(ctx) end
    draw_search(search_w)
  else
    if cur_folder and compact then -- no heading here, so say which folder this is
      ImGui.PushFont(ctx, font_bold, fs(FS.body))
      ImGui.Text(ctx, fit_text(cur_folder.name, w))
      ImGui.PopFont(ctx)
    end
    draw_search(w)
    if sort_w > 0 then sort_buttons() end
    if show_miss then
      if sort_w > 0 then
        if sort_w + miss_w + sp <= w then ImGui.SameLine(ctx) end
      end
      miss_button()
    end
  end
  if settings.sort == 'saved' and view() ~= 'templates' then
    for _, e in ipairs(state.list) do want_info(e.path) end
  end

  local used = ImGui.GetCursorPosY(ctx) - y0
  local rest = h - used
  if compact then
    local has_sel = #state.list > 0
    local insp_h = has_sel and math.min(math.max(180, rest * 0.45), 330) or 0
    draw_list(0, rest - (has_sel and (insp_h + spy) or 0))
    if has_sel then draw_inspector(0, insp_h, true) end
  else
    local iw = math.max(220, math.min(settings.inspector_w, w * 0.42))
    draw_list(w - iw - sp * 2, rest)
    ImGui.SameLine(ctx, 0, sp * 2)
    draw_inspector(iw, rest, false)
  end
end

local function draw_new_page(w, h)
  local f = state.new
  if not f then state.page = 'browse' return end
  local fw = math.min(w, 540)
  local pad = math.max(0, (w - fw) / 2)
  if not ImGui.BeginChild(ctx, '##newpage', w, h) then return end
  ImGui.Indent(ctx, pad)
  ImGui.Dummy(ctx, 0, state.compact and 0 or 10)
  if link_button('←  Back to dashboard') then state.page = 'browse' end
  ImGui.Dummy(ctx, 0, 4)
  eyebrow('New project')
  ImGui.PushFont(ctx, font_bold, fs(state.compact and FS.head or FS.display))
  ImGui.PushTextWrapPos(ctx, ImGui.GetCursorPosX(ctx) + fw)
  ImGui.Text(ctx, 'Make room for an idea.')
  ImGui.PopTextWrapPos(ctx)
  ImGui.PopFont(ctx)
  ImGui.Dummy(ctx, 0, 8)

  local function label(text)
    ImGui.PushFont(ctx, nil, fs(FS.small))
    ImGui.TextColored(ctx, dim_text(0.6), text)
    ImGui.PopFont(ctx)
  end
  local _

  label('Name')
  if f.focus then ImGui.SetKeyboardFocusHere(ctx); f.focus = false end
  ImGui.SetNextItemWidth(ctx, fw)
  _, f.name = ImGui.InputTextWithHint(ctx, '##name', 'Untitled project', f.name)
  local submit = ImGui.IsItemDeactivated(ctx) and
    (ImGui.IsKeyPressed(ctx, ImGui.Key_Enter) or ImGui.IsKeyPressed(ctx, ImGui.Key_KeypadEnter))

  label('Starting point')
  ImGui.SetNextItemWidth(ctx, fw)
  local cur_label = f.template and stem(f.template) or 'Blank (REAPER\'s default new project)'
  if ImGui.BeginCombo(ctx, '##template', cur_label, ImGui.ComboFlags_HeightLarge) then
    if ImGui.Selectable(ctx, 'Blank (REAPER\'s default new project)', f.template == nil) then f.template = nil end
    for _, e in ipairs(state.templates or {}) do
      local text = e.sub and (e.name .. '   (' .. e.sub .. ')') or e.name
      if ImGui.Selectable(ctx, text .. '##' .. e.path, f.template == e.path) then
        f.template = e.path
        want_info(e.path, true)
      end
    end
    if state.templates and #state.templates == 0 then
      ImGui.TextColored(ctx, dim_text(0.45), 'No templates in ' .. (state.template_root or 'ProjectTemplates'))
    end
    ImGui.EndCombo(ctx)
  end
  -- take the template's tempo and meter once it has been read
  if f.template and f.tempo_from ~= f.template then
    local t = info[f.template]
    want_info(f.template)
    if t and not t.bad then
      f.bpm = t.bpm or f.bpm
      f.num, f.den = t.num or f.num, t.den or f.den
      f.tempo_from = f.template
    end
  end

  local stack = fw < 360
  local half = stack and fw or (fw - 12) / 2
  ImGui.BeginGroup(ctx)
  label('Tempo (BPM)')
  ImGui.SetNextItemWidth(ctx, half)
  local rv, bpm = ImGui.InputDouble(ctx, '##bpm', f.bpm, 1, 10, '%.2f')
  if rv then f.bpm = math.max(1, math.min(960, bpm)) end
  ImGui.EndGroup(ctx)
  if not stack then ImGui.SameLine(ctx, 0, 12) end
  ImGui.BeginGroup(ctx)
  label('Time signature')
  ImGui.SetNextItemWidth(ctx, half)
  if ImGui.BeginCombo(ctx, '##meter', f.num .. '/' .. f.den) then
    local found = false
    for _, m in ipairs(METERS) do
      local on = m[1] == f.num and m[2] == f.den
      found = found or on
      if ImGui.Selectable(ctx, m[1] .. '/' .. m[2], on) then f.num, f.den = m[1], m[2] end
    end
    if not found then ImGui.Selectable(ctx, f.num .. '/' .. f.den, true) end
    ImGui.EndCombo(ctx)
  end
  ImGui.EndGroup(ctx)

  label('Project folder')
  local bb = 'Browse…'
  ImGui.SetNextItemWidth(ctx, fw - button_width(bb) - 8)
  _, f.folder = ImGui.InputText(ctx, '##folder', f.folder)
  ImGui.SameLine(ctx, 0, 8)
  if ImGui.Button(ctx, bb) then state.want_browse_folder = true end

  local name = safe_name(f.name)
  if name ~= '' then
    ImGui.PushFont(ctx, nil, fs(FS.tiny))
    ImGui.PushTextWrapPos(ctx, ImGui.GetCursorPosX(ctx) + fw)
    ImGui.TextColored(ctx, dim_text(0.4), 'Saves as ' .. trim(f.folder) .. SEP .. name .. SEP .. name .. '.rpp')
    ImGui.PopTextWrapPos(ctx)
    ImGui.PopFont(ctx)
  end

  local rv2, nt = ImGui.Checkbox(ctx, 'Open in a new project tab', f.new_tab)
  if rv2 then f.new_tab = nt end

  ImGui.Dummy(ctx, 0, 4)
  if primary_button('Create project  →', fw, ImGui.GetFrameHeight(ctx) + 6) or submit then
    state.want_create = true
  end
  if f.error then
    ImGui.PushTextWrapPos(ctx, ImGui.GetCursorPosX(ctx) + fw)
    ImGui.TextColored(ctx, THEME.error, f.error)
    ImGui.PopTextWrapPos(ctx)
  elseif not f.new_tab and r.IsProjectDirty(0) ~= 0 then
    ImGui.PushFont(ctx, nil, fs(FS.small))
    ImGui.PushTextWrapPos(ctx, ImGui.GetCursorPosX(ctx) + fw)
    ImGui.TextColored(ctx, dim_text(0.45), 'The current project has unsaved changes: REAPER will ask whether to save them first.')
    ImGui.PopTextWrapPos(ctx)
    ImGui.PopFont(ctx)
  end
  ImGui.Unindent(ctx, pad)
  ImGui.EndChild(ctx)
end

local function draw_footer()
  local start_x = ImGui.GetCursorPosX(ctx)
  local avail = ImGui.GetContentRegionAvail(ctx)
  local text, col
  if state.toast and r.time_precise() - state.toast_t < 4 then
    text, col = state.toast, settings.col_accent
  else
    col = dim_text(0.4)
    local n_open = 0
    for _ in pairs(state.open_projects) do n_open = n_open + 1 end
    text = plural(#state.list, view() == 'templates' and 'template' or 'project')
    if n_open > 0 then text = text .. ' · ' .. n_open .. ' open in tabs' end
    if not state.compact then text = text .. '   |   Double-click or Enter: open   |   Right-click: more' end
  end
  ImGui.PushFont(ctx, nil, fs(FS.small))
  local credit_pre, credit_name = 'Created by ', 'Hasy Miller'
  local cw = ImGui.CalcTextSize(ctx, credit_pre) + ImGui.CalcTextSize(ctx, credit_name)
  local show_credit = avail - cw > 200
  ImGui.AlignTextToFramePadding(ctx)
  local cx, cy = ImGui.GetCursorScreenPos(ctx)
  ImGui.PushClipRect(ctx, cx, cy, cx + avail - (show_credit and cw + 16 or 0), cy + ImGui.GetFrameHeight(ctx), true)
  ImGui.TextColored(ctx, col, text)
  ImGui.PopClipRect(ctx)
  if show_credit then
    ImGui.SameLine(ctx, start_x + avail - cw)
    ImGui.TextDisabled(ctx, credit_pre)
    ImGui.SameLine(ctx, 0, 0)
    ImGui.TextColored(ctx, settings.col_accent, credit_name)
  end
  ImGui.PopFont(ctx)
end

local function draw_settings_modal()
  if state.open_settings then
    state.open_settings = false
    ImGui.OpenPopup(ctx, 'Settings')
  end
  if not ImGui.BeginPopupModal(ctx, 'Settings', true, ImGui.WindowFlags_AlwaysAutoResize) then return end
  local s = settings
  local _, rv

  ImGui.SeparatorText(ctx, 'Opening projects')
  _, s.close_after_open = ImGui.Checkbox(ctx, 'Close the dashboard after opening a project', s.close_after_open)
  _, s.new_tab = ImGui.Checkbox(ctx, 'Open projects in a new tab', s.new_tab)

  ImGui.SeparatorText(ctx, 'Look')
  ImGui.SetNextItemWidth(ctx, 200); _, s.font_size = ImGui.SliderInt(ctx, 'Font size', s.font_size, 11, 22)
  local cflags = ImGui.ColorEditFlags_NoInputs
  local color_rows = {
    { 'col_accent', 'Accent' }, { 'col_bg', 'Background' }, { 'col_panel', 'Panels' },
    { 'col_frame', 'Buttons / fields' }, { 'col_text', 'Text' },
  }
  for i, c in ipairs(color_rows) do
    if i % 2 == 0 then ImGui.SameLine(ctx, 190) end
    _, s[c[1]] = ImGui.ColorEdit4(ctx, c[2], s[c[1]], cflags)
  end
  if ImGui.Button(ctx, 'Reset colors') then
    for k, v in pairs(DEFAULT_COLORS) do s[k] = v end
  end

  ImGui.SeparatorText(ctx, 'List')
  local n_hidden = 0
  for _ in pairs(lib.hidden) do n_hidden = n_hidden + 1 end
  if n_hidden == 0 then ImGui.BeginDisabled(ctx) end
  if ImGui.Button(ctx, ('Show removed projects again (%d)'):format(n_hidden)) then
    lib.hidden = {}
    save_lib()
  end
  if n_hidden == 0 then ImGui.EndDisabled(ctx) end
  ImGui.SameLine(ctx)
  rv = ImGui.Button(ctx, 'Re-read all projects')
  if rv then
    for path in pairs(info) do checked[path] = nil end
    cache = {}
    cache_dirty = true
    state.templates_t = -1e9
    for path in pairs(entries) do want_info(path, true) end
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

-- True when the last text box was just left by pressing Enter. Used instead of
-- InputTextFlags_EnterReturnsTrue, which only hands back the typed text on Enter
-- (so clicking the button next to the box would read the old text).
local function enter_pressed_on_last_item()
  return ImGui.IsItemDeactivated(ctx)
    and (ImGui.IsKeyPressed(ctx, ImGui.Key_Enter) or ImGui.IsKeyPressed(ctx, ImGui.Key_KeypadEnter))
end

-- Name box for a new folder or a rename.
local function draw_folder_modal()
  local fe = state.folder_edit
  if not fe then return end
  local label = (fe.id and 'Rename folder' or 'New folder') .. '###folderpopup'
  if state.open_folder_popup then
    state.open_folder_popup = false
    state.folder_focus = true
    ImGui.OpenPopup(ctx, label)
  end
  if not ImGui.BeginPopupModal(ctx, label, true, ImGui.WindowFlags_AlwaysAutoResize) then
    if not ImGui.IsPopupOpen(ctx, label) then state.folder_edit = nil end
    return
  end
  if fe.assign then
    ImGui.TextColored(ctx, dim_text(0.6), 'Puts ' .. stem(fe.assign) .. ' in the new folder.')
  end
  if state.folder_focus then ImGui.SetKeyboardFocusHere(ctx); state.folder_focus = false end
  ImGui.SetNextItemWidth(ctx, 300)
  local _; _, fe.name = ImGui.InputTextWithHint(ctx, '##foldername', 'Folder name', fe.name)
  local entered = enter_pressed_on_last_item()
  ImGui.PushFont(ctx, nil, fs(FS.small))
  ImGui.TextColored(ctx, dim_text(0.4), 'Folders only exist in the dashboard. Nothing moves on disk.')
  ImGui.PopFont(ctx)
  local name = trim(fe.name or '')
  local ok_label = fe.id and 'Rename' or 'Create'
  ImGui.Dummy(ctx, 0, 2)
  ImGui.SetCursorPosX(ctx, ImGui.GetWindowWidth(ctx) - button_width('Cancel') - button_width(ok_label) - 24)
  local close = false
  if ImGui.Button(ctx, 'Cancel') or ImGui.IsKeyPressed(ctx, ImGui.Key_Escape) then close = true end
  ImGui.SameLine(ctx)
  if name == '' then ImGui.BeginDisabled(ctx) end
  local confirm = primary_button(ok_label) or (entered and name ~= '')
  if name == '' then ImGui.EndDisabled(ctx) end
  if confirm then
    local f = find_folder(fe.id)
    if f then
      f.name = name
      save_lib()
    else
      f = create_folder(name, fe.assign)
      if not fe.assign then set_view('folder:' .. f.id) end
    end
    close = true
  end
  if close then
    state.folder_edit = nil
    ImGui.CloseCurrentPopup(ctx)
  end
  ImGui.EndPopup(ctx)
end

-- Name box for renaming a project (the name shown here; the file keeps its name).
local function draw_rename_modal()
  local rn = state.rename
  if not rn then return end
  local label = 'Rename project###renamepopup'
  if state.open_rename_popup then
    state.open_rename_popup = false
    state.rename_focus = true
    ImGui.OpenPopup(ctx, label)
  end
  if not ImGui.BeginPopupModal(ctx, label, true, ImGui.WindowFlags_AlwaysAutoResize) then
    if not ImGui.IsPopupOpen(ctx, label) then state.rename = nil end
    return
  end
  if state.rename_focus then ImGui.SetKeyboardFocusHere(ctx); state.rename_focus = false end
  ImGui.SetNextItemWidth(ctx, 320)
  local _; _, rn.name = ImGui.InputTextWithHint(ctx, '##projname', rn.e.file_name, rn.name)
  local entered = enter_pressed_on_last_item()
  ImGui.PushFont(ctx, nil, fs(FS.small))
  ImGui.TextColored(ctx, dim_text(0.45), 'File: ' .. basename(rn.e.path))
  ImGui.TextColored(ctx, dim_text(0.4), 'Only the name shown in the dashboard changes. The file on disk keeps its name.\nLeave it empty to use the file name again.')
  ImGui.PopFont(ctx)
  ImGui.Dummy(ctx, 0, 2)
  ImGui.SetCursorPosX(ctx, ImGui.GetWindowWidth(ctx) - button_width('Cancel') - button_width('Rename') - 24)
  local close = false
  if ImGui.Button(ctx, 'Cancel') or ImGui.IsKeyPressed(ctx, ImGui.Key_Escape) then close = true end
  ImGui.SameLine(ctx)
  if primary_button('Rename') or entered then
    rename_project(rn.e, rn.name)
    close = true
  end
  if close then
    state.rename = nil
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
  local ctrl = ImGui.IsKeyDown(ctx, ImGui.Mod_Ctrl)
  if ctrl and ImGui.IsKeyPressed(ctx, ImGui.Key_N) then new_form(nil) return end
  if ctrl and ImGui.IsKeyPressed(ctx, ImGui.Key_O) then state.want_open_file = true return end

  if state.page == 'new' then
    if ImGui.IsKeyPressed(ctx, ImGui.Key_Escape) then state.page = 'browse' end
    return
  end
  if ctrl and ImGui.IsKeyPressed(ctx, ImGui.Key_F) then state.focus_search = true end
  if ImGui.IsKeyPressed(ctx, ImGui.Key_F2) and not ImGui.IsAnyItemActive(ctx) then ask_rename((selected_entry())) end
  local typing = ImGui.IsAnyItemActive(ctx) and not state.search_active
  if typing then return end

  local n = #state.list
  local _, i = selected_entry()
  local function move(d)
    if n == 0 then return end
    select_index(math.max(1, math.min(n, (i or 0) + d)))
  end
  if ImGui.IsKeyPressed(ctx, ImGui.Key_DownArrow) then move(1) end
  if ImGui.IsKeyPressed(ctx, ImGui.Key_UpArrow) then move(-1) end
  if ImGui.IsKeyPressed(ctx, ImGui.Key_PageDown) then move(8) end
  if ImGui.IsKeyPressed(ctx, ImGui.Key_PageUp) then move(-8) end
  if ImGui.IsKeyPressed(ctx, ImGui.Key_Enter) or ImGui.IsKeyPressed(ctx, ImGui.Key_KeypadEnter) then
    activate(state.list[i or 0])
  end
  if ImGui.IsKeyPressed(ctx, ImGui.Key_Escape) and state.query ~= '' then state.query = '' end
  if not state.search_active and ImGui.IsKeyPressed(ctx, ImGui.Key_Tab) then
    local order = { 'recent', 'pinned', 'templates' }
    for _, f in ipairs(lib.folders) do order[#order + 1] = 'folder:' .. f.id end
    local cur = 1
    for k, v in ipairs(order) do if v == view() then cur = k end end
    local step = ImGui.IsKeyDown(ctx, ImGui.Mod_Shift) and -1 or 1
    set_view(order[(cur - 1 + step) % #order + 1])
  end
end

------------------------------------------------------------------------
-- Main window
------------------------------------------------------------------------
local WINDOW_FLAGS = ImGui.WindowFlags_NoScrollbar | ImGui.WindowFlags_NoScrollWithMouse | ImGui.WindowFlags_NoCollapse

local function draw_main()
  ImGui.SetNextWindowSize(ctx, 1000, 680, ImGui.Cond_FirstUseEver)
  ImGui.SetNextWindowSizeConstraints(ctx, 300, 360, 1e5, 1e5)
  local visible, open = ImGui.Begin(ctx, 'Hasy Miller ' .. SCRIPT_NAME .. '###hasy_project_dashboard', true, WINDOW_FLAGS)
  if not open then state.open = false end
  if visible then
    local popup_was_open = any_popup_open()
    if state.view_set then set_view(state.view_set); state.view_set = nil end
    local win_w, avail_h = ImGui.GetContentRegionAvail(ctx)
    state.compact = win_w < COMPACT_W
    local footer_h = ImGui.GetFrameHeightWithSpacing(ctx)
    local sp = ImGui.GetStyleVar(ctx, ImGui.StyleVar_ItemSpacing)
    local body_h = avail_h - footer_h

    if state.compact then
      draw_compact_top(win_w)
      local _, rest = ImGui.GetContentRegionAvail(ctx)
      body_h = rest - footer_h
      if state.page == 'new' then draw_new_page(win_w, body_h) else draw_browse(win_w, body_h) end
    else
      local max_sw = math.max(150, math.min(420, win_w * 0.45))
      local sw = math.floor(math.max(150, math.min(max_sw, settings.sidebar_w)))
      draw_sidebar(sw, body_h)
      -- drag the gap to resize the left panel; double-click resets it
      ImGui.SameLine(ctx, 0, 0)
      ImGui.InvisibleButton(ctx, '##sidebar_split', sp * 2, body_h)
      local split_hot = ImGui.IsItemHovered(ctx) or ImGui.IsItemActive(ctx)
      if split_hot then ImGui.SetMouseCursor(ctx, ImGui.MouseCursor_ResizeEW) end
      if ImGui.IsItemActive(ctx) then
        local dx = ImGui.GetMouseDragDelta(ctx, ImGui.MouseButton_Left, 0)
        if dx ~= 0 then
          settings.sidebar_w = math.max(150, math.min(max_sw, sw + dx))
          ImGui.ResetMouseDragDelta(ctx, ImGui.MouseButton_Left)
        end
      end
      if ImGui.IsItemDeactivated(ctx) then save_settings() end
      if ImGui.IsItemHovered(ctx) and ImGui.IsMouseDoubleClicked(ctx, ImGui.MouseButton_Left) then
        settings.sidebar_w = DEFAULT_SETTINGS.sidebar_w
        save_settings()
      end
      if split_hot then
        local x1, y1 = ImGui.GetItemRectMin(ctx)
        local x2, y2 = ImGui.GetItemRectMax(ctx)
        local mx = math.floor((x1 + x2) / 2)
        ImGui.DrawList_AddLine(ImGui.GetWindowDrawList(ctx), mx, y1 + 8, mx, y2 - 8, with_alpha(settings.col_accent, 0.7), 2)
      end
      ImGui.SameLine(ctx, 0, 0)
      local cw = win_w - sw - sp * 2
      ImGui.PushStyleVar(ctx, ImGui.StyleVar_WindowPadding, 8, 4)
      if ImGui.BeginChild(ctx, '##content', cw, body_h, ImGui.ChildFlags_AlwaysUseWindowPadding,
          ImGui.WindowFlags_NoScrollbar | ImGui.WindowFlags_NoScrollWithMouse) then
        local iw, ih = ImGui.GetContentRegionAvail(ctx)
        if state.page == 'new' then draw_new_page(iw, ih) else draw_browse(iw, ih) end
        ImGui.EndChild(ctx) -- ReaImGui: only when BeginChild returned true
      end
      ImGui.PopStyleVar(ctx)
    end
    draw_footer()
    draw_settings_modal()
    draw_folder_modal()
    draw_rename_modal()
    handle_keys(popup_was_open)
    ImGui.End(ctx) -- ReaImGui: End only when Begin returned true (a hidden docker returns false)
  end
end

local function frame()
  local now = r.time_precise()
  image_loads = 0
  refresh(now)
  if not state.open_t or now - state.open_t > 0.5 then
    state.open_t = now
    refresh_open_projects()
  end

  -- Things that open native dialogs or change projects run outside the ImGui frame.
  if state.want_open_file then state.want_open_file = false; open_file_dialog() end
  if state.want_browse_folder then state.want_browse_folder = false; browse_folder() end
  if state.want_create then state.want_create = false; create_project() end
  if state.pending then
    local p = state.pending
    state.pending = nil
    p.fn(table.unpack(p.args, 1, p.args.n))
  end

  ImGui.PushFont(ctx, nil, settings.font_size)
  local n_colors, n_vars = push_theme()
  draw_main()
  ImGui.PopStyleVar(ctx, n_vars)
  ImGui.PopStyleColor(ctx, n_colors)
  ImGui.PopFont(ctx)

  step_work(0.006)
  if cache_dirty and (not state.cache_t or now - state.cache_t > 5) then
    state.cache_t = now
    cache_dirty = false
    write_table(CACHE_FILE, cache)
  end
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
  local t = os.time()
  for k in pairs(state.open_projects) do lib.used[k] = t end
  save_lib()
  save_settings()
  if cache_dirty then write_table(CACHE_FILE, cache) end
  if r.set_action_options then r.set_action_options(8) end
end

-- Running the action again while it's open closes it (toggle).
if r.set_action_options then r.set_action_options(1 | 4) end
r.atexit(on_exit)
r.defer(loop)
