data:extend({
  { type = "int-setting", name = "app-checks", setting_type = "runtime-global",
    default_value = 10, minimum_value = 1, maximum_value = 200, order = "a" },
  { type = "int-setting", name = "app-budget", setting_type = "runtime-global",
    default_value = 50, minimum_value = 1, maximum_value = 500, order = "b" },
  { type = "int-setting", name = "app-empty-wait", setting_type = "runtime-global",
    default_value = 3, minimum_value = 0, maximum_value = 600, order = "c" },
  { type = "bool-setting", name = "app-tanks", setting_type = "runtime-global",
    default_value = false, order = "d" },
})
