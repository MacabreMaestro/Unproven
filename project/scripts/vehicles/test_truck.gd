class_name TestTruck
extends RefCounted
## A small truck for the tests, 1.8 x 2 x 6 m: six cylinders, a gearbox and a shaft under its deck to
## the axle at the back, two axles on springs, four wheels and a driver's seat.

const ENGINE := Vector3i(3, 2, 7)       # its first section; a cylinder lying to the left at the last
const GEARBOX := Vector3i(3, 2, 13)
const FRONT := Vector3i(0, 2, 0)        # axles
const BACK := Vector3i(0, 2, 20)
const SEAT := Vector3i(2, 5, -1)


## A section of a small engine with one cylinder, `place` times 30 degrees from the top to the right.
static func put_section(build: UnpBuild, at: Vector3i, place: int) -> void:
	var shape := PartCatalog.number_of(&"crankshaft_small")
	build.place(at, shape, 0, 0, 0, 0xFFFFFF, Vector3i.ZERO, UnpBuild.make_setup(shape, 0, {"places": 1 << place}))


static func build_in(build: UnpBuild) -> void:
	var put := func(at: Vector3i, id: StringName, turn := 0, size := Vector3i.ZERO) -> void:
		build.place(at, PartCatalog.number_of(id), turn, 0, 0, 0xFFFFFF, size)
	put.call(FRONT, &"leaf_axle")
	put.call(BACK, &"leaf_axle")
	for z in 5:
		put_section(build, ENGINE + Vector3i(0, 0, z), 0)
	put_section(build, ENGINE + Vector3i(-2, 0, 5), 9)
	put.call(GEARBOX, &"gearbox_small")
	put.call(Vector3i(3, 2, 15), &"shaft", 2, Vector3i(1, 1, 5))
	for z: int in [FRONT.z, BACK.z]:
		put.call(Vector3i(7, 0, z), &"wheel")
		put.call(Vector3i(-1, 0, z), &"wheel", 2)
	put.call(SEAT, &"driver_seat")
	for x in 7:
		for z in range(-1, 27):
			put.call(Vector3i(x, 4, z), &"block")   # (not where a cylinder comes through)


## Another that drives on all wheels: a gearbox of five gears over a transfer case, a shaft to the back
## axle and one under the engine to a differential between two suspension arms. For its driver to
## shift by hand: ALL_LINKS.
const ALL_GEARBOX := Vector3i(3, 3, 12)
const ALL_TRANSFER := Vector3i(3, 2, 15)
const ALL_ARM := Vector3i(4, 1, 1)
const ALL_LINKS := {"3,3,12": "3,5,3/out/Gear"}


static func build_all_in(build: UnpBuild) -> void:
	var put := func(at: Vector3i, id: StringName, turn := 0, size := Vector3i.ZERO) -> void:
		build.place(at, PartCatalog.number_of(id), turn, 0, 0, 0xFFFFFF, size)
	put.call(BACK, &"leaf_axle")
	put.call(Vector3i(3, 2, 2), &"differential")
	put.call(ALL_ARM, &"wishbone")
	put.call(Vector3i(0, 1, 1), &"wishbone", 2)
	for z in 6:
		put_section(build, Vector3i(3, 3, 6 + z), 0)
	put.call(ALL_GEARBOX, &"gearbox_small", 0, Vector3i(1, 1, 3))
	put.call(ALL_TRANSFER, &"transfer_case")
	put.call(Vector3i(3, 2, 3), &"shaft", 0, Vector3i(1, 1, 12))
	put.call(Vector3i(3, 2, 17), &"shaft", 0, Vector3i(1, 1, 3))
	for z: int in [0, BACK.z]:
		put.call(Vector3i(7, 0, z), &"wheel")
		put.call(Vector3i(-1, 0, z), &"wheel", 2)
	put.call(SEAT, &"driver_seat")
	for x in 7:
		for z in range(-1, 27):
			put.call(Vector3i(x, 4, z), &"block")
