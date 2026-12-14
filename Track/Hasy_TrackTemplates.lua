-- @description Track Templates - search your track templates and add them to the project or to a track
-- @author Hasy Miller
-- @version 0.1.9
-- @changelog
--   Errors are now also saved to error.log in the script's data folder, like Sample Browser and Project Dashboard.
-- @link GitHub https://github.com/liineindustries/reaper-scripts-hasy
-- @about
--   A small, searchable list of your track templates.
--   Double-click a template to insert it below the selected track,
--   or Opt/Alt + double-click to apply it to the selected tracks
--   (their FX, routing and settings are replaced, their items are kept).
--   You can also drag a template onto a track to apply it there.
--   Organize templates in folders (real subfolders of TrackTemplates, so
--   REAPER's own track template menu shows them too).
--
--   Requires ReaImGui 0.10+.

local r = reaper
local SCRIPT_NAME = 'Track Templates'
local VERSION = '0.1.9'

if not r.ImGui_GetBuiltinPath then
  r.MB('Track Templates needs ReaImGui 0.10 or newer.\nInstall it with ReaPack (ReaTeam Extensions).', SCRIPT_NAME, 0)
  return
end
package.path = r.ImGui_GetBuiltinPath() .. '/?.lua'
local ImGui = require 'imgui' '0.10'

local OS = r.GetOS()
local IS_MAC = OS:find('OSX') ~= nil or OS:find('macOS') ~= nil
local IS_WIN = OS:find('Win') ~= nil
local FILE_MANAGER = IS_MAC and 'Finder' or (IS_WIN and 'Explorer' or 'file manager')

local TEMPLATE_DIR = r.GetResourcePath() .. '/TrackTemplates'

------------------------------------------------------------------------
-- Colors
------------------------------------------------------------------------
local COL = {} -- filled in from the settings (and THEME) every frame

------------------------------------------------------------------------
-- Settings
------------------------------------------------------------------------
local DATA_DIR = r.GetResourcePath() .. '/Data/hasy_TrackTemplates'
local SETTINGS_FILE = DATA_DIR .. '/settings.lua'
r.RecursiveCreateDirectory(DATA_DIR, 0)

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
  local keys = {}
  for k in pairs(v) do keys[#keys + 1] = k end
  table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
  local out = { '{\n' }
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

local DEFAULT_COLORS = {
  col_accent = 0x00B8EBFF,
  col_bg     = 0x101112FF,
  col_panel  = 0x232428FF,
  col_frame  = 0x2E2F34FF,
  col_text   = 0xE6E6E6FF,
}

local DEFAULT_SETTINGS = {
  font_size = 14,
  close_after = true,  -- close the window after inserting or applying (unless docked)
  show_folders = true, -- group the list by subfolder
  keep_name = false,   -- keep the track's own name when applying a template
  collapsed = {},      -- [folder path] = true for folders that are folded up
}
for k, v in pairs(DEFAULT_COLORS) do DEFAULT_SETTINGS[k] = v end

local settings = read_table(SETTINGS_FILE) or {}
for k, v in pairs(DEFAULT_SETTINGS) do
  if settings[k] == nil then settings[k] = v end
end
local function save_settings() write_table(SETTINGS_FILE, settings) end

local function sync_colors()
  COL.accent, COL.bg, COL.panel = settings.col_accent, settings.col_bg, settings.col_panel
  COL.frame, COL.text = settings.col_frame, settings.col_text
  COL.error = 0xE0705AFF -- same as THEME.error
end
sync_colors()

local function with_alpha(c, a)
  return (c & 0xFFFFFF00) | math.floor(a * 255 + 0.5)
end

local function lighten(c, amt)
  local function ch(v) return math.min(255, math.floor(v + (255 - v) * amt + 0.5)) end
  local rr, gg, bb, aa = (c >> 24) & 0xFF, (c >> 16) & 0xFF, (c >> 8) & 0xFF, c & 0xFF
  return (ch(rr) << 24) | (ch(gg) << 16) | (ch(bb) << 8) | aa
end

local function dim_text(a) return with_alpha(COL.text, a) end

------------------------------------------------------------------------
-- State
------------------------------------------------------------------------
local state = {
  open = true,
  search = '',
  templates = {}, -- { name, folder, path, key }
  folders = {},   -- { rel, name, depth, count, total }, in display order
  list = {},      -- filtered templates, in display order (what the arrows move through)
  rows = {},      -- what the list draws: folder headings and templates
  sel = 1,
  focus_search = true,
  scroll_to_sel = false,
  open_settings = false,
  -- The name popup: mode is 'rename', 'rename_folder' or 'new_folder'.
  name_mode = nil, name_target = nil, name_move = nil, name_buf = '', name_err = nil,
  open_name = false, name_focus = false,
  delete_t = nil, open_delete = false, -- { name, path, is_dir, rel, total }
  drag = nil,     -- template being dragged out onto a track
  drop_folder = nil, -- folder under the mouse while dragging inside the list
  win_rect = nil, -- this window, in ImGui coordinates
  toast = nil, toast_t = 0, toast_err = false,
}

local function toast(msg, is_err)
  state.toast, state.toast_t, state.toast_err = msg, r.time_precise(), is_err or false
end

local function plural(n, word) return n .. ' ' .. word .. (n == 1 and '' or 's') end

------------------------------------------------------------------------
-- Scanning
------------------------------------------------------------------------
local function folder_label(rel) return (rel:gsub('/', ' / ')) end
local function folder_path(rel) return rel == '' and TEMPLATE_DIR or (TEMPLATE_DIR .. '/' .. rel) end
local function parent_rel(rel) return rel:match('^(.*)/[^/]*$') or '' end
local function depth_of(rel) return rel == '' and 0 or select(2, rel:gsub('/', '')) + 1 end

-- Folder paths sort part by part, so a folder is always followed by its subfolders.
local function rel_less(a, b)
  local sa, sb = {}, {}
  for x in a:gmatch('[^/]+') do sa[#sa + 1] = x:lower() end
  for x in b:gmatch('[^/]+') do sb[#sb + 1] = x:lower() end
  for i = 1, math.min(#sa, #sb) do
    if sa[i] ~= sb[i] then return sa[i] < sb[i] end
  end
  return #sa < #sb
end

local function scan_dir(dir, rel, out, folders)
  local i = 0
  while true do
    local f = r.EnumerateFiles(dir, i)
    if not f then break end
    local name = f:match('^(.+)%.[Rr][Tt][Rr][Aa][Cc][Kk][Tt][Ee][Mm][Pp][Ll][Aa][Tt][Ee]$')
    if name then
      out[#out + 1] = { name = name, folder = rel, depth = depth_of(rel), path = dir .. '/' .. f,
        key = (folder_label(rel) .. ' ' .. name):lower() }
    end
    i = i + 1
  end
  i = 0
  while true do
    local d = r.EnumerateSubdirectories(dir, i)
    if not d then break end
    if d:sub(1, 1) ~= '.' then
      local sub = rel == '' and d or (rel .. '/' .. d)
      folders[#folders + 1] = { rel = sub, name = d, depth = depth_of(sub) - 1, count = 0, total = 0 }
      scan_dir(dir .. '/' .. d, sub, out, folders)
    end
    i = i + 1
  end
end

-- Is this folder hidden because it or a folder above it is folded up?
local function is_folded(rel)
  while rel ~= '' do
    if settings.collapsed[rel] then return true end
    rel = parent_rel(rel)
  end
  return false
end

-- Builds the rows to draw. keep_sel keeps the selected template selected.
local function apply_filter(keep_sel)
  local cur = keep_sel and state.list[state.sel]
  local words = {}
  for w in state.search:lower():gmatch('%S+') do words[#words + 1] = w end
  local matched = {}
  for _, t in ipairs(state.templates) do
    local ok = true
    for _, w in ipairs(words) do
      if not t.key:find(w, 1, true) then ok = false break end
    end
    if ok then matched[#matched + 1] = t end
  end

  local rows, list = {}, {}
  local function add(t, indent)
    list[#list + 1] = t
    rows[#rows + 1] = { t = t, idx = #list, indent = indent }
  end
  if not settings.show_folders then
    table.sort(matched, function(a, b) return a.name:lower() < b.name:lower() end)
    for _, t in ipairs(matched) do add(t, 0) end
  else
    local searching = #words > 0
    local by_folder = {}
    for _, t in ipairs(matched) do
      local g = by_folder[t.folder]
      if not g then g = {}; by_folder[t.folder] = g end
      g[#g + 1] = t
    end
    for _, t in ipairs(by_folder[''] or {}) do add(t, 0) end
    for _, f in ipairs(state.folders) do
      local items = by_folder[f.rel] or {}
      if searching then
        -- While searching: only folders with matches, shown flat and open.
        if #items > 0 then
          rows[#rows + 1] = { folder = f, count = #items, flat = true }
          for _, t in ipairs(items) do add(t, 1) end
        end
      elseif not is_folded(parent_rel(f.rel)) then
        rows[#rows + 1] = { folder = f, count = f.total }
        if not settings.collapsed[f.rel] then
          for _, t in ipairs(items) do add(t, f.depth + 1) end
        end
      end
    end
  end
  state.rows, state.list = rows, list
  if cur then
    for i, t in ipairs(list) do
      if t.path == cur.path then state.sel = i return end
    end
  end
  state.sel = math.max(1, math.min(state.sel, #list))
end

local function rescan()
  r.EnumerateFiles(TEMPLATE_DIR, -1) -- clear REAPER's directory cache
  r.EnumerateSubdirectories(TEMPLATE_DIR, -1)
  local out, folders = {}, {}
  scan_dir(TEMPLATE_DIR, '', out, folders)
  table.sort(out, function(a, b)
    if a.folder ~= b.folder then return rel_less(a.folder, b.folder) end
    return a.name:lower() < b.name:lower()
  end)
  table.sort(folders, function(a, b) return rel_less(a.rel, b.rel) end)
  local by_rel = {}
  for _, f in ipairs(folders) do by_rel[f.rel] = f end
  for _, t in ipairs(out) do
    if by_rel[t.folder] then by_rel[t.folder].count = by_rel[t.folder].count + 1 end
    local rel = t.folder
    while rel ~= '' do
      if by_rel[rel] then by_rel[rel].total = by_rel[rel].total + 1 end
      rel = parent_rel(rel)
    end
  end
  state.templates, state.folders = out, folders
  apply_filter(true)
end

------------------------------------------------------------------------
-- Chunk helpers (for "apply to selected tracks")
------------------------------------------------------------------------
local function read_file(path)
  local f = io.open(path, 'rb')
  if not f then return nil end
  local s = f:read('a')
  f:close()
  return s
end

local function split_lines(s)
  local lines = {}
  for line in (s .. '\n'):gmatch('(.-)\r?\n') do lines[#lines + 1] = line end
  return lines
end

-- Returns the lines of the first top-level <TRACK block in a template.
local function first_track_lines(text)
  local out, depth, inside = {}, 0, false
  for _, line in ipairs(split_lines(text)) do
    local t = line:match('^%s*(.-)%s*$')
    if not inside then
      if depth == 0 and t:match('^<TRACK') then inside = true end
    end
    if inside then out[#out + 1] = line end
    if t:sub(1, 1) == '<' then depth = depth + 1
    elseif t == '>' then
      depth = depth - 1
      if inside and depth == 0 then return out end
    end
  end
  return nil
end

-- Splits a track's lines into: header line, body lines (without child
-- blocks we handle separately) and the <ITEM blocks, which are returned apart.
local function separate_items(lines)
  local body, items, depth, cur = {}, {}, 0, nil
  for i = 2, #lines - 1 do -- skip "<TRACK" and the closing ">"
    local line = lines[i]
    local t = line:match('^%s*(.-)%s*$')
    if not cur and depth == 0 and t:match('^<ITEM') then cur = {} end
    if cur then cur[#cur + 1] = line else body[#body + 1] = line end
    if t:sub(1, 1) == '<' then depth = depth + 1
    elseif t == '>' then
      depth = depth - 1
      if cur and depth == 0 then items[#items + 1] = table.concat(cur, '\n'); cur = nil end
    end
  end
  return lines[1], body, items
end

local KEEP_FROM_TARGET = { TRACKID = true, ISBUS = true, AUXRECV = true }

local function keep_line(key)
  return KEEP_FROM_TARGET[key] or (key == 'NAME' and settings.keep_name)
end

-- Applies a template to `tracks` (default: the selected tracks).
local function apply_template(t, tracks)
  if not tracks then
    tracks = {}
    for i = 0, r.CountSelectedTracks(0) - 1 do tracks[#tracks + 1] = r.GetSelectedTrack(0, i) end
  end
  local text = read_file(t.path)
  local tpl = text and first_track_lines(text)
  if not tpl then toast('Could not read ' .. t.name, true) return end
  local _, tpl_body = separate_items(tpl)

  local n = #tracks
  if n == 0 then toast('Select a track first', true) return end

  r.Undo_BeginBlock()
  r.PreventUIRefresh(1)
  for _, tr in ipairs(tracks) do
    local ok, old = r.GetTrackStateChunk(tr, '', false)
    if ok then
      local header, old_body, items = separate_items(split_lines(old))
      local out = { header }
      -- Keep the target's identity, folder state and receives.
      for _, line in ipairs(old_body) do
        local key = line:match('^%s*(%S+)')
        if keep_line(key) then out[#out + 1] = line end
      end
      -- The template's settings and FX, minus the lines kept from the target.
      for _, line in ipairs(tpl_body) do
        local key = line:match('^%s*(%S+)')
        if key == 'FXID' then
          out[#out + 1] = line:match('^(%s*)') .. 'FXID ' .. r.genGuid('')
        elseif not keep_line(key) then
          out[#out + 1] = line
        end
      end
      for _, it in ipairs(items) do out[#out + 1] = it end
      out[#out + 1] = '>'
      r.SetTrackStateChunk(tr, table.concat(out, '\n'), false)
    end
  end
  r.PreventUIRefresh(-1)
  r.TrackList_AdjustWindows(false)
  r.UpdateArrange()
  r.Undo_EndBlock('Apply track template: ' .. t.name, -1)
  toast('Applied ' .. t.name .. ' to ' .. plural(n, 'track'))
end

local function insert_template(t)
  -- Opening a track template inserts its tracks below the selected track.
  r.Main_openProject(t.path)
  toast('Inserted ' .. t.name)
end

-- Inserts a template after the last track.
local function insert_template_at_end(t)
  local before = r.CountTracks(0)
  r.Undo_BeginBlock()
  r.PreventUIRefresh(1)
  r.Main_openProject(t.path)
  -- The new tracks come in selected; move them to the end if they landed elsewhere.
  local added = r.CountTracks(0) - before
  if added > 0 and r.CountSelectedTracks(0) == added and r.ReorderSelectedTracks then
    r.ReorderSelectedTracks(r.CountTracks(0), 0)
  end
  r.PreventUIRefresh(-1)
  r.TrackList_AdjustWindows(false)
  r.Undo_EndBlock('Insert track template: ' .. t.name, -1)
  toast('Inserted ' .. t.name .. ' at the end')
end

local function track_label(tr)
  local num = r.GetMediaTrackInfo_Value(tr, 'IP_TRACKNUMBER')
  if num == -1 then return 'Master' end
  local _, name = r.GetSetMediaTrackInfo_String(tr, 'P_NAME', '', false)
  return ('Track %d'):format(math.floor(num)) .. (name ~= '' and (': ' .. name) or '')
end

local function reveal(path)
  if IS_MAC then
    os.execute('open -R "' .. path:gsub('"', '\\"') .. '"')
  elseif IS_WIN then
    r.ExecProcess('explorer /select,"' .. path:gsub('/', '\\') .. '"', -2)
  else
    os.execute('xdg-open "' .. (path:match('^(.*)/') or path):gsub('"', '\\"') .. '" &')
  end
end

local function file_exists(path)
  local f = io.open(path, 'rb')
  if f then f:close() return true end
  return false
end

local function sh_quote(str) return "'" .. str:gsub("'", "'\\''") .. "'" end

-- Is there a file (or, with want_dir, a folder) called name in dir? Case is ignored,
-- because macOS and Windows treat "Drums" and "drums" as the same name.
local function dir_has(dir, name, want_dir)
  local enum = want_dir and r.EnumerateSubdirectories or r.EnumerateFiles
  enum(dir, -1)
  local lname, i = name:lower(), 0
  while true do
    local e = enum(dir, i)
    if not e then return false end
    if e:lower() == lname then return true end
    i = i + 1
  end
end

local function name_taken(dir, name) return dir_has(dir, name, true) or dir_has(dir, name, false) end

-- Moves a file or folder to the Trash / Recycle Bin. Never deletes it outright:
-- if that fails, it stays where it is.
local function move_to_trash(path, is_dir)
  if IS_MAC then
    local script = 'tell application "Finder" to delete (POSIX file "'
      .. path:gsub('\\', '\\\\'):gsub('"', '\\"') .. '")'
    os.execute('/usr/bin/osascript -e ' .. sh_quote(script) .. ' >/dev/null 2>&1')
  elseif IS_WIN then
    local win_path = path:gsub('/', '\\'):gsub("'", "''")
    r.ExecProcess('powershell -NoProfile -NonInteractive -Command "Add-Type -AssemblyName Microsoft.VisualBasic; '
      .. '[Microsoft.VisualBasic.FileIO.FileSystem]::' .. (is_dir and 'DeleteDirectory' or 'DeleteFile')
      .. "('" .. win_path .. "', 'OnlyErrorDialogs', 'SendToRecycleBin')\"", 15000)
  else
    os.execute('gio trash ' .. sh_quote(path) .. ' >/dev/null 2>&1')
  end
  if is_dir then
    local parent, name = path:match('^(.*)/([^/]+)$')
    return not dir_has(parent, name, true)
  end
  return not file_exists(path)
end

local BAD_NAME_CHARS = '[/\\:%*%?"<>|]'

-- Trims a typed name and checks it can be used as a file or folder name.
local function clean_name(name)
  name = name:match('^%s*(.-)%s*$')
  if name == '' then return nil, 'Enter a name.' end
  if name:find(BAD_NAME_CHARS) then return nil, 'A name can\'t contain / \\ : * ? " < > |' end
  if name:sub(1, 1) == '.' then return nil, 'A name can\'t start with a dot.' end
  return name
end

-- Renames a template file in its own folder. Returns the new path, or nil and a reason.
local function rename_template(t, new_name)
  local err
  new_name, err = clean_name(new_name)
  if not new_name then return nil, err end
  local dir, ext = t.path:match('^(.*)/[^/]*(%.[^.]+)$')
  local new_path = dir .. '/' .. new_name .. ext
  if new_path == t.path then return t.path end
  -- A case-only rename is the same file on macOS and Windows; anything else must be free.
  if new_path:lower() ~= t.path:lower() and file_exists(new_path) then
    return nil, 'There is already a template called "' .. new_name .. '" in this folder.'
  end
  local ok, rerr = os.rename(t.path, new_path)
  if not ok then return nil, 'Could not rename: ' .. tostring(rerr) end
  return new_path
end

local function where(rel) return rel == '' and 'the top level' or folder_label(rel) end

-- Moves a template into another folder ('' = the top level). Returns the new path, or nil and a reason.
local function move_template(t, rel)
  if t.folder == rel then return t.path end
  local file = t.path:match('([^/]+)$')
  local dest = folder_path(rel)
  if dir_has(dest, file, false) then
    return nil, 'There is already a template called "' .. t.name .. '" in ' .. where(rel) .. '.'
  end
  local ok, err = os.rename(t.path, dest .. '/' .. file)
  if not ok then return nil, 'Could not move: ' .. tostring(err) end
  return dest .. '/' .. file
end

-- Makes a new folder inside parent ('' = the top level). Returns its path, or nil and a reason.
local function create_folder(parent, name)
  local err
  name, err = clean_name(name)
  if not name then return nil, err end
  local dir = folder_path(parent)
  if name_taken(dir, name) then return nil, 'There is already something called "' .. name .. '" here.' end
  r.RecursiveCreateDirectory(dir .. '/' .. name, 0)
  if not dir_has(dir, name, true) then return nil, 'Could not create the folder.' end
  return parent == '' and name or (parent .. '/' .. name)
end

-- Folded-up state follows a folder when it is renamed or moved.
local function move_collapsed(old_rel, new_rel)
  local moved = {}
  for k in pairs(settings.collapsed) do
    if k == old_rel or k:sub(1, #old_rel + 1) == old_rel .. '/' then moved[#moved + 1] = k end
  end
  for _, k in ipairs(moved) do
    settings.collapsed[k] = nil
    if new_rel then settings.collapsed[new_rel .. k:sub(#old_rel + 1)] = true end
  end
end

-- Renames a folder. Returns its new path, or nil and a reason.
local function rename_folder(f, new_name)
  local err
  new_name, err = clean_name(new_name)
  if not new_name then return nil, err end
  local parent = parent_rel(f.rel)
  local new_rel = parent == '' and new_name or (parent .. '/' .. new_name)
  if new_rel == f.rel then return f.rel end
  if new_rel:lower() ~= f.rel:lower() and name_taken(folder_path(parent), new_name) then
    return nil, 'There is already something called "' .. new_name .. '" here.'
  end
  local ok, rerr = os.rename(folder_path(f.rel), folder_path(new_rel))
  if not ok then return nil, 'Could not rename: ' .. tostring(rerr) end
  move_collapsed(f.rel, new_rel)
  return new_rel
end

-- Unfolds a folder and every folder above it.
local function unfold(rel)
  while rel ~= '' do
    settings.collapsed[rel] = nil
    rel = parent_rel(rel)
  end
end

------------------------------------------------------------------------
-- UI
------------------------------------------------------------------------
local ctx = ImGui.CreateContext(SCRIPT_NAME)
local pending -- actions run outside the ImGui frame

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


-- Runs an action on a template; closes the window afterwards unless it is
-- docked, Shift is held or closing is turned off in the settings.
local function run(fn, t, keep_open)
  keep_open = keep_open or not settings.close_after
  pending = function()
    fn(t)
    if not keep_open then state.open = false end
  end
end

local function activate(t, mods, docked)
  local keep = docked or (mods & ImGui.Mod_Shift) ~= 0
  if (mods & ImGui.Mod_Alt) ~= 0 then
    run(apply_template, t, keep)
  else
    run(insert_template, t, keep)
  end
end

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

local function icon_button(id, draw, tip, size)
  size = size or ImGui.GetFrameHeight(ctx)
  local pressed = ImGui.InvisibleButton(ctx, id, size, size)
  local hovered, active = ImGui.IsItemHovered(ctx), ImGui.IsItemActive(ctx)
  local x1, y1 = ImGui.GetItemRectMin(ctx)
  local dl = ImGui.GetWindowDrawList(ctx)
  local bgc = active and with_alpha(COL.accent, 0.35) or (hovered and lighten(COL.frame, 0.08) or COL.frame)
  ImGui.DrawList_AddRectFilled(dl, x1, y1, x1 + size, y1 + size, bgc, 6)
  draw(dl, x1 + size / 2, y1 + size / 2, size * 0.62, hovered and COL.text or dim_text(0.75))
  if tip and hovered then ImGui.SetTooltip(ctx, tip) end
  return pressed
end

local function button_width(label)
  local fpx = ImGui.GetStyleVar(ctx, ImGui.StyleVar_FramePadding)
  return ImGui.CalcTextSize(ctx, label) + fpx * 2
end

local function draw_settings_modal()
  if state.open_settings then
    state.open_settings = false
    ImGui.OpenPopup(ctx, 'Settings')
  end
  if not ImGui.BeginPopupModal(ctx, 'Settings', true, ImGui.WindowFlags_AlwaysAutoResize) then return end
  local s = settings
  local _, rv

  ImGui.SeparatorText(ctx, 'Behavior')
  _, s.close_after = ImGui.Checkbox(ctx, 'Close after inserting or applying', s.close_after)
  if ImGui.IsItemHovered(ctx) then
    ImGui.SetTooltip(ctx, 'The window always stays open while docked or when you hold Shift.')
  end
  _, s.keep_name = ImGui.Checkbox(ctx, "Keep the track's name when applying a template", s.keep_name)

  ImGui.SeparatorText(ctx, 'List')
  rv, s.show_folders = ImGui.Checkbox(ctx, 'Group templates by folder', s.show_folders)
  if rv then apply_filter() end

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

  ImGui.Separator(ctx)
  if ImGui.Button(ctx, 'Open data folder') then reveal(DATA_DIR .. '/') end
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

local function enter_pressed_on_last_item()
  return ImGui.IsItemDeactivated(ctx)
    and (ImGui.IsKeyPressed(ctx, ImGui.Key_Enter) or ImGui.IsKeyPressed(ctx, ImGui.Key_KeypadEnter))
end

local function select_path(path)
  for i, e in ipairs(state.list) do
    if e.path == path then state.sel = i; state.scroll_to_sel = true return end
  end
end

local NAME_TITLES = { rename = 'Rename template', rename_folder = 'Rename folder', new_folder = 'New folder' }

-- Opens the name popup. move: a template to move into the new folder once it is made.
local function open_name(mode, target, buf, move)
  state.name_mode, state.name_target, state.name_buf, state.name_move = mode, target, buf, move
  state.name_err, state.open_name = nil, true
end

local function do_move(t, rel)
  local new_path, err = move_template(t, rel)
  if not new_path then toast(err, true) return end
  unfold(rel)
  rescan()
  select_path(new_path)
  if new_path ~= t.path then toast('Moved ' .. t.name .. ' to ' .. where(rel)) end
end

local function draw_name_modal()
  local title = NAME_TITLES[state.name_mode or 'rename']
  if state.open_name then
    state.open_name = false
    state.name_focus = true
    ImGui.OpenPopup(ctx, title)
  end
  if not ImGui.BeginPopupModal(ctx, title, true, ImGui.WindowFlags_AlwaysAutoResize) then return end
  local mode, target = state.name_mode, state.name_target
  if mode == 'rename' then
    ImGui.TextDisabled(ctx, (target.folder ~= '' and folder_label(target.folder) .. ' / ' or '') .. target.name)
  elseif mode == 'rename_folder' then
    ImGui.TextDisabled(ctx, folder_label(target.rel))
  else
    ImGui.TextDisabled(ctx, 'In ' .. where(target))
  end
  if state.name_focus then ImGui.SetKeyboardFocusHere(ctx); state.name_focus = false end
  ImGui.SetNextItemWidth(ctx, 320)
  local changed
  changed, state.name_buf = ImGui.InputTextWithHint(ctx, '##name', 'Name', state.name_buf, ImGui.InputTextFlags_AutoSelectAll)
  if changed then state.name_err = nil end
  local enter = enter_pressed_on_last_item()
  if state.name_move then ImGui.TextDisabled(ctx, state.name_move.name .. ' will be moved into it.') end
  if state.name_err then ImGui.TextColored(ctx, COL.error, state.name_err) end
  if ImGui.Button(ctx, mode == 'new_folder' and 'Create' or 'Rename') or enter then
    local typed = state.name_buf:match('^%s*(.-)%s*$')
    if mode == 'rename' then
      local new_path, err = rename_template(target, state.name_buf)
      if new_path then
        rescan()
        select_path(new_path)
        if new_path ~= target.path then toast('Renamed to ' .. typed) end
        ImGui.CloseCurrentPopup(ctx)
      else
        state.name_err = err
      end
    elseif mode == 'rename_folder' then
      local new_rel, err = rename_folder(target, state.name_buf)
      if new_rel then
        rescan()
        if new_rel ~= target.rel then toast('Renamed folder to ' .. typed) end
        ImGui.CloseCurrentPopup(ctx)
      else
        state.name_err = err
      end
    else
      local rel, err = create_folder(target, state.name_buf)
      if rel then
        unfold(rel)
        if state.name_move then
          do_move(state.name_move, rel)
        else
          rescan()
          toast('Created folder ' .. typed)
        end
        ImGui.CloseCurrentPopup(ctx)
      else
        state.name_err = err
      end
    end
  end
  ImGui.SameLine(ctx)
  if ImGui.Button(ctx, 'Cancel') or ImGui.IsKeyPressed(ctx, ImGui.Key_Escape) then ImGui.CloseCurrentPopup(ctx) end
  ImGui.EndPopup(ctx)
end

local TRASH_NAME = IS_WIN and 'Recycle Bin' or 'Trash'

local function ask_delete_template(t)
  state.delete_t = { name = t.name, path = t.path }
  state.open_delete = true
end

local function ask_delete_folder(f)
  state.delete_t = { name = f.name, path = folder_path(f.rel), is_dir = true, rel = f.rel, total = f.total }
  state.open_delete = true
end

local function draw_delete_modal()
  local d = state.delete_t
  local title = d and d.is_dir and 'Delete folder' or 'Delete template'
  if state.open_delete then
    state.open_delete = false
    ImGui.OpenPopup(ctx, title)
  end
  if not ImGui.BeginPopupModal(ctx, title, true, ImGui.WindowFlags_AlwaysAutoResize) then return end
  if d and d.is_dir then
    ImGui.Text(ctx, 'Move the folder "' .. d.name .. '" to the ' .. TRASH_NAME .. '?')
    if d.total > 0 then
      ImGui.TextColored(ctx, COL.error, 'The ' .. plural(d.total, 'template') .. ' inside go with it.')
    end
  else
    ImGui.Text(ctx, 'Move "' .. (d and d.name or '') .. '" to the ' .. TRASH_NAME .. '?')
  end
  ImGui.TextDisabled(ctx, 'Tracks already in your projects are not affected.')
  ImGui.Dummy(ctx, 0, 2)
  ImGui.PushStyleColor(ctx, ImGui.Col_Button, with_alpha(COL.error, 0.75))
  ImGui.PushStyleColor(ctx, ImGui.Col_ButtonHovered, COL.error)
  ImGui.PushStyleColor(ctx, ImGui.Col_Text, 0xFFFFFFFF)
  local yes = ImGui.Button(ctx, 'Move to ' .. TRASH_NAME)
  ImGui.PopStyleColor(ctx, 3)
  if yes and d then
    if move_to_trash(d.path, d.is_dir) then
      if d.is_dir then move_collapsed(d.rel, nil) end
      toast('Moved ' .. d.name .. ' to the ' .. TRASH_NAME)
      rescan()
    else
      toast('Could not move ' .. d.name .. ' to the ' .. TRASH_NAME, true)
    end
    ImGui.CloseCurrentPopup(ctx)
  end
  ImGui.SameLine(ctx)
  if ImGui.Button(ctx, 'Cancel') or ImGui.IsKeyPressed(ctx, ImGui.Key_Escape) then ImGui.CloseCurrentPopup(ctx) end
  ImGui.EndPopup(ctx)
end

-- What's under the mouse in REAPER? nil when over this window or nowhere useful.
local function drop_target_under_mouse()
  local mx, my = r.GetMousePosition()
  local ix, iy = ImGui.PointConvertNative(ctx, mx, my, false)
  local wr = state.win_rect
  if wr and ix >= wr[1] and ix <= wr[3] and iy >= wr[2] and iy <= wr[4] then return nil end
  local tr, info = r.GetThingFromPoint(mx, my)
  if tr and r.GetMediaTrackInfo_Value(tr, 'IP_TRACKNUMBER') == -1 then return nil end -- not the master
  if tr and not (info or ''):match('^envelope') then
    -- Dropping on one of the selected tracks applies to all of them.
    if r.IsTrackSelected(tr) and r.CountSelectedTracks(0) > 1 then
      local tracks = {}
      for i = 0, r.CountSelectedTracks(0) - 1 do tracks[#tracks + 1] = r.GetSelectedTrack(0, i) end
      return { kind = 'apply', tracks = tracks, label = 'Apply to ' .. plural(#tracks, 'selected track') }
    end
    return { kind = 'apply', tracks = { tr }, label = 'Apply to ' .. track_label(tr) }
  end
  if not tr and info and (info:match('^arrange') or info:match('^tcp') or info:match('^mcp')) then
    return { kind = 'end', label = 'Insert after the last track' }
  end
  return nil
end

local function handle_drag(docked)
  local t = state.drag
  if not t then return end
  local folder = state.drop_folder
  local target = folder == nil and drop_target_under_mouse() or nil
  -- The real OS button state is more reliable once the mouse has left our window.
  local down = ImGui.IsMouseDown(ctx, ImGui.MouseButton_Left)
  if r.JS_Mouse_GetState then down = (r.JS_Mouse_GetState(1) & 1) == 1 end
  if down then
    if ImGui.BeginTooltip(ctx) then
      ImGui.Text(ctx, t.name)
      if folder then
        ImGui.TextColored(ctx, COL.accent, '-> Move to ' .. where(folder))
      elseif target then
        ImGui.TextColored(ctx, COL.accent, '-> ' .. target.label)
      else
        ImGui.TextDisabled(ctx, 'Drop on a track, or below the last track')
      end
      ImGui.EndTooltip(ctx)
    end
    return
  end
  -- Mouse released: drop.
  state.drag = nil
  if folder then do_move(t, folder) return end
  if not target then return end
  local keep = docked or (ImGui.GetKeyMods(ctx) & ImGui.Mod_Shift) ~= 0
  if target.kind == 'apply' then
    local tracks = target.tracks
    pending = function()
      apply_template(t, tracks)
      if not keep and settings.close_after then state.open = false end
    end
  else
    run(insert_template_at_end, t, keep)
  end
end

local function draw_search(docked)
  local refresh_w = ImGui.CalcTextSize(ctx, 'Refresh') + 20
  local gear_w = ImGui.GetFrameHeight(ctx)
  ImGui.SetNextItemWidth(ctx, -(refresh_w + gear_w + 16))
  if state.focus_search then
    ImGui.SetKeyboardFocusHere(ctx)
    state.focus_search = false
  end
  local changed, s = ImGui.InputTextWithHint(ctx, '##search', 'Search templates', state.search)
  if changed then
    state.search = s
    state.sel = 1
    apply_filter()
  end
  ImGui.SameLine(ctx)
  if ImGui.Button(ctx, 'Refresh', refresh_w) then rescan() end
  if ImGui.IsItemHovered(ctx) then ImGui.SetTooltip(ctx, 'Scan the TrackTemplates folder again') end
  ImGui.SameLine(ctx)
  if icon_button('##settings', icon_gear, 'Settings') then state.open_settings = true end

  -- Keyboard: arrows move, Enter inserts, Escape clears or closes.
  local n = #state.list
  if ImGui.IsWindowFocused(ctx, ImGui.FocusedFlags_RootAndChildWindows) then
    if ImGui.IsKeyPressed(ctx, ImGui.Key_DownArrow) and n > 0 then
      state.sel = math.min(n, state.sel + 1); state.scroll_to_sel = true
    elseif ImGui.IsKeyPressed(ctx, ImGui.Key_UpArrow) and n > 0 then
      state.sel = math.max(1, state.sel - 1); state.scroll_to_sel = true
    elseif (ImGui.IsKeyPressed(ctx, ImGui.Key_Enter) or ImGui.IsKeyPressed(ctx, ImGui.Key_KeypadEnter)) and state.list[state.sel] then
      activate(state.list[state.sel], ImGui.GetKeyMods(ctx), docked)
    elseif ImGui.IsKeyPressed(ctx, ImGui.Key_Escape) then
      if state.search ~= '' then
        state.search = ''; apply_filter(); state.focus_search = true
      elseif not docked then
        state.open = false
      end
    end
  end
end

local function draw_triangle(dl, cx, cy, sz, open, col)
  if open then
    ImGui.DrawList_AddTriangleFilled(dl, cx - sz, cy - sz * 0.5, cx + sz, cy - sz * 0.5, cx, cy + sz * 0.6, col)
  else
    ImGui.DrawList_AddTriangleFilled(dl, cx - sz * 0.5, cy - sz, cx - sz * 0.5, cy + sz, cx + sz * 0.6, cy, col)
  end
end

local function folder_menu(f)
  if ImGui.MenuItem(ctx, 'New folder inside…') then open_name('new_folder', f.rel, '') end
  if ImGui.MenuItem(ctx, 'Rename…') then open_name('rename_folder', f, f.name) end
  if ImGui.MenuItem(ctx, 'Show in ' .. FILE_MANAGER) then reveal(folder_path(f.rel)) end
  ImGui.Separator(ctx)
  if ImGui.MenuItem(ctx, 'Move to ' .. TRASH_NAME .. '…') then ask_delete_folder(f) end
end

local function draw_folder_row(row, step, first)
  local f = row.folder
  ImGui.Dummy(ctx, 0, first and 0 or 3)
  local indent = row.flat and 0 or f.depth * step
  local folded = not row.flat and settings.collapsed[f.rel]
  local h = fs(1.45)
  local x1, y1 = ImGui.GetCursorScreenPos(ctx)
  local clicked = ImGui.Selectable(ctx, '##folder', false, ImGui.SelectableFlags_None, 0, h)
  local hovered = ImGui.IsItemHovered(ctx, ImGui.HoveredFlags_AllowWhenBlockedByActiveItem)
  local x2 = select(1, ImGui.GetItemRectMax(ctx))
  local dl = ImGui.GetWindowDrawList(ctx)
  if state.drag and hovered and state.drag.folder ~= f.rel then
    state.drop_folder = f.rel
    ImGui.DrawList_AddRectFilled(dl, x1, y1, x2, y1 + h, with_alpha(COL.accent, 0.18), 4)
    ImGui.DrawList_AddRect(dl, x1, y1, x2, y1 + h, COL.accent, 4)
  end
  local col = hovered and COL.text or dim_text(0.55)
  local cy = y1 + h / 2
  if not row.flat then draw_triangle(dl, x1 + indent + step / 2, cy, fs(0.22), not folded, col) end
  ImGui.PushFont(ctx, nil, fs(FS.small))
  local label = (row.flat and folder_label(f.rel) or f.name):upper()
  local count = tostring(row.count)
  local cw, th = ImGui.CalcTextSize(ctx, count)
  local tx = x1 + indent + (row.flat and 0 or step)
  ImGui.DrawList_PushClipRect(dl, tx, y1, x2 - cw - 10, y1 + h, true)
  ImGui.DrawList_AddText(dl, tx, cy - th / 2, col, label)
  ImGui.DrawList_PopClipRect(dl)
  ImGui.DrawList_AddText(dl, x2 - cw - 4, cy - th / 2, dim_text(0.3), count)
  ImGui.PopFont(ctx)
  if clicked and not row.flat then
    settings.collapsed[f.rel] = (not folded) or nil
    apply_filter(true)
  end
  if ImGui.BeginPopupContextItem(ctx) then
    folder_menu(f)
    ImGui.EndPopup(ctx)
  end
end

local function move_menu(t)
  if not ImGui.BeginMenu(ctx, 'Move to folder') then return end
  if ImGui.MenuItem(ctx, 'Top level', nil, t.folder == '', t.folder ~= '') then do_move(t, '') end
  for _, f in ipairs(state.folders) do
    if ImGui.MenuItem(ctx, string.rep('    ', f.depth) .. f.name, nil, t.folder == f.rel, t.folder ~= f.rel) then
      do_move(t, f.rel)
    end
  end
  ImGui.Separator(ctx)
  if ImGui.MenuItem(ctx, 'New folder…') then open_name('new_folder', '', '', t) end
  ImGui.EndMenu(ctx)
end

local function draw_template_row(row, step, docked)
  local t, i = row.t, row.idx
  if row.indent > 0 then ImGui.Indent(ctx, row.indent * step) end
  if ImGui.Selectable(ctx, t.name, i == state.sel, ImGui.SelectableFlags_AllowDoubleClick, 0, fs(1.6)) then
    state.sel = i
    if not state.drag and ImGui.IsMouseDoubleClicked(ctx, ImGui.MouseButton_Left) then
      activate(t, ImGui.GetKeyMods(ctx), docked)
    end
  end
  if row.indent > 0 then ImGui.Unindent(ctx, row.indent * step) end
  -- Dragging a template starts a drag out onto a track (or onto another folder).
  if not state.drag and ImGui.IsItemActive(ctx) and ImGui.IsMouseDragging(ctx, ImGui.MouseButton_Left) then
    state.drag = t
    state.sel = i
  end
  -- Dropping onto a template in another folder moves it into that folder.
  if state.drag and settings.show_folders and state.drag.folder ~= t.folder
    and ImGui.IsItemHovered(ctx, ImGui.HoveredFlags_AllowWhenBlockedByActiveItem) then
    state.drop_folder = t.folder
    local x1, y1 = ImGui.GetItemRectMin(ctx)
    local x2, y2 = ImGui.GetItemRectMax(ctx)
    ImGui.DrawList_AddRect(ImGui.GetWindowDrawList(ctx), x1, y1, x2, y2, with_alpha(COL.accent, 0.6), 4)
  end
  if i == state.sel and state.scroll_to_sel then
    ImGui.SetScrollHereY(ctx, 0.5)
    state.scroll_to_sel = false
  end
  if not state.drag and ImGui.IsItemHovered(ctx, ImGui.HoveredFlags_DelayNormal) then
    ImGui.SetTooltip(ctx, t.path)
  end
  if ImGui.BeginPopupContextItem(ctx) then
    state.sel = i
    local has_sel = r.CountSelectedTracks(0) > 0
    if ImGui.MenuItem(ctx, 'Insert below selected track') then run(insert_template, t, docked) end
    if ImGui.MenuItem(ctx, 'Apply to selected tracks', nil, false, has_sel) then run(apply_template, t, docked) end
    ImGui.Separator(ctx)
    move_menu(t)
    if ImGui.MenuItem(ctx, 'Show in ' .. FILE_MANAGER) then reveal(t.path) end
    ImGui.Separator(ctx)
    if ImGui.MenuItem(ctx, 'Rename…') then open_name('rename', t, t.name) end
    if ImGui.MenuItem(ctx, 'Move to ' .. TRASH_NAME .. '…') then ask_delete_template(t) end
    ImGui.EndPopup(ctx)
  end
end

local function draw_list(docked, h)
  state.drop_folder = nil
  -- Keep the rows off the panel's rounded edges.
  ImGui.PushStyleVar(ctx, ImGui.StyleVar_WindowPadding, 10, 8)
  ImGui.PushStyleColor(ctx, ImGui.Col_ChildBg, COL.panel)
  local visible = ImGui.BeginChild(ctx, '##list', 0, h, ImGui.ChildFlags_AlwaysUseWindowPadding)
  ImGui.PopStyleColor(ctx)
  ImGui.PopStyleVar(ctx)
  if not visible then return end
  ImGui.PushStyleVar(ctx, ImGui.StyleVar_ItemSpacing, 8, 2)
  if #state.templates == 0 and #state.folders == 0 then
    ImGui.Dummy(ctx, 0, 6)
    ImGui.TextWrapped(ctx, 'No track templates found.')
    ImGui.TextDisabled(ctx, 'Save one with Track > Save tracks as track template, then click Refresh.')
    ImGui.Dummy(ctx, 0, 4)
    if ImGui.Button(ctx, 'Open folder in ' .. FILE_MANAGER) then
      r.RecursiveCreateDirectory(TEMPLATE_DIR, 0)
      reveal(TEMPLATE_DIR .. '/')
    end
  elseif #state.rows == 0 and state.search ~= '' then
    ImGui.Dummy(ctx, 0, 6)
    ImGui.TextDisabled(ctx, 'No templates match "' .. state.search .. '"')
  end

  local step = fs(1.0)
  local rows = state.rows -- folding a folder rebuilds state.rows mid-loop
  for n, row in ipairs(rows) do
    ImGui.PushID(ctx, row.folder and ('f:' .. row.folder.rel) or row.t.path)
    if row.folder then
      draw_folder_row(row, step, n == 1)
    else
      draw_template_row(row, step, docked)
    end
    ImGui.PopID(ctx)
  end

  -- While dragging a template out of a folder, the space below the list means "top level".
  if state.drag and settings.show_folders and state.drag.folder ~= '' then
    ImGui.Dummy(ctx, 0, 4)
    local zh = math.max(fs(1.8), select(2, ImGui.GetContentRegionAvail(ctx)) - 2)
    local x1, y1 = ImGui.GetCursorScreenPos(ctx)
    ImGui.InvisibleButton(ctx, '##top_level_drop', -1, zh)
    local x2 = select(1, ImGui.GetItemRectMax(ctx))
    local over = ImGui.IsItemHovered(ctx, ImGui.HoveredFlags_AllowWhenBlockedByActiveItem)
    if over then state.drop_folder = '' end
    local dl = ImGui.GetWindowDrawList(ctx)
    ImGui.DrawList_AddRect(dl, x1, y1, x2, y1 + zh, over and COL.accent or dim_text(0.15), 4)
    local tw, th = ImGui.CalcTextSize(ctx, 'Top level')
    ImGui.DrawList_AddText(dl, x1 + (x2 - x1 - tw) / 2, y1 + math.min(zh, fs(1.8)) / 2 - th / 2,
      over and COL.accent or dim_text(0.35), 'Top level')
  end

  -- Right-click on empty space.
  if ImGui.BeginPopupContextWindow(ctx, '##list_menu', ImGui.PopupFlags_MouseButtonRight | ImGui.PopupFlags_NoOpenOverItems) then
    if ImGui.MenuItem(ctx, 'New folder…') then open_name('new_folder', '', '') end
    if settings.show_folders and #state.folders > 0 then
      if ImGui.MenuItem(ctx, 'Fold all folders') then
        for _, f in ipairs(state.folders) do settings.collapsed[f.rel] = true end
        apply_filter(true)
      end
      if ImGui.MenuItem(ctx, 'Unfold all folders') then
        settings.collapsed = {}
        apply_filter(true)
      end
    end
    ImGui.Separator(ctx)
    if ImGui.MenuItem(ctx, 'Show TrackTemplates in ' .. FILE_MANAGER) then
      r.RecursiveCreateDirectory(TEMPLATE_DIR, 0)
      reveal(TEMPLATE_DIR .. '/')
    end
    ImGui.EndPopup(ctx)
  end
  ImGui.PopStyleVar(ctx)
  ImGui.EndChild(ctx)
end

local function draw_footer(compact)
  local start_x = ImGui.GetCursorPosX(ctx)
  local avail = ImGui.GetContentRegionAvail(ctx)
  local text, col
  if state.toast and r.time_precise() - state.toast_t < 4 then
    text, col = state.toast, state.toast_err and COL.error or COL.accent
  else
    col = dim_text(0.4)
    text = plural(#state.list, 'template')
    if not compact then text = text .. '   |   Double-click: insert   |   Opt/Alt: apply to selected   |   Drag onto a track: apply' end
  end
  ImGui.PushFont(ctx, nil, fs(FS.small))
  local credit_pre, credit_name = 'Created by ', 'Hasy Miller'
  local cw = ImGui.CalcTextSize(ctx, credit_pre) + ImGui.CalcTextSize(ctx, credit_name)
  local show_credit = avail - cw > 140
  ImGui.AlignTextToFramePadding(ctx)
  local cx, cy = ImGui.GetCursorScreenPos(ctx)
  ImGui.PushClipRect(ctx, cx, cy, cx + avail - (show_credit and cw + 16 or 0), cy + ImGui.GetFrameHeight(ctx), true)
  ImGui.TextColored(ctx, col, text)
  ImGui.PopClipRect(ctx)
  if show_credit then
    ImGui.SameLine(ctx, start_x + avail - cw)
    ImGui.TextDisabled(ctx, credit_pre)
    ImGui.SameLine(ctx, 0, 0)
    ImGui.TextColored(ctx, COL.accent, credit_name)
  end
  ImGui.PopFont(ctx)
end

local function draw_main()
  ImGui.SetNextWindowSize(ctx, 340, 520, ImGui.Cond_FirstUseEver)
  ImGui.SetNextWindowSizeConstraints(ctx, 220, 200, 10000, 10000)
  local visible, open = ImGui.Begin(ctx, SCRIPT_NAME, true, ImGui.WindowFlags_NoCollapse)
  state.open = state.open and open
  if not visible then return end
  local docked = ImGui.IsWindowDocked(ctx)
  local w = ImGui.GetContentRegionAvail(ctx)
  local wx, wy = ImGui.GetWindowPos(ctx)
  local ww, wh = ImGui.GetWindowSize(ctx)
  state.win_rect = { wx, wy, wx + ww, wy + wh }

  draw_search(docked)
  local footer_h = ImGui.GetFrameHeight(ctx) + 8
  draw_list(docked, -footer_h)
  draw_footer(w < 560)
  draw_settings_modal()
  draw_name_modal()
  draw_delete_modal()
  handle_drag(docked)
  ImGui.End(ctx)
end

local function frame()
  if pending then
    local p = pending
    pending = nil
    p()
    if not state.open then return end
  end
  sync_colors()
  ImGui.PushFont(ctx, nil, settings.font_size)
  local n_colors, n_vars = push_theme()
  draw_main()
  ImGui.PopStyleVar(ctx, n_vars)
  ImGui.PopStyleColor(ctx, n_colors)
  ImGui.PopFont(ctx)
end

-- Toolbar on/off state. set_action_options alone doesn't always reach the
-- toolbar button, so set the toggle state directly and refresh the toolbars.
local _, _, ACTION_SECTION, ACTION_CMD = r.get_action_context()
local function set_toggle(on)
  -- 1 = running the action again closes the window; each call replaces the
  -- options, so it must be passed together with 4 (on)
  if r.set_action_options then r.set_action_options(on and (1 | 4) or 8) end
  if ACTION_CMD and ACTION_CMD > 0 then
    r.SetToggleCommandState(ACTION_SECTION, ACTION_CMD, on and 1 or 0)
    r.RefreshToolbar2(ACTION_SECTION, ACTION_CMD)
  end
  r.RefreshToolbar(0)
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
    set_toggle(false) -- right away, so the toolbar button updates as the window closes
  end
end

rescan()

set_toggle(true)
r.atexit(function()
  save_settings()
  set_toggle(false)
end)
r.defer(loop)
