class_name TestTruck
extends RefCounted
## A small truck for the tests, 1.8 x 2 x 6 m: six cylinders, a gearbox and a shaft under its deck to
## the axle at the back, two axles on springs, four wheels and a driver's seat.

const ENGINE := Vector3i(3, 2, 7)       # its first section; a cylinder lying to the left at the last
const GEARBOX := Vector3i(3, 2, 13)
const FRONT := Vector3i(0, 2, 0)        # axles
const BACK := Vector3i(0, 2, 20)
const SEAT := Vector3i(2, 5, -1)


static func build_in(build: UnpBuild) -> void:
	var put := func(at: Vector3i, id: StringName, turn := 0, size := Vector3i.ZERO) -> void:
		build.place(at, PartCatalog.number_of(id), turn, 0, 0, 0xFFFFFF, size)
	put.call(FRONT, &"leaf_axle")
	put.call(BACK, &"leaf_axle")
	for z in 5:
		put.call(ENGINE + Vector3i(0, 0, z), &"engine_small")
	put.call(ENGINE + Vector3i(-2, 0, 5), &"engine_small", 5)
	put.call(GEARBOX, &"gearbox_small")
	put.call(Vector3i(3, 2, 15), &"shaft", 2, Vector3i(1, 1, 5))
	for z: int in [FRONT.z, BACK.z]:
		put.call(Vector3i(7, 0, z), &"wheel")
		put.call(Vector3i(-1, 0, z), &"wheel", 2)
	put.call(SEAT, &"driver_seat")
	for x in 7:
		for z in range(-1, 27):
			put.call(Vector3i(x, 4, z), &"block")   # (not where a cylinder comes through)
