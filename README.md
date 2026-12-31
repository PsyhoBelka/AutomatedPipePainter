# Automated Pipes Painter

Paints pipes and underground pipes with the colour of the fluid inside, automatically. Requires Factorio 2.1.8 or later.

The mod only draws a coloured picture over each pipe. The pipes themselves stay normal pipes, so you can add or remove the mod at any time.

| | |
|---|---|
| ![Refinery with pipes painted by fluid](screenshots/3-refinery.png) | ![Unpainted pipes next to water, lubricant and petroleum gas](screenshots/1-shapes.png) |
| ![Eight fluids crossing through underground pipes](screenshots/2-weave.png) | ![Eight fluids turning and going underground](screenshots/4-bends.png) |

With **Paint storage tanks** turned on:

| | |
|---|---|
| ![Oil refinery and chemical plants with six painted storage tanks](screenshots/5-tanks-refinery.png) | ![Refinery products stored in painted tanks and processed in chemical plants](screenshots/6-tanks-chemistry.png) |

## Behaviour

- A new pipe is painted on the next tick when its network's fluid is known.
- When a fluid arrives or changes, the network is repainted gradually: 1,200 pipes take about half a second.
- When a network has been empty for about 3 seconds, its pipes lose their paint. The wait can be changed in the map settings.
- Painted pipes don't show the fluid in the pipe windows, or frost on frozen pipes.
- Storage tanks are painted only if you turn that on in the map settings. Their level window stays visible.
- Pumps, valves, and pipes and tanks from other mods are not painted.

## Map settings

| Setting | Default | Effect |
|---|---:|---|
| Segments checked every 15 ticks | 10 | Higher values notice fluid changes sooner but cost more |
| Pipes painted per tick | 50 | Higher values repaint faster but cost more while repainting |
| Seconds until empty pipes lose their colour | 3 | Low values can make pipes flash when flow is uneven. 0 means as soon as the mod notices |
| Paint storage tanks | Off | Also paints storage tanks with the colour of the fluid inside. Can be changed at any time |
