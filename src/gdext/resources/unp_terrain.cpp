#include "gdext/resources/unp_terrain.h"

#include "core/worldgen/local_terrain.h"
#include "core/worldgen/terrain_mesh.h"

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/packed_color_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>

#include <algorithm>

namespace unp::gdext {

void UnpTerrain::_bind_methods() {
	ClassDB::bind_method(D_METHOD("generate_local", "map", "center_km", "seed", "sample_count", "cell_size"),
			&UnpTerrain::generate_local, DEFVAL(256), DEFVAL(1.0f));
	ClassDB::bind_method(D_METHOD("generate_surroundings", "map", "center_km", "seed", "sample_count", "cell_size",
								 "ring_sample_count", "ring_cell_size"),
			&UnpTerrain::generate_surroundings, DEFVAL(256), DEFVAL(1.0f), DEFVAL(161), DEFVAL(32.0f));
	ClassDB::bind_method(D_METHOD("is_generated"), &UnpTerrain::is_generated);
	ClassDB::bind_method(D_METHOD("get_sample_count"), &UnpTerrain::get_sample_count);
	ClassDB::bind_method(D_METHOD("get_cell_size"), &UnpTerrain::get_cell_size);
	ClassDB::bind_method(D_METHOD("get_extent"), &UnpTerrain::get_extent);
	ClassDB::bind_method(D_METHOD("get_origin"), &UnpTerrain::get_origin);
	ClassDB::bind_method(D_METHOD("get_height", "world_x", "world_z"), &UnpTerrain::get_height);
	ClassDB::bind_method(D_METHOD("build_mesh", "water_level"), &UnpTerrain::build_mesh);
}

namespace {

unp::worldgen::LocalTerrainSettings local_settings(const Vector2 &center_km, int64_t seed, int sample_count, float cell_size) {
	unp::worldgen::LocalTerrainSettings s;
	s.seed = std::uint32_t(seed & 0xFFFFFFFF) ^ std::uint32_t(uint64_t(seed) >> 32);
	s.center_x_km = center_km.x;
	s.center_y_km = center_km.y;
	s.sample_count = std::max(4, sample_count + (sample_count & 1));
	s.cell_size = std::max(0.1f, cell_size);
	return s;
}

} // namespace

bool UnpTerrain::generate_local(const Ref<UnpWorldMap> &map, const Vector2 &center_km, int64_t seed, int sample_count,
		float cell_size) {
	ERR_FAIL_COND_V_MSG(map.is_null() || !map->is_generated(), false, "generate_local: map not generated.");
	m_map = unp::worldgen::generate_local_terrain(map->world_map(), local_settings(center_km, seed, sample_count, cell_size));
	return true;
}

bool UnpTerrain::generate_surroundings(const Ref<UnpWorldMap> &map, const Vector2 &center_km, int64_t seed,
		int sample_count, float cell_size, int ring_sample_count, float ring_cell_size) {
	ERR_FAIL_COND_V_MSG(map.is_null() || !map->is_generated(), false, "generate_surroundings: map not generated.");
	ERR_FAIL_COND_V_MSG(ring_sample_count < 2 || ring_cell_size <= 0.0f, false, "generate_surroundings: bad ring size.");
	m_map = unp::worldgen::generate_surroundings(map->world_map(), local_settings(center_km, seed, sample_count, cell_size),
			ring_sample_count, ring_cell_size);
	return true;
}

float UnpTerrain::get_height(float world_x, float world_z) const {
	return m_map.sample(world_x, world_z);
}

Ref<ArrayMesh> UnpTerrain::build_mesh(float water_level) const {
	Ref<ArrayMesh> mesh;
	mesh.instantiate();
	if (!is_generated()) {
		return mesh;
	}
	const unp::worldgen::TerrainMesh data = unp::worldgen::build_terrain_mesh(m_map, water_level);
	const int64_t count = int64_t(data.vertex_count());

	PackedVector3Array vertices;
	PackedVector3Array normals;
	PackedVector2Array uvs;
	PackedColorArray colors;
	vertices.resize(count);
	normals.resize(count);
	uvs.resize(count);
	colors.resize(count);
	for (int64_t i = 0; i < count; ++i) {
		vertices.set(i, Vector3(data.positions[i * 3], data.positions[i * 3 + 1], data.positions[i * 3 + 2]));
		normals.set(i, Vector3(data.normals[i * 3], data.normals[i * 3 + 1], data.normals[i * 3 + 2]));
		uvs.set(i, Vector2(data.uvs[i * 2], data.uvs[i * 2 + 1]));
		colors.set(i, Color(data.weights[i * 4], data.weights[i * 4 + 1], data.weights[i * 4 + 2], data.weights[i * 4 + 3]));
	}
	PackedInt32Array indices;
	indices.resize(int64_t(data.indices.size()));
	std::copy(data.indices.begin(), data.indices.end(), indices.ptrw());

	Array arrays;
	arrays.resize(Mesh::ARRAY_MAX);
	arrays[Mesh::ARRAY_VERTEX] = vertices;
	arrays[Mesh::ARRAY_NORMAL] = normals;
	arrays[Mesh::ARRAY_TEX_UV] = uvs;
	arrays[Mesh::ARRAY_COLOR] = colors;
	arrays[Mesh::ARRAY_INDEX] = indices;
	mesh->add_surface_from_arrays(Mesh::PRIMITIVE_TRIANGLES, arrays);
	return mesh;
}

} // namespace unp::gdext
