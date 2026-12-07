-- @description Track Templates - search your track templates and add them to the project or to a track
-- @author Hasy Miller
-- @version 0.1.2
-- @changelog
--   Drag a template onto a track to apply it to that track,
--   or onto empty space below the tracks to add it at the end.
-- @link GitHub https://github.com/liineindustries/reaper-scripts-hasy
-- @about
--   A small, searchable list of your track templates.
--   Double-click a template to insert it below the selected track,
--   or Opt/Alt + double-click to apply it to the selected tracks
--   (their FX, routing and settings are replaced, their items are kept).
--   You can also drag a template onto a track to apply it there.
--
--   Requires ReaImGui 0.10+.

local r = reaper
local SCRIPT_NAME = 'Track Templates'
local VERSION = '0.1.2'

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
local COL = {
  accent = 0x00B8EBFF,
  bg     = 0x101112FF,
  panel  = 0x232428FF,
  frame  = 0x2E2F34FF,
  text   = 0xE6E6E6FF,
  error  = 0xE0705AFF,
}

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
  list = {},      -- filtered
  sel = 1,
  focus_search = true,
  scroll_to_sel = false,
  drag = nil,     -- template being dragged out onto a track
  win_rect = nil, -- this window, in ImGui coordinates
  toast = nil, toast_t = 0, toast_err = false,
  font_size = 14,
}

local function toast(msg, is_err)
  state.toast, state.toast_t, state.toast_err = msg, r.time_precise(), is_err or false
end

local function plural(n, word) return n .. ' ' .. word .. (n == 1 and '' or 's') end

------------------------------------------------------------------------
-- Scanning
------------------------------------------------------------------------
local function scan_dir(dir, rel, out)
  local i = 0
  while true do
    local f = r.EnumerateFiles(dir, i)
    if not f then break end
    local name = f:match('^(.+)%.[Rr][Tt][Rr][Aa][Cc][Kk][Tt][Ee][Mm][Pp][Ll][Aa][Tt][Ee]$')
    if name then
      out[#out + 1] = { name = name, folder = rel, path = dir .. '/' .. f, key = (rel .. ' ' .. name):lower() }
    end
    i = i + 1
  end
  i = 0
  while true do
    local d = r.EnumerateSubdirectories(dir, i)
    if not d then break end
    if d:sub(1, 1) ~= '.' then
      scan_dir(dir .. '/' .. d, rel == '' and d or (rel .. ' / ' .. d), out)
    end
    i = i + 1
  end
end

local function apply_filter()
  local words = {}
  for w in state.search:lower():gmatch('%S+') do words[#words + 1] = w end
  local list = {}
  for _, t in ipairs(state.templates) do
    local ok = true
    for _, w in ipairs(words) do
      if not t.key:find(w, 1, true) then ok = false break end
    end
    if ok then list[#list + 1] = t end
  end
  state.list = list
  state.sel = math.max(1, math.min(state.sel, #list))
end

local function rescan()
  r.EnumerateFiles(TEMPLATE_DIR, -1) -- clear REAPER's directory cache
  r.EnumerateSubdirectories(TEMPLATE_DIR, -1)
  local out = {}
  scan_dir(TEMPLATE_DIR, '', out)
  table.sort(out, function(a, b)
    if a.folder ~= b.folder then
      if a.folder == '' then return true end
      if b.folder == '' then return false end
      return a.folder:lower() < b.folder:lower()
    end
    return a.name:lower() < b.name:lower()
  end)
  state.templates = out
  apply_filter()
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
        if KEEP_FROM_TARGET[key] then out[#out + 1] = line end
      end
      -- The template's settings and FX, minus the lines kept from the target.
      for _, line in ipairs(tpl_body) do
        local key = line:match('^%s*(%S+)')
        if key == 'FXID' then
          out[#out + 1] = line:match('^(%s*)') .. 'FXID ' .. r.genGuid('')
        elseif not KEEP_FROM_TARGET[key] then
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

------------------------------------------------------------------------
-- UI
------------------------------------------------------------------------
local ctx = ImGui.CreateContext(SCRIPT_NAME)
local pending -- actions run outside the ImGui frame

local function push_theme()
  local a, bg, fr, tx = COL.accent, COL.bg, COL.frame, COL.text
  local colors = {
    { ImGui.Col_WindowBg, bg },
    { ImGui.Col_ChildBg, COL.panel },
    { ImGui.Col_PopupBg, lighten(COL.panel, 0.03) },
    { ImGui.Col_Text, tx },
    { ImGui.Col_TextDisabled, dim_text(0.45) },
    { ImGui.Col_FrameBg, fr },
    { ImGui.Col_FrameBgHovered, lighten(fr, 0.06) },
    { ImGui.Col_FrameBgActive, lighten(fr, 0.10) },
    { ImGui.Col_Button, fr },
    { ImGui.Col_ButtonHovered, lighten(fr, 0.08) },
    { ImGui.Col_ButtonActive, with_alpha(a, 0.45) },
    { ImGui.Col_Header, with_alpha(a, 0.22) },
    { ImGui.Col_HeaderHovered, with_alpha(tx, 0.06) },
    { ImGui.Col_HeaderActive, with_alpha(a, 0.32) },
    { ImGui.Col_Border, with_alpha(tx, 0.08) },
    { ImGui.Col_Separator, with_alpha(tx, 0.08) },
    { ImGui.Col_ScrollbarBg, 0 },
    { ImGui.Col_ScrollbarGrab, with_alpha(tx, 0.14) },
    { ImGui.Col_ScrollbarGrabHovered, with_alpha(tx, 0.24) },
    { ImGui.Col_ScrollbarGrabActive, with_alpha(tx, 0.34) },
    { ImGui.Col_TitleBg, bg },
    { ImGui.Col_TitleBgActive, lighten(bg, 0.04) },
    { ImGui.Col_TitleBgCollapsed, bg },
    { ImGui.Col_TextSelectedBg, with_alpha(a, 0.35) },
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
    { ImGui.StyleVar_ScrollbarRounding, 8 },
    { ImGui.StyleVar_ScrollbarSize, 10 },
    { ImGui.StyleVar_WindowPadding, 12, 12 },
    { ImGui.StyleVar_FramePadding, 10, 6 },
    { ImGui.StyleVar_ItemSpacing, 8, 8 },
    { ImGui.StyleVar_WindowBorderSize, 0 },
    { ImGui.StyleVar_PopupBorderSize, 1 },
  }
  for _, v in ipairs(vars) do ImGui.PushStyleVar(ctx, v[1], v[2], v[3]) end
  return #colors, #vars
end

local function fs(mult) return math.floor(state.font_size * mult + 0.5) end

-- Runs an action on a template; closes the window afterwards unless it is
-- docked or Shift is held.
local function run(fn, t, keep_open)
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
  local target = drop_target_under_mouse()
  -- The real OS button state is more reliable once the mouse has left our window.
  local down = ImGui.IsMouseDown(ctx, ImGui.MouseButton_Left)
  if r.JS_Mouse_GetState then down = (r.JS_Mouse_GetState(1) & 1) == 1 end
  if down then
    if ImGui.BeginTooltip(ctx) then
      ImGui.Text(ctx, t.name)
      if target then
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
  if not target then return end
  local keep = docked or (ImGui.GetKeyMods(ctx) & ImGui.Mod_Shift) ~= 0
  if target.kind == 'apply' then
    local tracks = target.tracks
    pending = function()
      apply_template(t, tracks)
      if not keep then state.open = false end
    end
  else
    run(insert_template_at_end, t, keep)
  end
end

local function draw_search(docked)
  local refresh_w = ImGui.CalcTextSize(ctx, 'Refresh') + 20
  ImGui.SetNextItemWidth(ctx, -(refresh_w + 8))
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

local function draw_list(docked, h)
  if not ImGui.BeginChild(ctx, '##list', 0, h, ImGui.ChildFlags_None) then return end
  ImGui.PushStyleVar(ctx, ImGui.StyleVar_ItemSpacing, 8, 2)
  if #state.templates == 0 then
    ImGui.Dummy(ctx, 0, 6)
    ImGui.TextWrapped(ctx, 'No track templates found.')
    ImGui.TextDisabled(ctx, 'Save one with Track > Save tracks as track template, then click Refresh.')
    ImGui.Dummy(ctx, 0, 4)
    if ImGui.Button(ctx, 'Open folder in ' .. FILE_MANAGER) then
      r.RecursiveCreateDirectory(TEMPLATE_DIR, 0)
      reveal(TEMPLATE_DIR .. '/')
    end
  elseif #state.list == 0 then
    ImGui.Dummy(ctx, 0, 6)
    ImGui.TextDisabled(ctx, 'No templates match "' .. state.search .. '"')
  end

  local last_folder
  for i, t in ipairs(state.list) do
    if t.folder ~= last_folder then
      last_folder = t.folder
      if t.folder ~= '' then
        ImGui.Dummy(ctx, 0, i > 1 and 6 or 2)
        ImGui.PushFont(ctx, nil, fs(0.82))
        ImGui.TextColored(ctx, dim_text(0.45), t.folder:upper())
        ImGui.PopFont(ctx)
      end
    end
    ImGui.PushID(ctx, i)
    if ImGui.Selectable(ctx, t.name, i == state.sel, ImGui.SelectableFlags_AllowDoubleClick, 0, fs(1.6)) then
      state.sel = i
      if not state.drag and ImGui.IsMouseDoubleClicked(ctx, ImGui.MouseButton_Left) then
        activate(t, ImGui.GetKeyMods(ctx), docked)
      end
    end
    -- Dragging a template starts a drag out onto a track.
    if not state.drag and ImGui.IsItemActive(ctx) and ImGui.IsMouseDragging(ctx, ImGui.MouseButton_Left) then
      state.drag = t
      state.sel = i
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
      if ImGui.MenuItem(ctx, 'Show in ' .. FILE_MANAGER) then reveal(t.path) end
      ImGui.EndPopup(ctx)
    end
    ImGui.PopID(ctx)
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
  ImGui.PushFont(ctx, nil, fs(0.82))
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
  ImGui.PushFont(ctx, nil, state.font_size)
  local n_colors, n_vars = push_theme()
  draw_main()
  ImGui.PopStyleVar(ctx, n_vars)
  ImGui.PopStyleColor(ctx, n_colors)
  ImGui.PopFont(ctx)
end

local function loop()
  local ok, err = xpcall(frame, debug.traceback)
  if not ok then
    r.ShowConsoleMsg(('%s %s\n%s\n'):format(SCRIPT_NAME, VERSION, tostring(err)))
    return
  end
  if state.open then r.defer(loop) end
end

rescan()

-- Running the action again while it's open closes it (toggle).
if r.set_action_options then r.set_action_options(1 | 4) end
r.atexit(function()
  if r.set_action_options then r.set_action_options(8) end
end)
r.defer(loop)
