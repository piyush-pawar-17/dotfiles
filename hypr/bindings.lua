-- Keep only your personal keybinding overrides here. Add new bindings with
-- o.bind or replace defaults with o.rebind.

-- See current bindings and descriptions:
--   omarchy menu keybindings --print

-- To disable every Omarchy default binding, set this in
-- ~/.config/hypr/hyprland.lua before require("default.hypr.omarchy"), then add
-- only the bindings you want below:
--   omarchy_default_bindings = false

-- To disable all preinstalled app/webapp bindings, set:
--   omarchy_preinstalled_bindings = false

-- Add a new binding.
-- o.bind("SUPER + SHIFT + R", "SSH", "alacritty -e ssh your-server")

-- Change an existing binding. o.rebind takes the same arguments as o.bind.
-- This example replaces the default file manager with Flea.
-- o.rebind("SUPER + SHIFT + F", "File manager", { launch = "flea" })

-- Disable a default binding without replacing it.
-- hl.unbind("SUPER + SHIFT + B")

-- Logitech MX Keys examples:
-- o.bind("SUPER + H", nil, "voxtype record toggle")
-- o.bind("SUPER + PERIOD", nil, { panel = "omarchy.emojis" })

-- Volume keys step by 2% instead of the default 5% (Alt + key still steps by 1%).
o.rebind("XF86AudioRaiseVolume", "Volume up", "omarchy-audio-output-volume +2", { locked = true, repeating = true })
o.rebind("XF86AudioLowerVolume", "Volume down", "omarchy-audio-output-volume -2", { locked = true, repeating = true })

-- Closing the lid keeps the session unlocked (was: omarchy-system-lid-close, which
-- locked). It also turns off the built-in keyboard: the closed lid presses its keys,
-- and those held keys stopped Shift and Backspace on the external keyboard from
-- registering. Opening the lid turns it back on, then runs Omarchy's usual wake.
local internal_kbd = "at-translated-set-2-keyboard"
local function kbd(enabled)
  return "hyprctl eval 'hl.device({ name = \"" .. internal_kbd .. "\", enabled = " .. enabled .. " })'"
end
for _, sw in ipairs({ "Lid Switch", "Apple SMC power/lid events", "cros_ec_buttons" }) do
  o.rebind("switch:on:" .. sw, nil, kbd("false") .. "; omarchy-hyprland-monitor-clamshell", { locked = true })
  o.rebind("switch:off:" .. sw, nil, kbd("true") .. "; omarchy-system-lid-open", { locked = true })
end
