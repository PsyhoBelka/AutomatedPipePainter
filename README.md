# Automated Pipes Painter

Paints pipes and underground pipes with the colour of the fluid inside, automatically. Requires Factorio 2.1.8 or later.

The mod only draws a coloured picture over each pipe. The pipes themselves stay normal pipes, so you can add or remove the mod at any time.

| | |
|---|---|
| ![Refinery with pipes painted by fluid](graphics/3-refinery.png) | ![Unpainted pipes next to water, lubricant and petroleum gas](graphics/1-shapes.png) |
| ![Eight fluids crossing through underground pipes](graphics/2-weave.png) | ![Eight fluids turning and going underground](graphics/4-bends.png) |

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
