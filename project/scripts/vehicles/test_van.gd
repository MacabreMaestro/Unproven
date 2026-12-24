class_name TestVan
extends RefCounted
## A small van for the tests, 2 x 2.6 x 4 m: to walk in through a door on a servo, with a bar on a
## servo on the roof.

const DOOR_PIVOT := Vector3i(2, 1, 19)
const ROTOR := Vector3i(5, 13, 10)


static func build_in(build: UnpBuild) -> void:
	var block := PartCatalog.number_of(&"block")
	var put := func(x: int, y: int, z: int, color := 0xFFFFFF) -> void:
		build.place(Vector3i(x, y, z), block, 0, 0, 0, color)
	for x in 10:
		for z in 20:
			put.call(x, 0, z, 0x7C828C)
			put.call(x, 12, z)
	for y in range(1, 12):
		for z in 20:
			put.call(0, y, z)
			put.call(9, y, z)
		for x in range(1, 9):
			if y < 5 or y > 9:
				put.call(x, y, 0)   # a windscreen above it
			if x == 1 or x == 8 or y == 11:
				put.call(x, y, 19)
	build.place(DOOR_PIVOT, PartCatalog.number_of(&"servo"), 0, 0, 0, 0xF0C23C)
	var door: int = build.get_part(DOOR_PIVOT).head
	for x in range(2, 8):
		for y in range(1, 11):
			if Vector3i(x, y, 19) != DOOR_PIVOT:
				build.place(Vector3i(x, y, 19), block, 0, door, 0, 0xC23B2E)
	build.place(ROTOR, PartCatalog.number_of(&"servo"), 0, 0, 0, 0xF0C23C)
	var rotor: int = build.get_part(ROTOR).head
	for x in range(1, 10):
		build.place(Vector3i(x, 14, 10), block, 0, rotor, 0, 0x2F5FA8)
