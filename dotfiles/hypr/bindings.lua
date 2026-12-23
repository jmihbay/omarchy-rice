-- Vim navigation. Physical Alt is mapped to SUPER in input.lua.
-- Preserve the default arrow bindings as alternatives.
o.bind("SUPER + CTRL + J", "Toggle window split", hl.dsp.layout("togglesplit"))
o.bind("SUPER + D", "Keybindings", "omarchy-menu-keybindings")
o.bind("SUPER + semicolon", "Cycle workspace layout", "omarchy-hyprland-workspace-layout-toggle")
o.bind("SUPER + SHIFT + semicolon", "Cycle workspace layout back", "omarchy-hyprland-workspace-layout-toggle back")
hl.unbind("SUPER + ALT + L")

local vim_directions = {
  { "H", "l", "left" },
  { "J", "d", "down" },
  { "K", "u", "up" },
  { "L", "r", "right" },
}
for _, entry in ipairs(vim_directions) do
  o.rebind("SUPER + " .. entry[1], "Focus window " .. entry[3], hl.dsp.focus({ direction = entry[2] }))
  o.rebind("SUPER + SHIFT + " .. entry[1], "Swap window " .. entry[3], hl.dsp.window.swap({ direction = entry[2] }))
end

-- Physical Win is ALT; reserve Win+Space for switching input language.
o.rebind("ALT + SPACE", "Switch input language", "omarchy-input-method cycle", { locked = true })
-- Both physical Shifts toggle dictation. Track actual XKB key states:
-- LFSH=50, RTSH=62; a generic SHIFT modifier also matches a single Shift.
local dictation_shift_down = { [50] = false, [62] = false }
local dictation_shift_latched = false
hl.on("input.keyboard.key", function(keycode, timestamp, state)
  if dictation_shift_down[keycode] == nil then return end
  if state == 0 then
    dictation_shift_down[keycode] = false
    dictation_shift_latched = false
  elseif state == 1 then
    dictation_shift_down[keycode] = true
    if dictation_shift_down[50] and dictation_shift_down[62] and not dictation_shift_latched then
      dictation_shift_latched = true
      hl.exec_cmd("omarchy-dictation toggle")
    end
  end
end)
