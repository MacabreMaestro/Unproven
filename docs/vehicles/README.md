# Vehicles, building and logic

Everything about vehicles in one place.

| Document | What it covers |
|---|---|
| [overview.md](overview.md) | What exists: parts and builds, files, baking, logic and processors, vehicles in the world, building together, limits |
| [logic_view.md](logic_view.md) | The Logic tab of a processor: programs as tiles, its tools and hotbar, how it stays the same as the code, its limits |
| [connections.md](connections.md) | How nodes and links are named and saved: logic today; power, ropes and chains as designed |
| [roadmap.md](roadmap.md) | The plan from here: port kinds and switches, compiled templates, materials, floating and sealed compartments, shafts, engines, aerodynamics, electricity, fluids, the order to build them in |
| [../decisions/0002-vehicle-grid.md](../decisions/0002-vehicle-grid.md) | Why the grid is 0.2 m |

Code: `src/core/building/` (parts, builds, baking), `src/core/logic/` (processor language),
`project/scripts/vehicles/` (catalog, designs, files, link keys), `project/scenes/vehicle_editor/`,
and in the world `project/scenes/world/vehicles.gd`, `vehicle.gd`, `shared_build.gd`.
