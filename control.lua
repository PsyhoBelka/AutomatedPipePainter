local DATA = prototypes.mod_data["app-tints"].data
local TINTS = DATA.tints -- fluid name -> colour
local CAPS = DATA.caps   -- names of the sprites that need a second one, for the caps on unused ports
local PIPE, UNDERGROUND, TANK = "pipe", "pipe-to-ground", "storage-tank"
-- The entities that are painted. Everything else that holds fluid is a "machine".
local PAINTED = { [PIPE] = true, [UNDERGROUND] = true, [TANK] = settings.global["app-tanks"].value }
local LAYER = "object"
-- Entities in one layer are drawn from top to bottom. The paint is level with its entity, which puts it
-- under the circuit connector, but also under the caps on unused ports. So the paint of the caps is a
-- sprite of its own that goes slightly lower. It is shifted back.
local ABOVE_CAPS = { 0, 1 / 64 }

local CHECK_EVERY = 15                                    -- ticks between checks
local checks = settings.global["app-checks"].value        -- segments per check
local budget = settings.global["app-budget"].value        -- pipes per tick while working
local empty_wait = settings.global["app-empty-wait"].value * 60 -- ticks a segment must be empty to lose its paint

-- Queues ---------------------------------------------------------------------

local function new_queue() return { first = 1, last = 0 } end
local function push(q, v) q.last = q.last + 1; q[q.last] = v end
local function pop(q)
  if q.first > q.last then return end
  local v = q[q.first]
  q[q.first] = nil
  q.first = q.first + 1
  return v
end
local function is_empty(q) return q.first > q.last end

local function reset()
  rendering.clear(script.mod_name)
  -- What is drawn on each pipe, by unit number. Plain ids and names in flat tables, because
  -- thousands of small tables or game objects would make Lua garbage collection expensive.
  storage.drawn = {}          -- render object id
  storage.caps = {}           -- render object id of the caps, if there are any
  storage.color = {}          -- fluid name
  storage.shape = {}          -- sprite name
  storage.watch = {}          -- array of entries: { entity, box, id, painted, seen, empty, mixed, job, ... }
  storage.by_id = {}          -- segment id -> entry
  storage.cursor = 0
  storage.touch = new_queue() -- single entities to look at: { entity, box, painted, mixed, ... }
  storage.jobs = new_queue()  -- segments to repaint
  storage.unsettled = nil     -- checks left until duplicate entries are ruled out
end

local work
local function has_work() return not (is_empty(storage.touch) and is_empty(storage.jobs)) end
local function wake() script.on_event(defines.events.on_tick, work) end

-- Painting -------------------------------------------------------------------

-- Which ports are connected. Those of a pipe are always listed as north, east, south, west;
-- those of underground pipes and tanks turn with the entity. Pipes connect to ghosts, the others
-- keep their cap there.
local function sprite_for(e, connections)
  local mask, bit, is_pipe = 0, 1, e.name == PIPE
  for _, c in ipairs(connections) do
    if c.connection_type == "normal" then
      if c.target and (is_pipe or c.target.type ~= "entity-ghost") then mask = mask + bit end
      bit = bit * 2
    end
  end
  if is_pipe then return "app-pipe-" .. mask end
  return "app-" .. e.name .. "-" .. e.direction / 4 .. "-" .. mask
end

local function forget(id)
  storage.drawn[id], storage.caps[id], storage.color[id], storage.shape[id] = nil, nil, nil, nil
end

local function object_in(list, id) return list[id] and rendering.get_object_by_id(list[id]) end

local function erase(id)
  local body, caps = object_in(storage.drawn, id), object_in(storage.caps, id)
  if body then body.destroy() end
  if caps then caps.destroy() end
  forget(id)
end

local function draw(e, sprite, tint, offset)
  return rendering.draw_sprite {
    sprite = sprite, tint = tint, surface = e.surface, render_layer = LAYER, target = { entity = e, offset = offset },
  }.id
end

-- Without a fluid the pipe loses its paint.
-- Pass the connections only if the shape may have changed: asking for them is the slowest call.
local function paint(e, fluid, connections)
  local tint = TINTS[fluid]
  local id = e.unit_number
  if not tint then erase(id) return end
  local sprite = not connections and storage.shape[id] or sprite_for(e, connections or e.get_fluid_box_pipe_connections(1))
  local new_shape, new_color = storage.shape[id] ~= sprite, storage.color[id] ~= fluid
  if not (new_shape or new_color) then return end
  local body, caps = object_in(storage.drawn, id), object_in(storage.caps, id)
  if body then
    if new_shape then body.sprite = sprite end
    if new_color then body.color = tint end
  else
    storage.drawn[id] = draw(e, sprite, tint)
  end
  if not CAPS[sprite] then
    if caps then caps.destroy() end
    storage.caps[id] = nil
  elseif caps then
    if new_shape then caps.sprite = sprite .. "-caps" end
    if new_color then caps.color = tint end
  else
    storage.caps[id] = draw(e, sprite .. "-caps", tint, ABOVE_CAPS)
  end
  storage.shape[id], storage.color[id] = sprite, fluid
end

-- Draws a painted pipe again after something next to it changed.
local function reshape(e)
  local fluid = PAINTED[e.name] and storage.color[e.unit_number]
  if fluid then paint(e, fluid, e.get_fluid_box_pipe_connections(1)) end
end
-- Pipes and tanks always have a segment. A machine can lose its fluid box when its recipe changes.
local function has_segment(e, box)
  return PAINTED[e.name] or (box <= e.fluids_count and e.has_fluid_segment(box))
end

-- Entries (one per fluid segment) --------------------------------------------

-- Chooses the pipe (or machine) through which the entry watches its segment.
local function look_through(entry, e, box)
  entry.entity, entry.box, entry.machine = e, box, not PAINTED[e.name]
  entry.surface, entry.position = e.surface_index, e.position
end

local function set_id(entry, id)
  if entry.id ~= id then
    if entry.id and storage.by_id[entry.id] == entry then storage.by_id[entry.id] = nil end
    entry.id = id
  end
  if not storage.by_id[id] then storage.by_id[id] = entry end
end

local function painted_names() return { PIPE, UNDERGROUND, PAINTED[TANK] and TANK or nil } end

local function drop(index)
  local watch = storage.watch
  local entry = watch[index]
  if storage.by_id[entry.id] == entry then storage.by_id[entry.id] = nil end
  watch[index] = watch[#watch]
  watch[#watch] = nil
end

-- The live entry for a segment. After a split the old id may stay with one half while
-- the entry's pipe is in the other, so the entry is checked rather than trusted.
local function find_entry(id)
  local entry = storage.by_id[id]
  if not entry then return end
  if not entry.dead then
    local e = entry.entity
    if e.valid then
      local actual = has_segment(e, entry.box) and e.get_fluid_segment_id(entry.box)
      if actual == id then return entry end
      if actual then set_id(entry, actual) end
    elseif not entry.job then
      return entry -- its pipe was removed: the caller supplies a new one
    end
  end
  storage.by_id[id] = nil
end

-- Paints the segment, or removes its paint if fluid is nil.
local function start_job(entry, fluid)
  entry.painted, entry.seen, entry.mixed, entry.job = fluid, nil, nil, true
  local job = { entry = entry, id = entry.id, fluid = fluid, queue = new_queue(), visited = {}, pipes = 0 }
  job.visited[entry.entity.unit_number * 64 + entry.box] = true
  push(job.queue, { entity = entry.entity, box = entry.box })
  push(storage.jobs, job)
  wake()
end

-- Returns true if the entry was dropped.
local function check(index)
  local entry = storage.watch[index]
  if entry.job then return end
  local e, box = entry.entity, entry.box
  if entry.dead or not e.valid or (entry.machine and not has_segment(e, box)) then
    drop(index)
    local surface = not e.valid and game.get_surface(entry.surface)
    if surface then -- the pipe that replaced it, if any, inherits what was left to do
      for _, pipe in pairs(surface.find_entities_filtered { name = painted_names(), position = entry.position }) do
        push(storage.touch, { entity = pipe, box = 1, painted = entry.painted, mixed = true })
        wake()
      end
    end
    return true
  end

  local id = e.get_fluid_segment_id(box)
  set_id(entry, id)
  if storage.by_id[id] ~= entry then
    local owner = find_entry(id)
    if owner then -- two segments were joined
      if entry.mixed or owner.painted ~= entry.painted then owner.mixed = true end
      owner.painted = owner.painted or entry.painted
      if not owner.entity.valid then look_through(owner, e, box) end
      drop(index)
      return true
    end
    storage.by_id[id] = entry
  end

  local fluid = e.get_fluid_segment_fluid(box)
  local name = fluid and fluid.name
  if name then entry.empty = nil end
  if name == entry.painted and not entry.mixed then entry.seen, entry.empty = nil, nil return end
  if not name then -- wait, so that pipes do not flash when flow is uneven
    entry.empty = entry.empty or game.tick
    if game.tick - entry.empty < empty_wait then return end
  elseif entry.painted and name ~= entry.painted and entry.seen ~= name then
    entry.seen = name -- a change must be seen twice in a row
    return
  end
  start_job(entry, name)
end

local function on_check()
  local watch = storage.watch
  local count = math.min(checks, #watch)
  -- After building, or removing something from an unknown segment, two entries may cover one
  -- segment until each was checked once. Entries being walked are not checked, so a round
  -- only counts while no work is queued.
  if storage.unsettled then
    storage.unsettled = has_work() and #watch or storage.unsettled - count
    if storage.unsettled < 0 or #watch == 0 then storage.unsettled = nil end
  end
  for _ = 1, count do
    if #watch == 0 then return end
    local i = storage.cursor + 1
    if i > #watch then i = 1 end
    storage.cursor = check(i) and i - 1 or i
  end
end

-- Work: single entities first, then segment walks ----------------------------

local reach = 1 -- the longest underground pipe connection, in tiles
for _, p in pairs(prototypes.get_entity_filtered { { filter = "type", type = "pipe-to-ground" } }) do
  for _, c in pairs(p.fluidbox_prototypes[1].pipe_connections) do
    reach = math.max(reach, c.max_underground_distance or 0)
  end
end

-- For changes that may have cut connections without a removal event. The lost connections
-- can no longer be asked for, so this looks at every pipe they could have led to.
local function look_around(e, built)
  -- A pipe cut off from a segment that was not evenly painted does not speak for its new segment.
  local mixed = storage.unsettled ~= nil or not is_empty(storage.jobs)
  storage.unsettled = #storage.watch
  local box = e.bounding_box
  local x1, y1, x2, y2 = box.left_top.x, box.left_top.y, box.right_bottom.x, box.right_bottom.y
  if not built then -- it may have turned: include the sides it had before
    local x, y, half = (x1 + x2) / 2, (y1 + y2) / 2, math.max(x2 - x1, y2 - y1) / 2 + 0.5
    x1, y1, x2, y2 = x - half, y - half, x + half, y + half
  end
  local surface = e.surface
  local function add(kind, dx, dy, name)
    for _, pipe in pairs(surface.find_entities_filtered {
      type = kind, name = name, area = { { x1 - dx, y1 - dy }, { x2 + dx, y2 + dy } },
    }) do
      if pipe ~= e or not built then
        push(storage.touch, { entity = pipe, box = 1, painted = storage.color[pipe.unit_number], mixed = mixed, unsure = true })
      end
    end
  end
  -- A new pipe connects to all its neighbours, so it can only have cut underground connections.
  if not (built and e.type == "pipe") then
    add({ "pipe", "pipe-to-ground" }, 0.8, 0.8)
    if PAINTED[TANK] then add("storage-tank", 0.8, 0.8, TANK) end
  end
  add("pipe-to-ground", reach, 0)
  add("pipe-to-ground", 0, reach)
end
local function touch(node)
  local e, box = node.entity, node.box
  if not e.valid or box > e.fluids_count then return end
  local is_pipe = PAINTED[e.name]
  if node.built then
    local connections = e.get_fluid_box_pipe_connections(box) or {} -- nil for internal fluid boxes
    local nearby
    for _, c in pairs(connections) do
      if c.target and c.target.valid then
        reshape(c.target)
        nearby = nearby or PAINTED[c.target.name] and storage.color[c.target.unit_number]
        node.unsure = true -- if this segment has no entry yet, the other pipes may need paint too
      end
    end
    if not is_pipe then return end -- the pipes next to it have entries of their own
    local entry = find_entry(e.get_fluid_segment_id(box))
    local fluid = e.get_fluid_segment_fluid(box)
    if fluid then node.painted = fluid.name
    elseif entry then node.painted = entry.painted
    else node.painted = nearby end
    if node.painted then paint(e, node.painted, connections) end
  else
    if not has_segment(e, box) then return end
    reshape(e)
  end

  local id = e.get_fluid_segment_id(box)
  local entry = find_entry(id)
  if not entry then
    entry = { painted = node.painted, mixed = node.mixed or node.unsure }
    look_through(entry, e, box)
    storage.watch[#storage.watch + 1] = entry
  else
    if node.mixed or node.painted ~= entry.painted then entry.mixed = true end
    entry.painted = entry.painted or node.painted
    if not entry.entity.valid or entry.machine and is_pipe then look_through(entry, e, box) end
  end
  if storage.unsettled or entry.mixed then storage.unsettled = #storage.watch end
  set_id(entry, id)
end

local function step(job)
  local entry = job.entry
  local node = pop(job.queue)
  if not node then
    entry.job = nil
    if job.torn then entry.mixed = true end    -- something changed underneath: walk again
    if job.pipes == 0 and entry.machine and not job.torn then entry.dead = true end -- nothing to paint in this segment
    pop(storage.jobs)
    return
  end
  local e, box, visited = node.entity, node.box, job.visited
  if not e.valid or not has_segment(e, box) then job.torn = true return end

  -- Paint only this segment: a part that was split off has its own entry. The walk still goes
  -- through foreign pipes, because pipes with fluids that cannot mix stay connected.
  local id = e.get_fluid_segment_id(box)
  if id ~= job.id then
    local watched, before = entry.entity, job.id
    if watched.valid and has_segment(watched, entry.box) then
      job.id = watched.get_fluid_segment_id(entry.box)
    else
      look_through(entry, e, box)
      job.id = id
    end
    set_id(entry, job.id)
    if job.id ~= before then job.torn = true end
  end

  for _, n in pairs(e.get_fluid_box_neighbours(box) or {}) do
    local target, index = n.entity, n.index
    local key = target.unit_number * 64 + index
    if not visited[key] and target.has_fluid_segment(index) then
      visited[key] = true
      push(job.queue, { entity = target, box = index })
    end
  end

  if id == job.id and PAINTED[e.name] then
    job.pipes = job.pipes + 1
    paint(e, job.fluid)
    if entry.machine then look_through(entry, e, box) end
  end
end

function work()
  for _ = 1, budget do
    local node = pop(storage.touch)
    if node then
      touch(node)
    elseif not is_empty(storage.jobs) then
      step(storage.jobs[storage.jobs.first])
    else
      break
    end
  end
  if not has_work() then script.on_event(defines.events.on_tick, nil) end
end

-- Events ---------------------------------------------------------------------

local function on_built(event)
  local e = event.destination or event.entity
  -- It may have replaced another pipe. Not queued, because it can be gone again before its turn.
  if e.fluids_count > 0 then look_around(e, true) end
  for box = 1, e.fluids_count do
    push(storage.touch, { entity = e, box = box, built = true })
  end
  if has_work() then wake() end
end

local function on_removed(event)
  local e = event.entity
  forget(e.unit_number)
  for box = 1, e.fluids_count do
    -- The parts left over inherit what is known about this segment. If that is not
    -- certain (possible duplicates, unknown segment or unfinished walk), they are walked once.
    -- The fluid boxes of most machines have no segment: the pipes next to them only change shape.
    local segment = e.has_fluid_segment(box)
    local entry = segment and find_entry(e.get_fluid_segment_id(box))
    local mixed = segment and (storage.unsettled ~= nil or not entry or entry.job or entry.mixed)
    for _, c in pairs(e.get_fluid_box_pipe_connections(box) or {}) do
      local target, index = c.target, c.target_fluidbox_index
      if target and index then
        local painted = entry and entry.painted
        if not segment then painted = storage.color[target.unit_number] end
        push(storage.touch, { entity = target, box = index, painted = painted, mixed = mixed })
      end
    end
  end
  if has_work() then wake() end
end

local FLUID_TYPES = { "pipe", "pipe-to-ground", "infinity-pipe", "storage-tank", "pump", "valve", "offshore-pump",
  "assembling-machine", "furnace", "rocket-silo", "boiler", "generator", "mining-drill", "fluid-turret", "thruster",
  "fusion-reactor", "fusion-generator" }
local FILTER, IS_FLUID_TYPE = {}, {}
for i, t in ipairs(FLUID_TYPES) do FILTER[i], IS_FLUID_TYPE[t] = { filter = "type", type = t }, true end

local E = defines.events
for _, id in pairs { E.on_built_entity, E.on_robot_built_entity, E.on_space_platform_built_entity,
  E.script_raised_built, E.script_raised_revive, E.on_entity_cloned } do
  script.on_event(id, on_built, FILTER)
end
for _, id in pairs { E.on_player_mined_entity, E.on_robot_mined_entity, E.on_space_platform_mined_entity,
  E.on_entity_died, E.script_raised_destroy } do
  script.on_event(id, on_removed, FILTER)
end
local function on_turned(event)
  if IS_FLUID_TYPE[event.entity.type] then look_around(event.entity) wake() end
end
script.on_event({ E.on_player_rotated_entity, E.on_player_flipped_entity }, on_turned)

-- A new recipe can add or remove fluid boxes. The game has no event for that.
local HAS_RECIPE = { ["assembling-machine"] = true, ["furnace"] = true, ["rocket-silo"] = true }
script.on_event({ E.on_gui_closed, E.on_entity_settings_pasted }, function(event)
  local e = event.destination or event.entity
  if e and e.valid and HAS_RECIPE[e.type] then look_around(e) wake() end
end)

local function set_tanks(on)
  if on == PAINTED[TANK] then return end
  PAINTED[TANK] = on
  for _, surface in pairs(game.surfaces) do
    for _, e in pairs(surface.find_entities_filtered { name = TANK }) do
      if on then
        push(storage.touch, { entity = e, box = 1, built = true })
      else
        erase(e.unit_number)
      end
    end
  end
  if not on then -- walk these segments again, to watch them through a pipe or not at all
    for _, entry in pairs(storage.watch) do
      if entry.entity.valid and entry.entity.name == TANK then entry.machine, entry.mixed = true, true end
    end
  end
  if has_work() then wake() end
end

script.on_nth_tick(CHECK_EVERY, on_check)
script.on_event(E.on_runtime_mod_setting_changed, function()
  checks = settings.global["app-checks"].value
  budget = settings.global["app-budget"].value
  empty_wait = settings.global["app-empty-wait"].value * 60
  set_tanks(settings.global["app-tanks"].value)
end)

-- Lifecycle ------------------------------------------------------------------

local function scan()
  reset()
  for _, surface in pairs(game.surfaces) do
    for _, e in pairs(surface.find_entities_filtered { name = painted_names() }) do
      push(storage.touch, { entity = e, box = 1, built = true })
    end
  end
  storage.painted_for = script.active_mods[script.mod_name] .. serpent.line(DATA, { comment = false })
  if has_work() then wake() end
end

script.on_init(scan)
script.on_configuration_changed(function()
  if storage.painted_for ~= script.active_mods[script.mod_name] .. serpent.line(DATA, { comment = false }) then scan() end
end)
script.on_load(function()
  if storage.touch and has_work() then wake() end
end)

commands.add_command("app-rescan", { "app.app-rescan" }, function(event)
  local player = event.player_index and game.get_player(event.player_index)
  if player and not player.admin then return end
  scan()
end)
