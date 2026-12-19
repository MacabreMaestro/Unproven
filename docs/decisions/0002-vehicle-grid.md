# 0002: Vehicles are built on a 0.2 m grid

**Status:** accepted (2026-12-18)

**Context:** The vehicle editor places cubes on a grid. Finer than 0.2 m gets tedious to build with. The choice was between 0.2 m and 0.25 m.

| | 0.2 m | 0.25 m |
|---|---|---|
| Per metre | 5: odd, so 1 m wide parts have a middle block | 4 |
| A 1.8 m wide car | 9 blocks, with a centre line for steering, engine, seat | 7.2: not possible |
| Walls, seats, wheels | 0.2 m, 0.4 / 0.6 m, 0.2 m wide tyres fit | 0.25 m walls and tyres are bulky |
| Blocks for the same solid | 125 per m³ | 64 per m³ (half) |
| Blocks for the same shell | 25 per m² | 16 per m² |
| Binary fractions | 0.2 isn't exact | exact |

**Decision:** 0.2 m. Shape and symmetry matter in every build. The costs can be dealt with: cells are stored as whole numbers, so nothing drifts; the editor draws only blocks with a free side; and a vehicle in the world should become one body made of few, merged boxes, not one per cube.

**Consequences:** saved files count in cells (`kCell` in `parts.h`, `VehicleDesign.GRID`). Changing the size later means converting saved vehicles.
