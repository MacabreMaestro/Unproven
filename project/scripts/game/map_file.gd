class_name MapFile
extends RefCounted
## Reads and writes a world map in a folder (a world save or a library map):
##   map.bin  settings + every map layer, zstd-compressed: loads back exactly as it was
##   map.png  the picture, for lists
## Versions: 2 stored the heights too. Up to 4 nothing could be drawn but land and biomes. Up to 3 the world was a flat square and size_km its side; it
## now lies folded around the planet, with the same size on the ground. Up to 5 there were no nations: such maps load with none.

const PICTURE_WIDTH := 512
const _MAGIC := 0x4D504E55   # "UNPM"
const _VERSION := 6


static func save(dir: String, map: UnpWorldMap) -> Error:
	if map == null or not map.is_generated():
		return ERR_INVALID_PARAMETER
	var path := dir.path_join("map.bin")
	var file := FileAccess.open_compressed(path + ".tmp", FileAccess.WRITE, FileAccess.COMPRESSION_ZSTD)
	if file == null:
		return FileAccess.get_open_error()
	file.store_32(_MAGIC)
	file.store_32(_VERSION)
	file.store_var(map.get_settings())
	file.store_8(1 if map.is_painted() else 0)
	var layers := map.pack()
	file.store_32(layers.size())
	file.store_buffer(layers)
	var write_error := file.get_error()
	file.close()
	if write_error != OK:
		return write_error
	var err := Storage.swap_in(path)
	if err != OK:
		return err
	var picture := dir.path_join("map.png")
	err = map.to_image(PICTURE_WIDTH).save_png(picture + ".tmp")
	return Storage.swap_in(picture) if err == OK else err


## The map, or null if it's missing, damaged or from an older version.
static func load_from(dir: String) -> UnpWorldMap:
	var path := dir.path_join("map.bin")
	if not FileAccess.file_exists(path):
		return null
	var file := FileAccess.open_compressed(path, FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
	if file == null or file.get_32() != _MAGIC:
		return null
	var version := file.get_32()
	if version < 2 or version > _VERSION:
		return null
	var settings: Variant = file.get_var()
	var painted := file.get_8() == 1
	var size := file.get_32()
	if not settings is Dictionary or size > 10 * 4096 * 4096:
		return null
	var layers := file.get_buffer(size)
	if version == 2:   # a fifth layer, the height, came last; it now follows from the others
		layers = layers.slice(0, layers.size() / 5 * 4)
	if version <= 3:
		settings["size_km"] = UnpWorldMap.size_for_side(float(settings.get("size_km", 400.0)) * 1000.0)
	if version <= 4:   # without drawn rivers, lakes and volcanoes: one byte more for each pixel
		var none := PackedByteArray()
		none.resize(layers.size() / 8)
		none.fill(0)
		layers.append_array(none)
	var map := UnpWorldMap.new()
	return map if map.unpack(settings, painted, layers) else null


## What another machine needs to make the same map: its settings, with the seed, and a checksum.
static func recipe(map: UnpWorldMap) -> Dictionary:
	return {"settings": map.get_settings(), "painted": map.is_painted(), "check": hash(map.pack())}


## False if it was drawn by hand: then it has to be sent.
static func can_be_made(from: Dictionary) -> bool:
	var settings: Variant = from.get("settings")
	if not settings is Dictionary or from.get("painted") != false or not from.get("check") is int:
		return false
	var size: Variant = settings.get("size_km")
	var resolution: Variant = settings.get("resolution")
	return size is float and is_finite(size) and size > 0.0 and resolution is int and resolution >= 64 and resolution <= 4096


## The map of a recipe, or null if it didn't come out the same. Takes a moment: for a worker.
static func make(from: Dictionary) -> UnpWorldMap:
	var map := UnpWorldMap.new()
	map.generate(from.settings)
	return map if hash(map.pack()) == from.check else null


## The map as it is sent to a player who joins, and back (null if it makes no sense).
static func to_bytes(map: UnpWorldMap) -> PackedByteArray:
	var all := var_to_bytes([map.get_settings(), map.is_painted(), map.pack()])
	var out := PackedByteArray()
	out.resize(4)
	out.encode_u32(0, all.size())
	return out + all.compress(FileAccess.COMPRESSION_ZSTD)


static func from_bytes(bytes: PackedByteArray) -> UnpWorldMap:
	if bytes.size() < 8 or bytes.decode_u32(0) > 10 * 4096 * 4096:
		return null
	var all := bytes.slice(4).decompress(bytes.decode_u32(0), FileAccess.COMPRESSION_ZSTD)
	var data: Variant = bytes_to_var(all) if all.size() >= 4 else null
	if not (data is Array and data.size() == 3 and data[0] is Dictionary and data[1] is bool and data[2] is PackedByteArray):
		return null
	var map := UnpWorldMap.new()
	return map if map.unpack(data[0], data[1], data[2]) else null


## The map picture as a texture, or null.
static func load_picture(dir: String) -> Texture2D:
	var path := dir.path_join("map.png")
	if not FileAccess.file_exists(path):
		return null
	var image := Image.load_from_file(path)
	return ImageTexture.create_from_image(image) if image else null
