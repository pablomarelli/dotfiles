-- Rex config migrated from tmux, Herdr and Ghostty.

-- Shared hosts across all machines so pickers see sessions on every host.
rex.host{
  label    = "mac",
  endpoint = "https://kd2h9fl2fw-rex.birman-fish.ts.net",
  icon     = "globe",
}
rex.host{
  id       = "host:5cc22902-a054-4318-8c6a-2a2ccf7d0b03",
  label    = "maxgroom",
  endpoint = "https://rex.birman-fish.ts.net",
  icon     = "globe",
}
rex.host{
  id       = "host:26b5e41f-2584-4c82-9efd-29300c4e7d81",
  label    = "maxgroom2",
  endpoint = "https://lenovo-homelab-rex.birman-fish.ts.net",
  icon     = "globe",
}

-- Built-in rules already cover claude, codex, and opencode.
rex.set("resume.trust.nvim", {
  command = { "nvim", "-S", rex.match.under("~/.local/state/nvim/sessions") },
})

local function pick_from(opts)
  local picked, why, detail = rex.ui.pick(opts)
  if picked ~= nil then return picked end
  if why == "cancelled" or why == "timeout" then return nil end
  error(why .. (detail and (": " .. detail) or ""), 0)
end

local function find_rex_bin()
  local candidates = {}
  local bin_dir = os.getenv("REX_BIN_DIR")
  if bin_dir and bin_dir ~= "" then
    candidates[#candidates + 1] = bin_dir .. "/rex"
  end
  local home = os.getenv("HOME") or ""
  candidates[#candidates + 1] = home .. "/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex"
  candidates[#candidates + 1] = home .. "/.local/bin/rex"
  candidates[#candidates + 1] = "/usr/bin/rex"
  for _, p in ipairs(candidates) do
    local f = io.open(p, "r")
    if f then f:close(); return p end
  end
  return "rex"
end

-- When an action is invoked from a remote host (ctx.server ~= nil), Rex does
-- not include the home server in rex.servers(). Query it locally via rex CLI.
local function home_sessions()
  local r = rex.exec({ find_rex_bin(), "ls", "--json" }, { timeout = 5 })
  if r == nil or not r.ok then return {} end
  local data = rex.json.decode(r.stdout)
  return data and data.sessions or {}
end

local HOME_WINDOWS_SCRIPT = [[
local function block_folder(sid, bid)
  local proc = rex.block.call("com.superlogical.terminal", "process", { session_id = sid, block_id = bid })
  if proc == nil then return "" end
  local cwd = proc.foreground and proc.foreground.cwd or ""
  if cwd == "" then
    for _, a in ipairs(proc.ancestors or {}) do
      if a.cwd and a.cwd ~= "" then cwd = a.cwd; break end
    end
  end
  if cwd == "" then return "" end
  if cwd == proc.home then return "~" end
  if cwd == "/" then return "/" end
  return cwd:gsub("/+$", ""):match("[^/]+$") or ""
end
local function win_name(sid, idx, win)
  local label = win.label or ""
  if not label:match("^Window %x%x%x%x%x%x%x%x$") then return label end
  local bid, title = win.focused_block_id, ""
  for _, layer in ipairs(win.layers or {}) do
    for _, b in ipairs(layer.blocks or {}) do
      local res = rex.block.call("com.superlogical.terminal", "title", { session_id = sid, block_id = b.block_id })
      local c = res and res.title or ""
      if c:sub(1, 5) == "OC | " and #c > 5 then return c:sub(6) end
      if b.block_id == bid and c ~= "" then title = c end
    end
  end
  if title ~= "" then return title end
  local folder = bid and block_folder(sid, bid) or ""
  return "Unnamed: " .. (folder ~= "" and folder or ("#" .. idx))
end
local out = {}
local res = rex.call("session.list")
for _, s in ipairs(res and res.sessions or {}) do
  local attached = false
  local view = rex.session.view{ session_id = s.session_id }
  if view == nil then
    local _, aerr = rex.session.attach{ session_id = s.session_id }
    if aerr == nil then attached = true; view = rex.session.view{ session_id = s.session_id } end
  end
  if view ~= nil then
    for i, w in ipairs(view.windows or {}) do
      out[#out + 1] = { session_id = s.session_id, session_label = s.label, window_id = w.window_id, title = win_name(s.session_id, i, w) }
    end
  end
  if attached then rex.session.detach{ session_id = s.session_id } end
end
io.write(rex.json.encode(out))
]]

local function home_windows()
  local r = rex.exec({ find_rex_bin(), "do", "-" }, { stdin = HOME_WINDOWS_SCRIPT, timeout = 8 })
  if r == nil or not r.ok then return {} end
  return rex.json.decode(r.stdout) or {}
end

local function each_server(fn)
  fn("", rex)
  for _, host in ipairs(rex.servers() or {}) do
    fn(host, rex.server(host))
  end
end

-- Cross-host toggle target for alt+. (in-memory; tracks picker and alt+. switches).
local last_session_target = nil

local function remember_last_session(ctx, target_session_id)
  if ctx.session_id and ctx.session_id ~= target_session_id then
    last_session_target = { host = ctx.server or "__home__", session_id = ctx.session_id }
  end
end

local function select_session(ctx, host, session_id, window_id)
  local target = { session_id = session_id }
  if window_id ~= nil and window_id ~= "" then
    target.window_id = window_id
  end
  if host == "" or (host == "__home__" and ctx.server == nil) then
    rex.client.queue("session.select", target)
    remember_last_session(ctx, session_id)
    return
  end
  if host == "__home__" then
    local argv = { find_rex_bin(), "do", "session.select", "session_id=" .. session_id }
    if target.window_id then argv[#argv + 1] = "window_id=" .. target.window_id end
    local r = rex.exec(argv, { timeout = 5 })
    if r ~= nil and r.ok then
      remember_last_session(ctx, session_id)
      return
    end
    rex.client.queue("session.select", target)
    remember_last_session(ctx, session_id)
    return
  end

  local app_label = nil
  if ctx.client_id then
    local local_clients = rex.call("client.list")
    for _, c in ipairs(local_clients and local_clients.clients or {}) do
      if c.client_id == ctx.client_id and c.info then
        app_label = c.info.label
        break
      end
    end
  end

  local srv = rex.server(host)
  local remote_clients, cerr = srv.call("client.list")
  if cerr ~= nil then error(cerr, 0) end

  local remote_cid = nil
  for _, c in ipairs(remote_clients and remote_clients.clients or {}) do
    if c.info and c.info.kind == "app" then
      if app_label and c.info.label == app_label then
        remote_cid = c.client_id
        break
      end
      remote_cid = remote_cid or c.client_id
    end
  end
  if remote_cid == nil then
    error("no Rex app connected to host " .. host, 0)
  end

  local _, perr = srv.call("client.perform", {
    client_id = remote_cid,
    action    = "session.select",
    args      = target,
  })
  if perr ~= nil then error(perr, 0) end
  remember_last_session(ctx, session_id)
end

local function block_folder(srv, session_id, block_id)
  local proc = srv.block.call("com.superlogical.terminal", "process", {
    session_id = session_id,
    block_id   = block_id,
  })
  if proc == nil then return "" end
  local cwd = proc.foreground and proc.foreground.cwd or ""
  if cwd == "" then
    for _, a in ipairs(proc.ancestors or {}) do
      if a.cwd and a.cwd ~= "" then
        cwd = a.cwd
        break
      end
    end
  end
  if cwd == "" then return "" end
  if cwd == proc.home then return "~" end
  if cwd == "/" then return "/" end
  return cwd:gsub("/+$", ""):match("[^/]+$") or ""
end

local function window_name(srv, session_id, index, win)
  local label = win.label or ""
  if not label:match("^Window %x%x%x%x%x%x%x%x$") then return label end

  local bid = win.focused_block_id
  local title = ""
  for _, layer in ipairs(win.layers or {}) do
    for _, block in ipairs(layer.blocks or {}) do
      local res = srv.block.call("com.superlogical.terminal", "title", {
        session_id = session_id,
        block_id   = block.block_id,
      })
      local candidate = res and res.title or ""
      if candidate:sub(1, 5) == "OC | " and #candidate > 5 then
        return candidate:sub(6)
      end
      if block.block_id == bid and candidate ~= "" then
        title = candidate
      end
    end
  end
  if title ~= "" then return title end

  local folder = bid and block_folder(srv, session_id, bid) or ""
  return "Unnamed: " .. (folder ~= "" and folder or ("#" .. index))
end

-- Native session picker in the command palette on prefix+o (local + remote hosts).
rex.action{
  name        = "session_picker",
  title       = "Pick Session",
  description = "List Rex sessions across local and remote hosts and go to the picked one.",
  category    = "Session",
  keywords    = "session switch picker popup host",
  run         = function(ctx, args)
    local items, seen = {}, {}
    each_server(function(host, srv)
      local res = srv.call("session.list")
      if res == nil then return end
      for _, s in ipairs(res.sessions or {}) do
        if not seen[s.session_id] then
          seen[s.session_id] = true
          items[#items + 1] = {
            id       = host .. "|" .. s.session_id,
            title    = s.label,
            subtitle = host ~= "" and host or nil,
            icon     = host ~= "" and "server" or "terminal",
            detail   = (host == "" and s.session_id == ctx.session_id) and "current" or nil,
          }
        end
      end
    end)
    if ctx.server ~= nil then
      for _, s in ipairs(home_sessions()) do
        if not seen[s.session_id] then
          seen[s.session_id] = true
          items[#items + 1] = {
            id       = "__home__|" .. s.session_id,
            title    = s.label,
            subtitle = "local",
            icon     = "terminal",
          }
        end
      end
    end
    local picked = pick_from{
      title       = "Rex sessions",
      placeholder = "Filter sessions",
      items       = items,
    }
    if picked == nil then return end
    local host, session_id = picked:match("^([^|]*)|(.+)$")
    if session_id == nil then return end
    select_session(ctx, host, session_id)
  end,
}

-- Native tab picker across all sessions and hosts in the command palette on prefix+O.
rex.action{
  name        = "window_picker",
  title       = "Pick Tab",
  description = "List tabs across all local and remote Rex sessions and go to the picked one.",
  category    = "Session",
  keywords    = "tab window switch picker popup name host",
  run         = function(ctx, args)
    local items, seen = {}, {}
    each_server(function(host, srv)
      local res = srv.call("session.list")
      if res == nil then return end
      for _, s in ipairs(res.sessions or {}) do
        if not seen[s.session_id] then
          seen[s.session_id] = true
          local attached = false
          local view = srv.session.view{ session_id = s.session_id }
          if view == nil then
            local _, aerr = srv.session.attach{ session_id = s.session_id }
            if aerr == nil then
              attached = true
              view = srv.session.view{ session_id = s.session_id }
            end
          end
          if view ~= nil then
            for i, w in ipairs(view.windows or {}) do
              items[#items + 1] = {
                id       = host .. "|" .. s.session_id .. "|" .. w.window_id,
                title    = window_name(srv, s.session_id, i, w),
                subtitle = host ~= "" and (host .. " / " .. s.label) or s.label,
                icon     = host ~= "" and "server" or "terminal",
                detail   = (host == "" and s.session_id == ctx.session_id and w.window_id == view.active_window_id) and "current" or nil,
              }
            end
          end
          if attached then
            srv.session.detach{ session_id = s.session_id }
          end
        end
      end
    end)
    if ctx.server ~= nil then
      for _, w in ipairs(home_windows()) do
        if not seen[w.session_id] then
          items[#items + 1] = {
            id       = "__home__|" .. w.session_id .. "|" .. w.window_id,
            title    = w.title,
            subtitle = "local / " .. w.session_label,
            icon     = "terminal",
          }
        end
      end
    end
    local picked = pick_from{
      title       = "Rex tabs",
      placeholder = "Filter tabs",
      items       = items,
    }
    if picked == nil then return end
    local host, session_id, window_id = picked:match("^([^|]*)|([^|]+)|(.+)$")
    if session_id == nil then return end
    select_session(ctx, host, session_id, window_id)
  end,
}

-- Go to a tab by its position in the current session, like Herdr prefix+1..9.
-- client.tab.goto counts tabs in the app's whole tab list, across sessions.
rex.action{
  name        = "goto_session_tab",
  title       = "Go to Tab of Current Session",
  description = "Show the tab at a position in the current session. Tabs count from 1.",
  category    = "Session",
  keywords    = "tab window select number index jump go session",
  args        = { index = "integer" },
  run         = function(ctx, args)
    local view, err = rex.session.view{}
    if err ~= nil then error(err, 0) end
    local window = (view.windows or {})[args.index]
    if window == nil then return end
    -- The app does not follow session.focus_window, so ask the app itself.
    rex.client.queue("session.select", {
      session_id = view.session_id,
      window_id  = window.window_id,
    })
  end,
}

-- Toggle to the last session or the last tab, like tmux "switch-client -l"
-- and "last-window". The app has only client.navigate.back, which steps
-- through panes, so ask the server's focus history with a filter instead.
local function go_back(filter)
  local view, err = rex.session.view{}
  if err ~= nil then error(err, 0) end
  local found, err = rex.call("focus_history.reverse", filter(view))
  if err ~= nil then error(err, 0) end
  if not found.reversed then return end
  -- The app does not follow a focus change on the server, so ask the app itself.
  rex.client.queue("session.select", {
    session_id = found.session_id,
    window_id  = found.window_id,
  })
end

rex.action{
  name        = "last_session",
  title       = "Go to Last Session",
  description = "Show the session you were in before this one. Use it again to return.",
  category    = "Session",
  keywords    = "session history recent toggle alternate last previous",
  run         = function(ctx, args)
    if last_session_target ~= nil and last_session_target.session_id ~= ctx.session_id then
      local target = last_session_target
      select_session(ctx, target.host, target.session_id)
      return
    end
    go_back(function(view) return { not_session_id = view.session_id } end)
  end,
}

rex.action{
  name        = "last_tab",
  title       = "Go to Last Tab of Current Session",
  description = "Show the tab of this session you were in before this one. Use it again to return.",
  category    = "Session",
  keywords    = "tab window history recent toggle alternate last previous",
  run         = function(ctx, args)
    go_back(function(view)
      return { session_id = view.session_id, not_window_id = view.active_window_id }
    end)
  end,
}

-- Rex defaults changed by user decision
rex.bind("cmd+k", "com.superlogical.terminal.clear")
rex.bind("ctrl+space>o", "session_picker")
rex.bind("ctrl+space>shift+o", "window_picker")
rex.bind("ctrl+space>shift+c", "pane.new_floating")
rex.bind("alt+v", "pane.copy_mode.enter")
-- tmux:47,50 and herdr:71,77 toggle to the last session and the last tab
rex.bind("alt+.", "last_session")
rex.bind("alt+,", "last_tab")

-- tmux (~/.config/tmux/tmux.conf)
rex.bind("ctrl+space>r", "client.config.reload")
rex.bind("ctrl+space>ctrl+space", "pane.send_key", { key = "ctrl+space" })
rex.bind("ctrl+space>up", "pane.resize", { amount = 5, direction = "up" })
rex.bind("ctrl+space>down", "pane.resize", { amount = 5, direction = "down" })
rex.bind("ctrl+space>left", "pane.resize", { amount = 5, direction = "left" })
rex.bind("ctrl+space>right", "pane.resize", { amount = 5, direction = "right" })
rex.bind("ctrl+space>ctrl+g", "pane.split", { direction = "down" })
-- tmux:158 and herdr:21 bind the same key to the same action
rex.bind("ctrl+space>shift+'", "pane.split", { direction = "down" })
-- tmux:159 and herdr:22 bind the same key to the same action
rex.bind("ctrl+space>shift+5", "pane.split", { direction = "right" })

-- Herdr (~/.config/herdr/config.toml)
rex.bind("ctrl+space>n", "client.tab.next")
rex.bind("ctrl+space>p", "client.tab.previous")
rex.bind("ctrl+space>1", "goto_session_tab", { index = 1 })
rex.bind("ctrl+space>2", "goto_session_tab", { index = 2 })
rex.bind("ctrl+space>3", "goto_session_tab", { index = 3 })
rex.bind("ctrl+space>4", "goto_session_tab", { index = 4 })
rex.bind("ctrl+space>5", "goto_session_tab", { index = 5 })
rex.bind("ctrl+space>6", "goto_session_tab", { index = 6 })
rex.bind("ctrl+space>7", "goto_session_tab", { index = 7 })
rex.bind("ctrl+space>8", "goto_session_tab", { index = 8 })
rex.bind("ctrl+space>9", "goto_session_tab", { index = 9 })
rex.bind("ctrl+space>x", "pane.close")
rex.bind("ctrl+space>z", "pane.zoom")
rex.bind("ctrl+space>h", "pane.focus", { direction = "left" })
rex.bind("ctrl+space>j", "pane.focus", { direction = "down" })
rex.bind("ctrl+space>k", "pane.focus", { direction = "up" })
rex.bind("ctrl+space>l", "pane.focus", { direction = "right" })

-- Herdr [[keys.command]] keys, mapped to the closest Rex action by user decision
-- (no Neovim passthrough, no project-named tab)
rex.bind("ctrl+h", "pane.focus", { direction = "left" })
rex.bind("ctrl+j", "pane.focus", { direction = "down" })
rex.bind("ctrl+k", "pane.focus", { direction = "up" })
rex.bind("ctrl+l", "pane.focus", { direction = "right" })
rex.bind("ctrl+space>c", "client.tab.new")
