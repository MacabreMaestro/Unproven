# Engines, gears and wheels

What drives a vehicle: which parts there are, how they are joined, and how it is simulated.

## Building one
A part is joined to the next where their shafts meet; nothing has to be linked. The usual truck: a driver's seat, engine sections end to end, a gearbox behind them, a shaft to the back axle, a second axle in front that nothing turns, and a wheel on every hub.

| Part | What it does |
|---|---|
| Small Engine (inline, V, flat, radial) | One section of an engine, 0.75 L a cylinder. Sections end to end make one engine |
| Small Gearbox | Automatic, with reverse. 2, 3 or 4 cells long: 3, 5 or 8 gears |
| Shaft, corner, tee | Carry the turning on |
| Differential | Shares it between two sides; can be locked |
| Leaf Spring Axle | Differential, beam, two hubs and springs in one. Can be stretched wider |
| Hub, Wheel | A wheel on a hub or an axle can be driven and steered; one put straight on a block only rolls |
| Driver's Seat | The lowest-numbered seat that is taken drives, the others are passengers |

The front wheels steer unless a wheel's settings say otherwise. Stiffness of springs, brakes and steering are worked out from the vehicle's weight and size. The part options and the Vehicle Report say what it all adds up to and what is missing (`DriveText`).

Every machine has ports: throttle, steering, brake and lock can be given by logic, and rpm, load, gear, speed and what the driver does can be read. A linked input takes the place of the driver's.

## Code
| Where | What |
|---|---|
| `src/core/building/drive_plan.*` | `plan_drive()`: from the parts of a build to engines, gearboxes, differentials, wheels, axles and seats, and what doesn't work about them (`Trouble`). `fit_shaft()`: where a part goes to be joined to another |
| `src/core/vehicles/drivetrain.*` | `Drivetrain`: how fast everything turns. All that is geared together moves as one; clutches, brakes and tires push within limits, solved exactly. Shifting. Knows nothing of Jolt |
| `src/core/physics/drive.*` | `Drive`: wheels and springs of one vehicle in Jolt, joined to its `Drivetrain`: grip, steering, brakes, air |
| `src/gdext/resources/drive_info.*` | The plan as a Dictionary (`UnpBuild.get_drive()`), and settings put into it |
| `project/scenes/world/vehicle_drive.gd` | `VehicleDrive`: controls and logic in, measurements and looks out |
| `project/scenes/world/seating.gd` | `Seating`: getting in and out, driving keys, the view from the seat, saving |
| `project/scenes/world/drive_sounds.gd` | `DriveSounds`: engines, gears and wheels |

Tests: `test_drive_plan.cpp`, `test_drivetrain.cpp`, `test_drive.cpp`; `TestTruck` is driven by the world smoke test and by one player for another in the network test.

## In a shared world
Everyone simulates every vehicle from the same controls. Whoever sits at the wheel holds the vehicle: their computer sends the controls along with where it is. Who sits where is decided by the host; two who sit down at once are told who was first.

## Not there yet
Fuel, air and heat, damage, manual gearboxes, larger engines and gearboxes, independent suspension, and different grip on different ground. An engine runs as long as somebody drives, or logic gives it throttle.
