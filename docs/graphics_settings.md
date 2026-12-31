# What each graphics setting does

All in Settings → Graphics. Each step down is faster; the lowest settings trade looks for frame rate.

## Graphics quality

| | Low | Medium | High | Ultra |
|---|---|---|---|---|
| Glow, ambient occlusion (SSAO) | off | on | on | on |
| Screen-space reflections, volumetric fog | off | off | on | on |
| Anti-aliasing | FXAA | MSAA 2× | MSAA 4× + SMAA | MSAA 4× + SMAA |
| Clouds (resolution, steps) | 1/6, 14 | 1/5, 20 | 1/4, 28 | 1/3, 36 |
| Rain, snow and dust particles | 30 % | 55 % | 80 % | 100 % |
| Blowing sand and snow, sea spray | off | on | on | on |
| Footprints and tracks (map resolution) | off | 3 cm | 2 cm | 2 cm |
| Sand and snow grain, print depth (parallax) | off | on | on | on |
| Light patterns on the sea floor | off | to 80 m | to 120 m | to 160 m |
| Light rays underwater | off | on | on | on |
| Sun beams through leaves and gaps (strongest in rainforest and a low sun) | off | on | on | on |
| Milky Way | off | on | on | on |
| Mesh detail (LOD threshold) | coarsest | coarse | normal | finest |

## Shadows

| | Off | Low | High | Ultra |
|---|---|---|---|---|
| Sun shadows reach | none | 60 m | 160 m | 280 m |
| Plants cast shadows to | none | 30 m | 70 m | 160 m |
| Stones cast shadows to | none | 60 m | 140 m | 280 m |
| Softness | — | hard, 2 splits | soft, 4 splits | softest, 4 splits |
| Shadow map | — | 2048 | 4096 | 8192 |

High up, shadows reach further by the camera's height, so something flying still casts its shadow on the ground; small things' shadows do not grow with it.

## View distance, ground detail, object distance

*View distance* is how far ground and sea are real shapes (past it, a picture of the planet). *Ground detail* is how many triangles they are made of near you. *Object distance* is how far grass, stones and waves go. All three cost CPU (building) as well as GPU (drawing).

## Trees

*Tree distance* is how far single trees are drawn; past it, woods are a darker green on the ground. Trees close to you are models, the rest flat pictures of those same models, one draw call per 256 x 256 m of forest. How far the models reach goes by the graphics quality: 35, 50, 65 or 80 m. The pictures, turned to the sun, also throw every tree's shadow, as far as the sun's shadows reach. A dense forest (250,000 trees in reach) costs about 2 ms of GPU time more than open land on Ultra, and 0.2 ms of CPU time.

Measured inside the woods (0.3.13, Ultra quality, High shadows, 1920×1080, old and new taking turns three times): forest about 5.7 ms of GPU time for the whole frame (6.9 in 0.3.12), rainforest about 9.7 ms (12.7). In rainforest the tree shadows take about 2.3 ms of it and small plants about 1.7.

## Field of view

Three settings under Gameplay (degrees, vertical): first person (on foot and in a seat), third person on foot, and third person in a vehicle's seat. Settings saved before 0.3.13 had one for all; each view keeps it until changed.

## Measured (0.1.22, 1920×1080, editor build, one view on land)

| Quality / Shadows | Frame | GPU |
|---|---|---|
| Low / Off | 3.4 ms | 0.9 ms |
| Medium / Low | 4.1 ms | 1.6 ms |
| High / High | 5.3 ms | 4.2 ms |
| Ultra / High | 8.5 ms | 7.1 ms |
| Ultra / Ultra | 9.7 ms | 8.5 ms |

The game's own systems (ground streaming, weather, clouds, prints) take under 1.2 ms of CPU together; F2 shows them live.

## Particle effects

On by default. Covers blowing sand and snow, sea spray, the puffs of your steps and the near, dense part of volcanic smoke. Rain and snowfall always stay, because they show the weather. With it off, a volcano still shows its thin far plume (16 large billboards) and its glow. Each `SmokePlume` costs one or two draw calls: one far layer of a few large lit billboards, and a near layer of 90 smaller ones within a few kilometres.
