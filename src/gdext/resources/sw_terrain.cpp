#include "gdext/resources/sw_terrain.h"

#include "core/worldgen/terrain_mesh.h"

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/packed_color_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>

#include <algorithm>

namespace sw::gdext {

void SWTerrain::_bind_methods() {
	ClassDB::bind_method(D_METHOD("generate", "seed", "sample_count", "cell_size"), &SWTerrain::generate,
			DEFVAL(256), DEFVAL(1.0f));
	ClassDB::bind_method(D_METHOD("is_generated"), &SWTerrain::is_generated);
	ClassDB::bind_method(D_METHOD("get_seed"), &SWTerrain::get_seed);
	ClassDB::bind_method(D_METHOD("get_sample_count"), &SWTerrain::get_sample_count);
	ClassDB::bind_method(D_METHOD("get_cell_size"), &SWTerrain::get_cell_size);
	ClassDB::bind_method(D_METHOD("get_extent"), &SWTerrain::get_extent);
	ClassDB::bind_method(D_METHOD("get_origin"), &SWTerrain::get_origin);
	ClassDB::bind_method(D_METHOD("get_height", "world_x", "world_z"), &SWTerrain::get_height);
	ClassDB::bind_method(D_METHOD("get_plateau_height"), &SWTerrain::get_plateau_height);
	ClassDB::bind_method(D_METHOD("get_plateau_radius"), &SWTerrain::get_plateau_radius);
	ClassDB::bind_method(D_METHOD("build_mesh", "water_level"), &SWTerrain::build_mesh);
}

void SWTerrain::generate(int64_t seed, int sample_count, float cell_size) {
	m_seed = seed;
	m_settings = sw::worldgen::TerrainSettings();
	m_settings.seed = std::uint32_t(seed & 0xFFFFFFFF) ^ std::uint32_t(seed >> 32);
	m_settings.sample_count = std::max(4, sample_count + (sample_count & 1));
	m_settings.cell_size = std::max(0.1f, cell_size);
	m_map = sw::worldgen::generate_heightmap(m_settings);
}

float SWTerrain::get_height(float world_x, float world_z) const {
	return m_map.sample(world_x, world_z);
}

Ref<ArrayMesh> SWTerrain::build_mesh(float water_level) const {
	Ref<ArrayMesh> mesh;
	mesh.instantiate();
	if (!is_generated()) {
		return mesh;
	}
	const sw::worldgen::TerrainMesh data = sw::worldgen::build_terrain_mesh(m_map, water_level);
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

} // namespace sw::gdext
