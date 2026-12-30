# Engines, gears and wheels

What drives a vehicle: which parts there are, how they are joined, and how it is simulated.

## Building one
A part is joined to the next where their shafts meet; nothing has to be linked. The usual truck: a driver's seat, engine sections end to end, a gearbox behind them, a shaft to the back axle, a second axle in front that nothing turns, and a wheel on every hub.

| Part | What it does |
|---|---|
| Small Engine (inline, V, flat, radial) | One section of an engine, 0.75 L a cylinder. Sections end to end make one engine |
| Gearbox | 2, 3 or 4 cells long: 3, 5 or 8 gears, and reverse. 1x1, 3x3 or 5x5 cells thick: takes 600, 6,000 or 30,000 N m; more makes its clutch slip. Automatic, manual or continuously variable |
| Shaft, corner, tee | Carry the turning on |
| Differential | Shares it between two sides; can be locked |
| Transfer Case | Shares a gearbox's power between a front and a back axle, through a differential that can be locked. Has a low range |
| Leaf Spring Axle | Differential, beam, two hubs and springs in one. Can be stretched wider |
| Suspension Arm | Independent suspension of one wheel: wishbones, half shaft and coil spring. Can be stretched wider |
| Hub, Wheel | A wheel on a hub or an axle can be driven and steered; one put straight on a block only rolls |
| Driver's Seat | The lowest-numbered seat that is taken drives, the others are passengers |

The front wheels steer unless a wheel's settings say otherwise. Stiffness of springs, brakes and steering are worked out from the vehicle's weight and size. The part options and the Vehicle Report say what it all adds up to and what is missing (`DriveText`).

**Gearboxes.** An automatic shifts under power, a manual pauses while it shifts but loses the least, a continuously variable one keeps the engine at its best speed but takes half the torque. A gearbox whose Gear input is linked no longer shifts by itself: the driver's seat has a Gear output that follows the Shift Up and Shift Down keys. Then the throttle key only gives throttle and the brake key only brakes. A gear that would turn the engine too fast waits.

**Differentials** that aren't locked rub a little inside: the wheel that holds gets up to a half more than one that spins. With one wheel in the air the other still gets next to nothing; lock it. An automatic goes into reverse once the vehicle has stopped, even while a wheel spins. **Brakes** are stronger than the engine: with both on, it stands.

**Springs** belong to the axle or the suspension arm: travel, ride height, stiffness, damping and anti-roll. 50 is what is worked out from the weight on them. Anti-roll holds a fifth as much up to a walk (2 m/s) and all of it from 7 m/s: held stiff, the axles would lift wheels off uneven ground and leave the vehicle stuck.

**Tires and ground.** Grip and rolling resistance come from what the terrain is made of under each wheel (`WorldSurface::mix()`: rock, soil, sand, snow, mud, ice), how wet it is, the kind of tire, its pressure and size, and the load (`traction()`). Low pressure helps on loose ground and rolls harder on firm ground.

**Room for wheels.** With the tune tool on a wheel, axle or suspension arm, the editor shows where the tires go as they steer and the springs give, and outlines in red what is in the way (`wheel_room()`). It is a warning; nothing hits the tire while driving.

Every machine has ports: throttle, steering, brake and lock can be given by logic, and rpm, load, gear, speed and what the driver does can be read. A linked input takes the place of the driver's.

## Code
| Where | What |
|---|---|
| `src/core/building/drive_plan.*` | `plan_drive()`: from the parts of a build to engines, gearboxes, differentials, wheels, axles and seats, and what doesn't work about them (`Trouble`). `fit_shaft()`: where a part goes to be joined to another |
| `src/core/vehicles/drivetrain.*` | `Drivetrain`: how fast everything turns. All that is geared together moves as one; clutches, brakes and tires push within limits, solved exactly. Shifting. Knows nothing of Jolt |
| `src/core/vehicles/tires.*` | `traction()`: grip and rolling resistance of a tire on a mix of ground |
| `src/core/physics/drive.*` | `Drive`: wheels and springs of one vehicle in Jolt, joined to its `Drivetrain`: grip, steering, brakes, air |
| `src/gdext/resources/drive_info.*` | The plan as a Dictionary (`UnpBuild.get_drive()`), and settings put into it |
| `project/scenes/world/vehicle_drive.gd` | `VehicleDrive`: controls and logic in, measurements and looks out |
| `project/scenes/world/seating.gd` | `Seating`: getting in and out, driving keys, the view from the seat, saving |
| `project/scenes/world/drive_sounds.gd` | `DriveSounds`: engines, gears and wheels |

Tests: `test_drive_plan.cpp`, `test_drivetrain.cpp`, `test_tires.cpp`, `test_drive.cpp` (which also compares a 5 t truck with the 2.5-ton army trucks it is like: top speed and climbing within 10%); `TestTruck` is driven by the world smoke test and by one player for another in the network test.

## In a shared world
Everyone simulates every vehicle from the same controls. Whoever sits at the wheel holds the vehicle: their computer sends the controls along with where it is. Who sits where is decided by the host; two who sit down at once are told who was first.

## Not there yet
Fuel, air and heat, damage and wear, larger engines, and tracks. The clutch works by itself; there is no clutch pedal. An engine runs as long as somebody drives, or logic gives it throttle.
