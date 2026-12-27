hl.window_rule({
  match = { float = false, workspace = "w[tv1]" },
  border_size = 0,
})

-- Omarchy draws titlebars only while floating.
if hl.plugin and hl.plugin.hyprbars then
  hl.window_rule({ match = { tag = "terminal" }, ["hyprbars:no_bar"] = true })
end
