# Vehicles, building and logic

Everything about vehicles in one place.

| Document | What it covers |
|---|---|
| [overview.md](overview.md) | What exists: parts and builds, files, baking, logic and processors, vehicles in the world, building together, limits |
| [drivetrain.md](drivetrain.md) | Engines, gearboxes, axles, wheels and seats: how they are joined and simulated |
| [logic_view.md](logic_view.md) | The Logic tab of a processor: programs as tiles, its tools and hotbar, how it stays the same as the code, its limits |
| [../decisions/0002-vehicle-grid.md](../decisions/0002-vehicle-grid.md) | Why the grid is 0.2 m |

Code: `src/core/building/` (parts, builds, baking), `src/core/vehicles/` (drivetrain), `src/core/logic/` (processor language),
`project/scripts/vehicles/` (catalog, designs, files, link keys), `project/scenes/vehicle_editor/`,
and in the world `project/scenes/world/vehicles.gd`, `vehicle.gd`, `vehicle_drive.gd`, `seating.gd`, `shared_build.gd`.
