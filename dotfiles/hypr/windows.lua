local remembered = {}

local function area(monitor)
  local width = math.floor(monitor.width / monitor.scale)
  local height = math.floor(monitor.height / monitor.scale)
  if (monitor.transform or 0) % 2 == 1 then width, height = height, width end
  local r = monitor.reserved or {}
  return {
    x = monitor.x + (r.left or 0),
    y = monitor.y + (r.top or 0),
    width = math.max(1, width - (r.left or 0) - (r.right or 0)),
    height = math.max(1, height - (r.top or 0) - (r.bottom or 0)),
  }
end

local function clamp(value, low, high)
  return math.max(low, math.min(value, high))
end

hl.on("window.close", function(window)
  local address = window and window.address
  if address then remembered[address] = nil end
end)

local function toggle_floating(reset)
  local window = hl.get_active_window()
  if not window then return end
  local monitor = window.monitor or hl.get_active_monitor()
  if not monitor then return end
  local bounds = area(monitor)
  local key = window.address

  if reset then remembered[key] = nil end

  if window.floating and not reset then
    remembered[key] = {
      width = window.size.x, height = window.size.y,
      x = window.at.x - bounds.x, y = window.at.y - bounds.y,
    }
    hl.dispatch(hl.dsp.window.float({ action = "unset", window = window }))
    return
  end

  local saved = remembered[key]
  local margin = math.max(2, tonumber(hl.get_config("general.border_size")) or 2)
  local availableWidth = math.max(1, bounds.width - 2 * margin)
  local availableHeight = math.max(1, bounds.height - 2 * margin)
  local width = math.floor(math.min(saved and saved.width or bounds.width * 0.60, availableWidth))
  local height = math.floor(math.min(saved and saved.height or bounds.height * 0.65, availableHeight))
  local x = saved and clamp(saved.x, margin, bounds.width - width - margin) or math.floor((bounds.width - width) / 2)
  local y = saved and clamp(saved.y, margin, bounds.height - height - margin) or math.floor((bounds.height - height) / 2)

  hl.dispatch(hl.dsp.window.float({ action = "set", window = window }))
  hl.dispatch(hl.dsp.window.resize({ x = width, y = height, relative = false, window = window }))
  hl.dispatch(hl.dsp.window.move({ x = bounds.x + x, y = bounds.y + y, relative = false, window = window }))
end

o.rebind("SUPER + T", "Toggle floating/tiling (remember size and position)", function()
  toggle_floating(false)
end)

local window_directions = {
  { "H", "l", "left", -25, 0 },
  { "J", "d", "down", 0, 25 },
  { "K", "u", "up", 0, -25 },
  { "L", "r", "right", 25, 0 },
}

o.bind("SUPER + R", "Resize mode: HJKL; Shift larger steps; R resets floating geometry; Esc/Enter exits", hl.dsp.submap("resize"))
hl.define_submap("resize", function()
  o.bind("R", "Reset floating geometry and exit", function()
    toggle_floating(true)
    hl.dispatch(hl.dsp.submap("reset"))
  end)
  for _, entry in ipairs(window_directions) do
    o.bind(entry[1], "Resize window " .. entry[3], hl.dsp.window.resize({ x = entry[4], y = entry[5], relative = true }), { repeating = true })
    o.bind("SHIFT + " .. entry[1], "Resize window " .. entry[3] .. " (large step)", hl.dsp.window.resize({ x = entry[4] * 4, y = entry[5] * 4, relative = true }), { repeating = true })
  end
  o.bind("Escape", "Exit resize mode", hl.dsp.submap("reset"))
  o.bind("Return", "Exit resize mode", hl.dsp.submap("reset"))
end)

o.rebind("SUPER + TAB", "Next window in group", hl.dsp.group.next())
o.rebind("SUPER + SHIFT + TAB", "Previous window in group", hl.dsp.group.prev())

for _, keys in ipairs({ "SUPER + ALT + TAB", "SUPER + ALT + SHIFT + TAB", "SUPER + ALT + G", "SUPER + ALT + LEFT", "SUPER + ALT + RIGHT", "SUPER + ALT + UP", "SUPER + ALT + DOWN" }) do
  hl.unbind(keys)
end

o.bind("SUPER + B", "Group mode: HJKL joins; U extracts; Shift+H/L reorders tabs; Esc/Enter exits", hl.dsp.submap("group"))
hl.define_submap("group", function()
  o.bind("SHIFT + H", "Group mode: move tab left (stay in mode)", hl.dsp.group.move_window({ forward = false }))
  o.bind("SHIFT + L", "Group mode: move tab right (stay in mode)", hl.dsp.group.move_window({ forward = true }))
  for _, entry in ipairs(window_directions) do
    local direction = entry[2]
    o.bind(entry[1], "Group mode: join group " .. entry[3] .. " and exit", function()
      hl.dispatch(hl.dsp.window.move({ into_group = direction }))
      hl.dispatch(hl.dsp.submap("reset"))
    end)
  end
  o.bind("U", "Group mode: extract window and exit", function()
    hl.dispatch(hl.dsp.window.move({ out_of_group = true }))
    hl.dispatch(hl.dsp.submap("reset"))
  end)
  o.bind("Escape", "Exit group mode", hl.dsp.submap("reset"))
  o.bind("Return", "Exit group mode", hl.dsp.submap("reset"))
end)
