-- Optional hand-picked colours, for fluids whose prototypes share one colour.
local OVERRIDE = {
  -- ["molten-iron"] = { r = 0.95, g = 0.45, b = 0.25, a = 1 },
}

-- Pipe art for each set of connected sides: north = 1, east = 2, south = 4, west = 8.
local SHAPES = {
  [0] = "straight_vertical_single",
  "ending_up", "ending_right", "corner_up_right", "ending_down", "straight_vertical", "corner_down_right", "t_right",
  "ending_left", "corner_up_left", "straight_horizontal", "t_up", "corner_down_left", "t_left", "t_down", "cross",
}

local function rgb(c)
  local r, g, b = c.r or c[1] or 0, c.g or c[2] or 0, c.b or c[3] or 0
  if r > 1 or g > 1 or b > 1 then r, g, b = r / 255, g / 255, b / 255 end
  return r, g, b
end

-- The rule documented for FluidPrototype::visualization_color, except that near-black
-- fluids stay dark. The plain rule would give crude oil and steam the same light grey.
local function tint_for(fluid)
  if OVERRIDE[fluid.name] then return OVERRIDE[fluid.name] end
  if fluid.visualization_color then
    local r, g, b = rgb(fluid.visualization_color)
    return { r = r, g = g, b = b, a = 1 }
  end
  local r, g, b = rgb(fluid.base_color)
  local max = math.max(r, g, b)
  if max < 0.05 then return { r = 0.25, g = 0.25, b = 0.25, a = 1 } end
  local function channel(c) return 0.8 * (1 - 0.9 * (1 - c / max)) end
  return { r = channel(r), g = channel(g), b = channel(b), a = 1 }
end

local sprites = {}
local function add_sprite(name, picture)
  local sprite = table.deepcopy(picture)
  sprite.type = "sprite"
  sprite.name = name
  sprites[#sprites + 1] = sprite
end

local pipe = data.raw.pipe["pipe"].pictures
for mask, shape in pairs(SHAPES) do add_sprite("app-pipe-" .. mask, pipe[shape]) end

-- Copies the layers of a picture, without shadows, into a list.
local function add_layers(list, picture, shift)
  for _, layer in ipairs(picture.layers or { picture }) do
    if not layer.draw_as_shadow then
      layer = table.deepcopy(layer)
      layer.shift = util.add_shift(layer.shift, shift)
      list[#list + 1] = layer
    end
  end
end

-- The game draws a cap on every port that nothing is connected to. For each set of connected ports
-- (first port = 1, second = 2, third = 4, ...) this adds a sprite of the entity, and one of the caps
-- on the other ports. Caps on north ports are behind the entity, so they are part of its sprite.
local SIDES = { "north", "east", "south", "west" }
local STEP = { { 0, -1 }, { 1, 0 }, { 0, 1 }, { -1, 0 } }
local BACK = -1 / 64 -- undoes ABOVE_CAPS in control.lua
local has_caps = {}
local function add_capped_sprites(name, picture, turns, fluid_box)
  local covers, ports = fluid_box.pipe_covers or {}, {}
  for _, c in ipairs(fluid_box.pipe_connections) do
    if (c.connection_type or "normal") == "normal" then
      local side = (c.direction / 4 + turns) % 4 + 1
      local x, y = c.position[1] or c.position.x, c.position[2] or c.position.y
      for _ = 1, turns do x, y = -y, x end
      ports[#ports + 1] = { cap = covers[SIDES[side]], shift = { x + STEP[side][1], y + STEP[side][2] }, behind = side == 1 }
    end
  end
  for mask = 0, 2 ^ #ports - 1 do
    local body, caps = {}, {}
    for i, port in ipairs(ports) do
      if port.cap and math.floor(mask / 2 ^ (i - 1)) % 2 == 0 then
        if port.behind then
          add_layers(body, port.cap, port.shift)
        else
          add_layers(caps, port.cap, { port.shift[1], port.shift[2] + BACK })
        end
      end
    end
    add_layers(body, picture, { 0, 0 })
    local sprite = name .. "-" .. turns .. "-" .. mask
    add_sprite(sprite, { layers = body })
    if caps[1] then
      add_sprite(sprite .. "-caps", { layers = caps })
      has_caps[sprite] = true
    end
  end
end

local underground = data.raw["pipe-to-ground"]["pipe-to-ground"]
for i, side in ipairs(SIDES) do
  add_capped_sprites("app-pipe-to-ground", underground.pictures[side], i - 1, underground.fluid_box)
end
-- Tanks have one picture for north and south and one for east and west, side by side in each sheet.
local tank_prototype = data.raw["storage-tank"]["storage-tank"]
local tank = tank_prototype.pictures.picture
local sheets = tank.sheets or { tank.sheet }
for i, side in ipairs { "north", "east" } do
  local picture = tank[side] or tank
  if sheets[1] then
    picture = { layers = {} }
    for _, sheet in ipairs(sheets) do
      local layer = table.deepcopy(sheet)
      local width = layer.width or type(layer.size) == "table" and layer.size[1] or layer.size
      layer.x = (layer.x or 0) + width * ((i - 1) % (layer.frames or 4))
      layer.frames = nil
      table.insert(picture.layers, layer)
    end
  end
  add_capped_sprites("app-storage-tank", picture, i - 1, tank_prototype.fluid_box)
end
data:extend(sprites)

local tints = {}
for name, fluid in pairs(data.raw.fluid) do
  if fluid.base_color and not fluid.parameter then tints[name] = tint_for(fluid) end
end
data:extend({ { type = "mod-data", name = "app-tints", data_type = "app-tints", data = { tints = tints, caps = has_caps } } })
