# Automated Pipes Painter

Paints pipes and underground pipes with the colour of the fluid inside, automatically. Requires Factorio 2.1.8 or later.

The mod only draws a coloured picture over each pipe. The pipes themselves stay normal pipes, so you can add or remove the mod at any time.

## Behaviour

- A new pipe is painted on the next tick when its network's fluid is known.
- When a fluid arrives or changes, the network is repainted gradually: 1,200 pipes take about half a second.
- An empty network keeps its last colour.
- Painted pipes don't show the fluid in the pipe windows, or frost on frozen pipes.
- Tanks, pumps, valves and pipes from other mods are not painted.

## Map settings

| Setting | Default | Effect |
|---|---:|---|
| Segments checked every 15 ticks | 10 | Higher values notice fluid changes sooner but cost more |
| Pipes painted per tick | 50 | Higher values repaint faster but cost more while repainting |

A map keeps the values it was saved with, so after updating from 0.1.0 the second setting may still be 20.

## Command (admin only)

`/fpp-rescan` repaints all pipes. You only need it if another mod changed pipes without telling this one.

## Updating from 0.1.0

Pipes painted by 0.1.0 become normal pipes again automatically. The exception is **fluids from other mods**: if you use any, run `/fpp-restore` in 0.1.0 and save before updating, or those pipes are lost.

## Installing from source

Copy this folder into the `mods` folder of Factorio (usually `%APPDATA%\Factorio\mods`; a portable install has it next to `bin`). The folder name must stay `automated-pipes-painter`. Remove any older `automated-pipes-painter_*.zip` there.

The design, measurements and test results are in [mod-details.md](.analysis/mod-details.md).
