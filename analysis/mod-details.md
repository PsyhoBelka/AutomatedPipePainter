# Automated pipes painter: how it is built

A Factorio mod that colours every pipe with the colour of the fluid inside it, automatically and with as little UPS cost as possible.

This describes version **0.4.1**, measured and tested in Factorio **2.1.28**. The code is in the folder above this document; it is not repeated here.

## 1. Summary

**Approach:** leave the real pipes alone and draw a tinted picture of each pipe over it (`rendering.draw_sprite`). When the fluid changes, only the colour of that picture is changed.

**Why it is cheap:**

| Principle | Effect |
|---|---|
| Never replace a pipe | The engine does not have to rebuild the fluid network |
| Watch fluid *segments*, not pipes | A 5,000-pipe network costs the same to watch as a single pipe |
| Check a fixed number of segments per interval | Watching costs the same whatever the factory size |
| Paint a fixed number of pipes per tick | Large repaints are spread out instead of causing a spike |
| Remove the `on_tick` handler when there is no work | No per-tick script when nothing is changing |

**Result:** changing the fluid in a 1,200-pipe line costs at most about 1.3 ms in one tick, instead of about 100-120 ms in version 0.1.0. One tick has 16.7 ms at 60 UPS.

## 2. What the game allows

| Fact | Consequence |
|---|---|
| `LuaEntity.color` does not support pipes | The train painter's method (set a colour on the entity) does not work here |
| No event fires when a fluid enters or changes in a segment | Fluid arrival must be polled; this is the only polling needed |
| `get_fluid_segment_id(i)` and `get_fluid_segment_fluid(i)` answer for a whole segment | One pipe per segment is enough to watch it |
| No API lists the pipes of a segment | Painting a segment means walking it with `get_fluid_box_neighbours(i)` |
| Segment functions are on `LuaEntity` from 2.1.8 | The mod needs `base >= 2.1.8`; 2.0 needs different code |
| A render object can target an entity | It disappears with the pipe, and all of them disappear with the mod |

## 3. Options compared

| | Option | Cost of a colour change | Drawback |
|---|---|---|---|
| A | Data stage only: larger or brighter fluid windows | None | Only straight pieces have windows, so colouring is partial |
| B | Tinted copies of the pipe, swapped with fast replace | **Very high** | Causes UPS drops; painted pipes are lost if the mod is removed |
| **C** | **`rendering.draw_sprite` over each pipe** | **Low** | One render object per pipe; the pipe's shape must be tracked |
| D | Hidden overlay entity with `.color` on each pipe | Not measured | Doubles the entity count of every pipe network |

**C is used.** Version 0.1.0 used B, because it needs no extra object per pipe. In the game it dropped a map with 1,200 pipes from 60 to 40-45 UPS on every fluid change. Every swap removes a pipe and adds another, and the engine updates the whole connected network each time. Spreading the swaps out only makes the drop longer, so the swapping itself had to go.

### Lessons from the two analysed mods

| Mod | Reuse | Avoid |
|---|---|---|
| [color-coded-pipes](../../color-coded-pipes_1.6.4/.analysis/color-coded-pipes-analysis.md) | Tinting the normal pipe art | Replacing pipes; a manual command that scans the whole surface; ignoring `visualization_color`. Its graphics are CC BY-NC-SA 4.0, so do not copy them |
| [automatic-train-painter](../../automatic-train-painter-mavs-fork_1.0.0/.analysis/mod-analysis.md) | Event-driven; colours computed at the data stage and passed through `mod-data`; write only when the value differs | Setting entity colour, which pipes do not support |

## 4. Architecture

```mermaid
flowchart TD
  subgraph Data stage
    A[Pipe and tank pictures] --> S[Sprites: one per shape, plus caps]
    F[All fluids] --> M[mod-data: fluid and colour]
  end
  subgraph Runtime
    B[Pipe or machine built, removed or turned] --> T[Touch queue: single pipes]
    T --> P[paint: create or change the overlay]
    T --> W[Watch list: one entry per segment]
    N[Every 15 ticks: check 10 segments] --> W
    W -->|fluid differs from the painted colour| J[Walk job]
    J -->|50 pipes per tick| P
  end
```

| File | Purpose |
|---|---|
| `data-final-fixes.lua` | Sprites and colours |
| `control.lua` | Watching, walking and painting |
| `settings.lua`, `locale/en/locale.cfg` | Four map settings and their texts |

## 5. Data stage

- **When:** in `data-final-fixes.lua`, so fluids and pipe art changed by other mods are included.
- **Sprites:** 16 for pipes, one for each combination of connected sides (north 1, east 2, south 4, west 8), 8 for underground pipes (4 directions, end connected or not) and 32 for storage tanks (2 directions, 16 combinations of connected ports). The last two groups leave out shadows. They are copies of the prototype's own pictures, so no artwork is added.
- **Caps:** the game draws a cap (`fluid_box.pipe_covers`) on each unused port of an underground pipe or tank, separately from its picture. Caps on north ports are behind the entity and are part of its sprite. The others are a second sprite, named `<sprite>-caps`, because they need their own drawing order (see section 6). Only entities with such an open port get this second overlay.
- **Colour:** the fluid's `visualization_color` if set. Otherwise the default rule documented for it: `base_color`, saturation −10%, value 80%. Near-black fluids get dark grey, because the plain rule gives crude oil and steam the same light grey.
- **Tint:** passed at runtime, so the number of sprites does not depend on the number of fluids.

### Fluids that share a colour

Several Space Age fluids have identical or nearly identical colours in the game's own data. Fill in `OVERRIDE` in `data-final-fixes.lua` to tell them apart:

| Fluids | Similarity |
|---|---|
| molten-iron, thruster-oxidizer, fusion-plasma | Identical |
| molten-copper, thruster-fuel | Identical |
| fluorine, fluoroketone-cold | Identical |
| heavy-oil and molten-copper / thruster-fuel | Very close |
| holmium-solution, petroleum-gas | Close |
| lithium-brine, steam | Close |

## 6. Runtime

### What is stored

| Field | Content |
|---|---|
| `storage.drawn`, `color`, `shape` | Render object id, fluid name and sprite name of each painted pipe, by unit number |
| `storage.caps` | Render object id of the caps, for underground pipes and tanks that need them |
| `storage.watch` | One entry per segment: a pipe in it, its box, the painted fluid and a few flags |
| `storage.by_id` | Segment id → entry. A hint only, checked before use |
| `storage.touch` | Queue of single pipes to look at |
| `storage.jobs` | Queue of segments being repainted. A walk can be saved and resumed at any point |
| `storage.unsettled` | Countdown after building: until every entry has been checked once, two entries may cover one segment |

### What happens when

| Situation | Reaction |
|---|---|
| Pipe built | It is painted on the next tick, and the pipes next to it get their new shape |
| Fluid arrives in an unpainted segment | The next check starts a walk |
| Fluid changes | Must be seen in two checks in a row, then a walk starts. This avoids flicker |
| Segment runs empty | Loses its paint once it has been empty for 3 seconds (`app-empty-wait`). The wait keeps pipes from flashing when flow is uneven |
| Segment never had fluid | Not painted, even if a connected boiler or steam engine only accepts one fluid |
| Two segments are joined | Duplicate entries merge; a walk runs only if their colours differ or are uncertain |
| Segment is split | The pipes next to the gap get entries that inherit the known colour. If it is uncertain, the parts are walked once |
| Machine is turned, or its recipe changes | The pipes around it are looked at again, because these changes can cut connections |
| Network changes during a walk | The segment is walked again afterwards |
| `app-tanks` turned on | All tanks are queued once and painted within the budget |
| `app-tanks` turned off | Tank overlays are removed at once. Segments watched through a tank are walked again, to watch them through a pipe or not at all |
| Mod added to an existing save, or updated | All pipes are queued once and painted within the budget |

### Choices that are easy to get wrong

- **Keep per-pipe data in flat tables of plain values.** A small table or a game object per pipe makes Lua garbage collection cause spikes.
- **Ask for connections only when the shape may have changed.** `get_fluid_box_pipe_connections` is the slowest call used, at about 5 µs. A colour change does not need it.
- **Draw the entity and its caps as two overlays.** In one layer, the game sorts by height first. From bottom to top, the parts of an entity are: north caps, picture, overlay at the same height, other caps and circuit connector.
  - The overlay of the entity stays level with it. Any lower, and it hides the circuit connector.
  - The overlay of the caps goes 1/64 tile lower, or it would end up under the real caps. Its sprite is shifted back by the same amount.
  - Raising the connector to a higher layer instead also shows it, but then it is drawn over characters standing in front. Draw order and layer settings in `fluid_box` have no effect on caps.
- **Ghosts count as connections only for pipes.** A pipe opens towards a ghost, while an underground pipe or tank keeps its cap.
- **`get_fluid_box_pipe_connections` can return nil**, for example for the inner fluid box of a flamethrower turret.
- **Listen for tanks and other pass-through machines too.** They can join or split a network just like a pipe.
- **Paint only the walk's own segment.** The network can be cut while a walk is running, and the cut-off part has its own entry.
- **Look around a new pipe inside its build event.** It may have replaced another pipe, and may be gone again before a queue gets to it.
- **Restore the handler in `on_load`** only when queued work exists, so clients joining a multiplayer game have the same handlers as the server.

## 7. UPS measurements

Measured with `--benchmark --benchmark-verbose all` in the base game on one PC. Values are the whole game update, not just the script. The runs are short, so differences of a few tenths of a millisecond are noise.

### Changing the fluid

| Test | Worst tick | Ticks over 16.7 ms |
|---|---:|---:|
| 1,200 pipes, no mod | 0.6 ms | 0 |
| **1,200 pipes, 0.1.0** (20 pipes per tick) | **98-120 ms** | **52-53** |
| **1,200 pipes, 0.2.0** (3 runs) | **0.8-1.3 ms** | **0** |
| 4,800 pipes, 0.2.0 (2 runs) | 2.2-2.8 ms | 0 |
| 50 lines of 1,000 pipes, all at once, 0.2.0 | 13.2 ms | 0 |

### Other costs

| Situation | Cost |
|---|---|
| 1,200 pipes flushed, 0.3.2 | Worst tick 0.8-1.7 ms while the paint is removed (5 runs) |
| 1,200 pipes that are full for 5 s and empty for 5 s, over and over, 0.3.2 | 0.22-0.26 ms per tick on average, worst tick 2.1-2.3 ms (5 runs) |
| 50,000 painted pipes, nothing changing | 0.14-0.24 ms per tick, against 0.16-0.18 ms without the mod: no measurable difference |
| Building | About 8-13 µs per pipe, plus painting it |

Drawing cost (FPS) was not measured. Only overlays on screen should matter for it.

### Delay before colours update

A full round over all segments takes `segments ÷ 10 × 15` ticks:

| Segments | First colouring starts within | Colour change starts within |
|---:|---:|---:|
| 50 | 75 ticks (1.3 s) | 150 ticks (2.5 s) |
| 500 | 750 ticks (12.5 s) | 1,500 ticks (25 s) |
| 2,000 | 3,000 ticks (50 s) | 6,000 ticks (100 s) |

Removing the paint of an empty segment starts within the same time as a colour change, but never sooner than `app-empty-wait` (3 seconds by default) after it was first seen empty.

The walk then paints 3,000 pipes per second at 60 UPS. Raise `app-checks` for a faster reaction, or lower `app-budget` if repainting is still noticeable on a slow PC.

## 8. Limitations

- **Pipe windows and frost are covered.** The overlay hides the moving fluid in the windows of straight pipes, and the frost on frozen pipes.
- **Only `pipe`, `pipe-to-ground` and, with `app-tanks` on, `storage-tank` are painted.** Pumps, valves, and pipes and tanks from other mods are not. Fluid is still followed through all pass-through machines.
- **Mods that change pipes without raising events** can leave overlays with an old shape or colour. `/app-rescan` fixes this.
- **Ghosts and blueprints are not painted.** This is intended.
- **Ghosts next to painted pipes, or planned replacements on top of them.** Placing or removing a ghost changes the connections of the pipes around it, but the mod does not listen for ghosts. The overlay keeps the old shape until something is built or removed there.
- **Fluids forced together by a script.** The engine can then use one segment id for two groups of pipes that are not connected. The second group may keep its old colour.
- **Two fluids flipping back and forth** in one segment cause repeated repaints. The two-check rule limits this but does not remove it.

## 9. Removing the mod

Removing the mod is safe at any time: the overlays disappear and the pipes stay.

## 10. Optional extensions

| Extension | How |
|---|---|
| Paint pumps, or tanks of other mods | Add sprites for them, and add them to `PAINTED` with their own shape rule, as done for `storage-tank` |
| Per-player opt-out | Set `players` on the render objects |
| Show only in alt-mode | Set `only_in_alt_mode` on the render objects |

## 11. What was and was not tested

**Tested in Factorio 2.1.28**

| Test | Result |
|---|---|
| Random building, replacing, removing, turning and fluid changes: 2,000 rounds with 8 seeds, at 3, 5, 20 and 50 pipes per tick | No pipe with a wrong colour or shape |
| Every fluid machine of the base game and Space Age (38 types) built and removed next to pipes in 4 directions | No errors |
| All 22 Space Age fluids | Painted correctly |
| Save and load during a repaint | Continues exactly as without loading |
| Pipes and storage tanks together, with the tank setting on, off and switched at random: 3,500 rounds in 7 runs | No pipe or tank with a wrong colour or shape |
| 2,025 tanks: setting turned on, then save and load during the repaint, then turned off | All painted after loading; no overlays left after turning it off. Switching took about 2-5 ms (on) and 9 ms (off), once |
| The same with ghosts, destroyed and revived entities: 1,500 rounds in 3 runs. Ghosts were placed only on free ground, and pipe shapes were not checked | No wrong colour; no wrong shape on tanks and underground pipes |
| Ghosts also placed on top of existing pipes: 1,000 rounds in 2 runs | **Wrong shapes found** (34 in total), see the ghost limitation in section 8 |
| Load a save made with 0.3.0 in 0.3.1 | Everything repainted with the new sprites by itself; ghosts not painted |
| Fluids removed at random in the pipe and tank test, 0.3.2: 4,500 rounds in 9 runs | No empty pipe or tank with paint, no wrong colour or shape |
| 1,200 pipes flushed; flow stopping for 1 s of every 2 s | Paint gone within 5 seconds; no flashing |
| `app-empty-wait` at 0, 1, 3, 10 and 30 seconds, and lowered while a wait was running | Paint gone 11 ticks after the set time; a lowered value applies at once |
| `app-empty-wait` switched at random between 0 and 3 in the pipe and tank test: 2,500 rounds in 5 runs | No empty pipe or tank with paint, no wrong colour or shape |
| Remove the mod during a repaint | All pipes still there, no overlays left |
| Screenshots of caps on open ports: both tank directions and all 4 underground pipe directions | All caps painted, none on connected ports |
| Screenshots with wires, 0.4.1: all pipe shapes, all 4 underground pipe directions and both tank directions, with open and connected ports | Connectors as visible as on unpainted ones, caps still painted. With a character in front, the character covers the connector |
| Pipe and tank test with the caps checked too, 0.4.1: 2,500 rounds in 5 runs | No wrong colour or shape, no missing or left-over caps |
| Load a save made with 0.4.0 in 0.4.1 | Everything repainted by itself with the new body and cap sprites, none left over |
| Screenshots of pipe shapes, underground pipes, both tank directions, neighbouring machines and a character in front | Overlays match the pipes and tanks |

**Not tested**

- Multiplayer with real clients.
- Turning, flipping and changing recipes by hand. The tests called the mod's handlers directly.
- Frozen pipes and night lighting (look only).
- Other mods that change pipes or their pictures.

## 12. References

- [LuaRendering](https://lua-api.factorio.com/latest/classes/LuaRendering.html), [LuaEntity](https://lua-api.factorio.com/latest/classes/LuaEntity.html) (fluid segment functions)
- [Events](https://lua-api.factorio.com/latest/events.html), [data lifecycle](https://lua-api.factorio.com/latest/auxiliary/data-lifecycle.html)
- [PipePrototype](https://lua-api.factorio.com/latest/prototypes/PipePrototype.html), [FluidPrototype](https://lua-api.factorio.com/latest/prototypes/FluidPrototype.html), [ModData](https://lua-api.factorio.com/latest/prototypes/ModData.html)
- [wube/factorio-data](https://github.com/wube/factorio-data): `base/prototypes/entity/entities.lua` (pipes), `base/prototypes/fluid.lua`, `space-age/prototypes/fluid.lua`

## 13. Mod updates

### Command (admin only)

`/app-rescan` repaints all pipes. You only need it if another mod changed pipes without telling this one.

### Installing from source

Copy the project folder into the `mods` folder of Factorio (usually `%APPDATA%\Factorio\mods`; a portable install has it next to `bin`). The folder name must stay `automated-pipes-painter`. Remove any older `automated-pipes-painter_*.zip` there.

### Packaging the mod

The script `tools/package-mod` needs only Git for Windows (or bash and git on Linux and macOS). Run it from the project folder.

In Git Bash, Linux or macOS:

```bash
bash tools/package-mod
```

In PowerShell:

```powershell
& "C:\Program Files\Git\bin\bash.exe" tools/package-mod
```

It creates an uncompressed `automated-pipes-painter_<version>.zip` in the project folder, with the version taken from `info.json`. An existing zip of the same version is replaced. To install it, copy the zip into the `mods` folder of Factorio.

The zip contains the files as they are on disk, including uncommitted changes. It leaves out everything listed in `.gitignore`, the `analysis`, `screenshots` and `tools` folders, and top-level names that start with a dot.
