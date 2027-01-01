#include "gdext/resources/unp_build.h"

#include "core/building/mirror.h"
#include "gdext/resources/drive_info.h"
#include "gdext/resources/unp_baked_vehicle.h"

#include <godot_cpp/classes/mesh.hpp>
#include <godot_cpp/core/class_db.hpp>

#include <algorithm>
#include <cmath>
#include <array>
#include <unordered_map>
#include <unordered_set>

namespace unp::gdext {

using unp::building::Build;
using unp::building::Cell;
using unp::building::CellHash;
using unp::building::Point;
using unp::building::Spot;

namespace {

Cell to_cell(const Vector3i &v) { return { v.x, v.y, v.z }; }
Vector3i from_cell(const Cell &c) { return Vector3i(c.x, c.y, c.z); }
Vector3 from_point(const Point &p) { return Vector3(p.x, p.y, p.z); }
int floor_div(int a, int b) { return a >= 0 ? a / b : -((b - 1 - a) / b); }

bool is_shape(int shape) { return shape >= 0 && shape < int(unp::building::shapes().size()); }
bool is_turn(int turn) { return turn >= 0 && turn < unp::building::kTurns; }

PackedByteArray to_packed(const std::vector<std::uint8_t> &bytes) {
	PackedByteArray out;
	out.resize(int64_t(bytes.size()));
	std::copy(bytes.begin(), bytes.end(), out.ptrw());
	return out;
}

} // namespace

Array to_arrays(const unp::building::Mesh &mesh) {
	Array out;
	if (mesh.indices.empty()) {
		return out;
	}
	PackedVector3Array points, normals;
	PackedColorArray colors;
	PackedInt32Array indices;
	points.resize(int64_t(mesh.points.size()));
	normals.resize(int64_t(mesh.points.size()));
	colors.resize(int64_t(mesh.points.size()));
	indices.resize(int64_t(mesh.indices.size()));
	Vector3 *p = points.ptrw(), *n = normals.ptrw();
	Color *c = colors.ptrw();
	for (std::size_t i = 0; i < mesh.points.size(); ++i) {
		p[i] = from_point(mesh.points[i]);
		n[i] = from_point(mesh.normals[i]);
		c[i] = Color::hex((mesh.colors[i] << 8) | 0xFF);
	}
	std::copy(mesh.indices.begin(), mesh.indices.end(), indices.ptrw());
	out.resize(Mesh::ARRAY_MAX);
	out[Mesh::ARRAY_VERTEX] = points;
	out[Mesh::ARRAY_NORMAL] = normals;
	out[Mesh::ARRAY_COLOR] = colors;
	out[Mesh::ARRAY_INDEX] = indices;
	if (mesh.bodies.size() == mesh.points.size()) { // UV2: the body, and whether the editor's grid is drawn there
		PackedVector2Array bodies;
		bodies.resize(int64_t(mesh.points.size()));
		Vector2 *b = bodies.ptrw();
		const bool grid = mesh.grid.size() == mesh.points.size();
		for (std::size_t i = 0; i < mesh.points.size(); ++i) {
			b[i] = Vector2(mesh.bodies[i], grid ? mesh.grid[i] : 1.0f);
		}
		out[Mesh::ARRAY_TEX_UV2] = bodies;
	}
	return out;
}

void UnpBuild::_bind_methods() {
	ClassDB::bind_static_method("UnpBuild", D_METHOD("get_shapes"), &UnpBuild::get_shapes);
	ClassDB::bind_static_method("UnpBuild", D_METHOD("get_shape_size", "shape", "turn"), &UnpBuild::get_shape_size);
	ClassDB::bind_static_method("UnpBuild", D_METHOD("get_shape_paints", "shape"), &UnpBuild::get_shape_paints);
	ClassDB::bind_static_method("UnpBuild", D_METHOD("get_shape_volume", "shape"), &UnpBuild::get_shape_volume);
	ClassDB::bind_static_method("UnpBuild", D_METHOD("get_shape_mesh", "shape", "turn", "size"), &UnpBuild::get_shape_mesh, DEFVAL(Vector3i()));
	ClassDB::bind_static_method("UnpBuild", D_METHOD("get_shape_meshes", "shape", "turn"), &UnpBuild::get_shape_meshes);
	ClassDB::bind_static_method("UnpBuild", D_METHOD("get_dragged_box", "shape", "turn", "at", "size", "side", "cells"), &UnpBuild::get_dragged_box);
	ClassDB::bind_static_method("UnpBuild", D_METHOD("can_stretch", "shape", "turn", "size"), &UnpBuild::can_stretch);
	ClassDB::bind_static_method("UnpBuild", D_METHOD("get_most_stretch"), &UnpBuild::get_most_stretch);
	ClassDB::bind_static_method("UnpBuild", D_METHOD("is_joint", "shape"), &UnpBuild::is_joint);
	ClassDB::bind_static_method("UnpBuild", D_METHOD("get_shape_info", "shape"), &UnpBuild::get_shape_info);
	ClassDB::bind_static_method("UnpBuild", D_METHOD("get_turn_basis", "turn"), &UnpBuild::get_turn_basis);
	ClassDB::bind_static_method("UnpBuild", D_METHOD("get_mirrored_shape", "shape", "turn", "axis"), &UnpBuild::get_mirrored_shape);
	ClassDB::bind_static_method("UnpBuild", D_METHOD("get_body_key", "body"), &UnpBuild::get_body_key);
	ClassDB::bind_static_method("UnpBuild", D_METHOD("get_joint_line", "shape", "turn"), &UnpBuild::get_joint_line);
	ClassDB::bind_static_method("UnpBuild", D_METHOD("get_shape_rods", "shape", "turn"), &UnpBuild::get_shape_rods);
	ClassDB::bind_static_method("UnpBuild", D_METHOD("turn_around", "turn", "axis", "back"), &UnpBuild::turn_around);
	ClassDB::bind_static_method("UnpBuild", D_METHOD("turn_toward", "from", "to", "turn"), &UnpBuild::turn_toward);
	ClassDB::bind_static_method("UnpBuild", D_METHOD("get_mirrored_turn", "shape", "turn", "axis"), &UnpBuild::get_mirrored_turn);
	ClassDB::bind_static_method("UnpBuild", D_METHOD("get_mirrored_paint", "shape", "turn", "axis", "paint"), &UnpBuild::get_mirrored_paint);
	ClassDB::bind_static_method("UnpBuild", D_METHOD("get_turns"), &UnpBuild::get_turns);
	ClassDB::bind_static_method("UnpBuild", D_METHOD("get_turns_like", "turn"), &UnpBuild::get_turns_like);
	ClassDB::bind_static_method("UnpBuild", D_METHOD("get_shape_key", "shape", "turn", "size"), &UnpBuild::get_shape_key);
	ClassDB::bind_static_method("UnpBuild", D_METHOD("get_same_turn", "shape", "turn"), &UnpBuild::get_same_turn);
	ClassDB::bind_static_method("UnpBuild", D_METHOD("get_retired", "name"), &UnpBuild::get_retired);
	ClassDB::bind_static_method("UnpBuild", D_METHOD("get_images", "part", "on", "at"), &UnpBuild::get_images);
	ClassDB::bind_static_method("UnpBuild", D_METHOD("get_grid"), &UnpBuild::get_grid);
	ClassDB::bind_static_method("UnpBuild", D_METHOD("get_reach"), &UnpBuild::get_reach);
	ClassDB::bind_method(D_METHOD("get_count"), &UnpBuild::get_count);
	ClassDB::bind_method(D_METHOD("get_fingerprint"), &UnpBuild::get_fingerprint);
	ClassDB::bind_method(D_METHOD("why_not", "cell", "shape", "turn", "size"), &UnpBuild::why_not, DEFVAL(Vector3i()));
	ClassDB::bind_method(D_METHOD("get_part", "cell", "turn"), &UnpBuild::get_part, DEFVAL(-1));
	ClassDB::bind_method(D_METHOD("get_keyed", "key"), &UnpBuild::get_keyed);
	ClassDB::bind_method(D_METHOD("get_placing", "groups"), &UnpBuild::get_placing);
	ClassDB::bind_method(D_METHOD("get_reached", "parts", "on", "at", "inside"), &UnpBuild::get_reached);
	ClassDB::bind_method(D_METHOD("get_mirrored_bodies", "part", "on", "side", "mirrors", "at"), &UnpBuild::get_mirrored_bodies);
	ClassDB::bind_method(D_METHOD("get_mirrored_faces", "at", "paint", "turn", "way", "on", "mirrors"), &UnpBuild::get_mirrored_faces);
	ClassDB::bind_method(D_METHOD("get_low"), &UnpBuild::get_low);
	ClassDB::bind_method(D_METHOD("get_high"), &UnpBuild::get_high);
	ClassDB::bind_method(D_METHOD("get_parts_in", "low", "high"), &UnpBuild::get_parts_in);
	ClassDB::bind_method(D_METHOD("begin"), &UnpBuild::begin);
	ClassDB::bind_method(D_METHOD("place", "cell", "shape", "turn", "body", "head", "color", "size"), &UnpBuild::place, DEFVAL(Vector3i()));
	ClassDB::bind_method(D_METHOD("remove", "at", "turn"), &UnpBuild::remove, DEFVAL(-1));
	ClassDB::bind_method(D_METHOD("set_paint", "at", "paint", "color", "turn"), &UnpBuild::set_paint, DEFVAL(-1));
	ClassDB::bind_method(D_METHOD("set_flags", "at", "flags", "turn"), &UnpBuild::set_flags, DEFVAL(-1));
	ClassDB::bind_method(D_METHOD("set_material", "at", "material", "turn"), &UnpBuild::set_material, DEFVAL(-1));
	ClassDB::bind_method(D_METHOD("get_mass"), &UnpBuild::get_mass);
	ClassDB::bind_static_method("UnpBuild", D_METHOD("get_material_density", "material"), &UnpBuild::get_material_density);
	ClassDB::bind_static_method("UnpBuild", D_METHOD("get_materials"), &UnpBuild::get_materials);
	ClassDB::bind_method(D_METHOD("reshape", "at", "turn", "to", "size"), &UnpBuild::reshape);
	ClassDB::bind_method(D_METHOD("why_not_reshape", "at", "turn", "to", "size"), &UnpBuild::why_not_reshape);
	ClassDB::bind_method(D_METHOD("merge_bodies", "a", "b"), &UnpBuild::merge_bodies);
	ClassDB::bind_method(D_METHOD("why_not_merge", "a", "b"), &UnpBuild::why_not_merge);
	ClassDB::bind_method(D_METHOD("new_body"), &UnpBuild::new_body);
	ClassDB::bind_method(D_METHOD("get_part_mesh", "at", "turn"), &UnpBuild::get_part_mesh, DEFVAL(-1));
	ClassDB::bind_method(D_METHOD("get_plane_faces", "at", "paint", "turn"), &UnpBuild::get_plane_faces, DEFVAL(-1));
	ClassDB::bind_method(D_METHOD("get_paint_faces", "which", "color", "most"), &UnpBuild::get_paint_faces);
	ClassDB::bind_method(D_METHOD("get_face_lines", "faces"), &UnpBuild::get_face_lines);
	ClassDB::bind_method(D_METHOD("get_in_the_way", "cell", "shape", "turn", "size"), &UnpBuild::get_in_the_way, DEFVAL(Vector3i()));
	ClassDB::bind_method(D_METHOD("paint_all", "color"), &UnpBuild::paint_all);
	ClassDB::bind_method(D_METHOD("paint_outside", "color"), &UnpBuild::paint_outside);
	ClassDB::bind_method(D_METHOD("replace_color", "from", "to"), &UnpBuild::replace_color);
	ClassDB::bind_method(D_METHOD("end", "most_undo"), &UnpBuild::end);
	ClassDB::bind_method(D_METHOD("undo"), &UnpBuild::undo);
	ClassDB::bind_method(D_METHOD("redo"), &UnpBuild::redo);
	ClassDB::bind_method(D_METHOD("can_undo"), &UnpBuild::can_undo);
	ClassDB::bind_method(D_METHOD("can_redo"), &UnpBuild::can_redo);
	ClassDB::bind_method(D_METHOD("forget_steps"), &UnpBuild::forget_steps);
	ClassDB::bind_method(D_METHOD("move", "by"), &UnpBuild::move);
	ClassDB::bind_method(D_METHOD("clear"), &UnpBuild::clear);
	ClassDB::bind_method(D_METHOD("get_step"), &UnpBuild::get_step);
	ClassDB::bind_method(D_METHOD("take_step", "bytes"), &UnpBuild::take_step);
	ClassDB::bind_method(D_METHOD("cast", "from", "way", "shapes"), &UnpBuild::cast, DEFVAL(PackedInt32Array()));
	ClassDB::bind_method(D_METHOD("get_chunks"), &UnpBuild::get_chunks);
	ClassDB::bind_method(D_METHOD("get_chunk_mesh", "chunk"), &UnpBuild::get_chunk_mesh);
	ClassDB::bind_method(D_METHOD("get_chunk_meshes", "chunk"), &UnpBuild::get_chunk_meshes);
	ClassDB::bind_method(D_METHOD("get_frame_for", "point"), &UnpBuild::get_frame_for);
	ClassDB::bind_method(D_METHOD("get_bodies"), &UnpBuild::get_bodies);
	ClassDB::bind_method(D_METHOD("get_body_mesh", "body"), &UnpBuild::get_body_mesh);
	ClassDB::bind_method(D_METHOD("get_volumes"), &UnpBuild::get_volumes);
	ClassDB::bind_method(D_METHOD("is_too_large_for_volumes"), &UnpBuild::is_too_large_for_volumes);
	ClassDB::bind_method(D_METHOD("get_volume_mesh", "volume", "outer"), &UnpBuild::get_volume_mesh, DEFVAL(false));
	ClassDB::bind_method(D_METHOD("get_volume_edges", "volume", "outer"), &UnpBuild::get_volume_edges, DEFVAL(false));
	ClassDB::bind_method(D_METHOD("get_volume_at", "cell"), &UnpBuild::get_volume_at);
	ClassDB::bind_method(D_METHOD("get_volume_along", "from", "way"), &UnpBuild::get_volume_along);
	ClassDB::bind_method(D_METHOD("bake", "fills"), &UnpBuild::bake, DEFVAL(Dictionary()));
	ClassDB::bind_method(D_METHOD("get_drive", "settings"), &UnpBuild::get_drive);
	ClassDB::bind_method(D_METHOD("get_wheel_room", "settings", "at"), &UnpBuild::get_wheel_room);
	ClassDB::bind_method(D_METHOD("get_shaft_fit", "on", "on_turn", "side", "point", "shape", "size", "turn", "keep_turn"), &UnpBuild::get_shaft_fit);
	ClassDB::bind_method(D_METHOD("to_bytes"), &UnpBuild::to_bytes);
	ClassDB::bind_method(D_METHOD("take_bytes", "bytes"), &UnpBuild::take_bytes);
}

PackedStringArray UnpBuild::get_shapes() {
	PackedStringArray out;
	for (const unp::building::Shape &shape : unp::building::shapes()) {
		out.push_back(String(shape.name.c_str()));
	}
	return out;
}

Vector3i UnpBuild::get_shape_size(int shape, int turn) {
	return is_shape(shape) && is_turn(turn) ? from_cell(unp::building::shapes()[std::size_t(shape)].turned[std::size_t(turn)].size) : Vector3i(1, 1, 1);
}

int UnpBuild::get_shape_paints(int shape) { return is_shape(shape) ? unp::building::shapes()[std::size_t(shape)].paints : 0; }

double UnpBuild::get_shape_volume(int shape) {
	const double cell = double(unp::building::kCell);
	return is_shape(shape) ? double(unp::building::shapes()[std::size_t(shape)].volume) * cell * cell * cell : 0.0;
}

Array UnpBuild::get_shape_mesh(int shape, int turn, const Vector3i &size) {
	if (!is_shape(shape) || !is_turn(turn) || !unp::building::can_stretch(shape, turn, to_cell(size))) {
		return Array();
	}
	unp::building::Part part;
	part.shape = std::uint16_t(shape);
	part.turn = std::uint8_t(turn);
	part.size = to_cell(size);
	return to_arrays(Build::part_mesh(part));
}

Array UnpBuild::get_shape_meshes(int shape, int turn) {
	if (!is_shape(shape) || !is_turn(turn)) {
		return Array();
	}
	unp::building::Part part;
	part.shape = std::uint16_t(shape);
	part.turn = std::uint8_t(turn);
	unp::building::Mesh glass;
	const unp::building::Mesh solid = Build::part_mesh(part, &glass);
	return Array::make(solid.indices.empty() ? Array() : to_arrays(solid), glass.indices.empty() ? Array() : to_arrays(glass));
}

Array UnpBuild::get_dragged_box(int shape, int turn, const Vector3i &at, const Vector3i &size, int side, int cells) {
	ERR_FAIL_COND_V(!is_shape(shape) || !is_turn(turn) || side < 0 || side >= unp::building::kSides, Array());
	unp::building::Cell to = to_cell(at), box = to_cell(size);
	unp::building::drag_side(shape, turn, to, box, side, cells);
	return Array::make(from_cell(to), from_cell(box));
}

bool UnpBuild::can_stretch(int shape, int turn, const Vector3i &size) { return unp::building::can_stretch(shape, turn, to_cell(size)); }

bool UnpBuild::is_joint(int shape) { return is_shape(shape) && unp::building::shapes()[std::size_t(shape)].joint != unp::building::Joint::kNone; }

Dictionary UnpBuild::get_shape_info(int shape) {
	Dictionary out;
	ERR_FAIL_COND_V(!is_shape(shape), out);
	const unp::building::Shape &of = unp::building::shapes()[std::size_t(shape)];
	out["joint"] = of.joint == unp::building::Joint::kServo ? StringName("servo") : of.joint == unp::building::Joint::kHinge ? StringName("hinge") : of.joint == unp::building::Joint::kSlider ? StringName("carriage") : StringName();
	out["track"] = of.track; // 1 a track, 2 a heavy duty one
	out["rides"] = of.rides; // of a carriage: the kind of track
	out["boxed"] = of.boxed;
	out["solid"] = of.solid;
	out["stretchy"] = of.stretchy;
	out["glass"] = of.glass;
	out["frame"] = of.frame;
	out["low"] = of.low;
	out["high"] = of.high;
	out["torque"] = of.torque;
	out["decor"] = of.decor;           // the colours of what the game draws on it (ControlLook): its last paints,
	out["decor_from"] = of.decor_from; // from this one
	PackedInt32Array decor_colors;      // each as it is placed (0xRRGGBB)
	for (int i = 0; i < of.decor; ++i) {
		decor_colors.push_back(int(of.decor_colors[std::size_t(i)]));
	}
	out["decor_colors"] = decor_colors;
	out["ladder"] = of.ladder;         // -1, or 0 a grab handle, 1 a wide one, 2 a ladder of rails
	out["grip"] = from_point(of.turned[0].joint_point); // as placed: the middle of its grip (cells)
	out["grip_span"] = of.grip_span;   // how long the grip is, across x (cells)
	return out;
}

Array UnpBuild::get_joint_line(int shape, int turn) {
	ERR_FAIL_COND_V(!is_shape(shape) || !is_turn(turn), Array());
	const unp::building::Turned &turned = unp::building::shapes()[std::size_t(shape)].turned[std::size_t(turn)];
	return Array::make(from_point(turned.joint_point), from_point(turned.joint_axis));
}

Array UnpBuild::get_shape_rods(int shape, int turn) {
	Array out;
	ERR_FAIL_COND_V(!is_shape(shape) || !is_turn(turn), out);
	for (const unp::building::Rod &rod : unp::building::shapes()[std::size_t(shape)].turned[std::size_t(turn)].rods) {
		Dictionary one;
		one["base"] = from_point(rod.base);
		one["head"] = from_point(rod.head);
		one["radius"] = rod.radius;
		one["cylinder"] = rod.cylinder;
		one["rod"] = rod.rod;
		one["axis"] = from_point(rod.axis);
		one["paint"] = rod.paint;
		out.push_back(one);
	}
	return out;
}

double UnpBuild::get_body_key(int64_t body) { return double(unp::building::body_key(std::uint32_t(body))); }

int UnpBuild::turn_around(int turn, int axis, bool back) {
	ERR_FAIL_COND_V(!is_turn(turn) || axis < 0 || axis > 2, 0);
	return unp::building::quarter_turn(turn, axis, back);
}

int UnpBuild::turn_toward(const Vector3i &from, const Vector3i &to, int turn) {
	ERR_FAIL_COND_V(!is_turn(turn), 0);
	const int first = unp::building::is_mirrored(turn) ? unp::building::kRotations : 0;
	for (int i = 0; i <= unp::building::kRotations; ++i) { // the given one first
		const int tried = i == 0 ? turn : first + i - 1;
		const Point there = unp::building::turn_point(tried, { float(from.x), float(from.y), float(from.z) });
		if (std::lround(there.x) == to.x && std::lround(there.y) == to.y && std::lround(there.z) == to.z) {
			return tried;
		}
	}
	return turn;
}

PackedInt32Array UnpBuild::get_turns_like(int turn) {
	PackedInt32Array out;
	const int first = unp::building::is_mirrored(turn) ? unp::building::kRotations : 0;
	for (int i = 0; i < unp::building::kRotations; ++i) {
		out.push_back(first + i);
	}
	return out;
}

Vector3i UnpBuild::get_shape_key(int shape, int turn, const Vector3i &size) {
	ERR_FAIL_COND_V(!is_shape(shape) || !is_turn(turn), Vector3i());
	return from_cell(unp::building::turned_of(shape, turn, to_cell(size)).key);
}

int UnpBuild::get_same_turn(int shape, int turn) {
	ERR_FAIL_COND_V(!is_shape(shape) || !is_turn(turn), 0);
	return unp::building::shapes()[std::size_t(shape)].same[std::size_t(turn)];
}

Array UnpBuild::get_retired(const String &name) {
	const unp::building::Retired *was = unp::building::find_retired(name.utf8().get_data());
	return was == nullptr ? Array() : Array::make(String(unp::building::shapes()[std::size_t(was->shape)].name.c_str()), was->turn);
}

int UnpBuild::get_mirrored_turn(int shape, int turn, int axis) {
	ERR_FAIL_COND_V(!is_shape(shape) || !is_turn(turn) || axis < 0 || axis > 2, 0);
	return unp::building::shapes()[std::size_t(shape)].mirrors[std::size_t(turn)][std::size_t(axis)].turn;
}

Basis UnpBuild::get_turn_basis(int turn) {
	ERR_FAIL_COND_V(!is_turn(turn), Basis());
	const auto column = [turn](float x, float y, float z) {
		const unp::building::Point p = unp::building::turn_point(turn, { x, y, z });
		return Vector3(p.x, p.y, p.z);
	};
	return Basis(column(1, 0, 0), column(0, 1, 0), column(0, 0, 1)); // its columns
}

int UnpBuild::get_mirrored_shape(int shape, int turn, int axis) {
	ERR_FAIL_COND_V(!is_shape(shape) || !is_turn(turn) || axis < 0 || axis > 2, shape);
	const int to = unp::building::shapes()[std::size_t(shape)].mirrors[std::size_t(turn)][std::size_t(axis)].shape;
	return to < 0 ? shape : to;
}

int UnpBuild::get_mirrored_paint(int shape, int turn, int axis, int paint) {
	ERR_FAIL_COND_V(!is_shape(shape) || !is_turn(turn) || axis < 0 || axis > 2 || paint < 0 || paint >= unp::building::kPaints, 0);
	return unp::building::shapes()[std::size_t(shape)].mirrors[std::size_t(turn)][std::size_t(axis)].paint[std::size_t(paint)];
}

namespace {

String refusal_text(Build::Refusal refusal) {
	switch (refusal) {
		case Build::Refusal::kNone: return "";
		case Build::Refusal::kTaken: return "Something is in the way.";
		case Build::Refusal::kTooFar: return "That is outside the building area.";
		case Build::Refusal::kTooMany: return String("A vehicle can have {0} parts.").format(Array::make(int64_t(Build::kMostParts)));
		case Build::Refusal::kNotOnGlass: return "A frame goes on the edge of glass.";
		default: return "There is no such part.";
	}
}

} // namespace

String UnpBuild::why_not(const Vector3i &cell, int shape, int turn, const Vector3i &size) const {
	return refusal_text(m_build.why_not(to_cell(cell), shape, turn, to_cell(size)));
}

bool UnpBuild::spot_of(const Vector3i &at, int turn, Spot &out) const {
	if (turn >= 0) {
		out = Spot{ to_cell(at), turn };
		return m_build.part(out) != nullptr;
	}
	const unp::building::Part *part = m_build.part(to_cell(at));
	if (part) {
		out = Spot{ to_cell(at), part->turn };
	}
	return part != nullptr;
}

Dictionary UnpBuild::get_part(const Vector3i &cell, int turn) const {
	Spot at;
	if (!spot_of(cell, turn, at) && (turn >= 0 || !m_build.find(to_cell(cell), at))) { // else one that has the cell
		return Dictionary();
	}
	return part_info(at);
}

Dictionary UnpBuild::get_keyed(const Vector3i &key) const {
	Spot at;
	const unp::building::Part *part = m_build.keyed(to_cell(key), at);
	return part == nullptr ? Dictionary() : part_info(at);
}

namespace {

unp::building::Mirrors mirrors_of(int on, const Vector3i &at) {
	unp::building::Mirrors out;
	for (int axis = 0; axis < 3; ++axis) {
		out.on[std::size_t(axis)] = (on >> axis & 1) != 0;
	}
	out.at = to_cell(at);
	return out;
}

// {at, shape, turn, size?}; false if there can be no such part.
bool standing_of(const Dictionary &part, unp::building::Standing &out) {
	out.at = to_cell(Vector3i(part["at"]));
	out.shape = int(part["shape"]);
	out.turn = int(part["turn"]);
	out.size = to_cell(Vector3i(part.get("size", Vector3i())));
	return is_shape(out.shape) && is_turn(out.turn) && unp::building::can_stretch(out.shape, out.turn, out.size);
}

} // namespace

Array UnpBuild::get_images(const Dictionary &part, int on, const Vector3i &at) {
	Array out;
	unp::building::Standing standing;
	out.push_back(part);
	ERR_FAIL_COND_V(!standing_of(part, standing), out);
	const unp::building::Mirrors mirrors = mirrors_of(on, at);
	std::vector<unp::building::Standing> all{ standing }; // as building::images() goes, with their colours
	for (int axis = 0; axis < 3; ++axis) {
		if (!mirrors.on[std::size_t(axis)]) {
			continue;
		}
		for (std::size_t i = 0, count = all.size(); i < count; ++i) {
			const unp::building::Standing from = all[i], image = unp::building::mirrored(from, mirrors, axis);
			all.push_back(image);
			Dictionary one = Dictionary(out[int64_t(i)]).duplicate();
			one["at"] = from_cell(image.at);
			one["shape"] = image.shape;
			one["turn"] = image.turn;
			if (one.has("paint")) {
				const PackedInt32Array was = one["paint"];
				PackedInt32Array now = was;
				for (int64_t c = 0; c < was.size(); ++c) {
					const int to = get_mirrored_paint(from.shape, from.turn, axis, int(c));
					if (to >= 0 && to < was.size()) {
						now.set(to, was[c]);
					}
				}
				one["paint"] = now;
			}
			out.push_back(one);
		}
	}
	return out;
}

Array UnpBuild::get_placing(const Array &groups) const {
	std::vector<std::vector<unp::building::Standing>> all;
	Array out;
	for (int64_t i = 0; i < groups.size(); ++i) {
		const Array group = groups[i];
		std::vector<unp::building::Standing> &list = all.emplace_back();
		for (int64_t k = 0; k < group.size(); ++k) {
			unp::building::Standing one;
			ERR_FAIL_COND_V(!standing_of(group[k], one), out);
			list.push_back(one);
		}
	}
	for (const std::vector<unp::building::Placing> &group : unp::building::plan_placing(m_build, all)) {
		PackedStringArray said;
		for (const unp::building::Placing &one : group) {
			said.push_back(one.fit == unp::building::Fit::kFits ? String() : one.fit == unp::building::Fit::kThere ? String("there") :
							one.fit == unp::building::Fit::kAlone ? String("alone") :
							one.by_new ? String("own") : refusal_text(one.why));
		}
		out.push_back(said);
	}
	return out;
}

TypedArray<Dictionary> UnpBuild::get_reached(const Array &parts, int on, const Vector3i &at, bool inside) const {
	std::vector<Spot> from;
	for (int64_t i = 0; i < parts.size(); ++i) {
		const Dictionary part = parts[i];
		from.push_back({ to_cell(Vector3i(part["at"])), int(part["turn"]) });
	}
	TypedArray<Dictionary> out;
	for (const Spot &spot : unp::building::reached(m_build, from, mirrors_of(on, at), inside ? unp::building::Reach::kInside : unp::building::Reach::kAll)) {
		out.push_back(part_info(spot));
	}
	return out;
}

PackedInt64Array UnpBuild::get_mirrored_bodies(const Dictionary &part, const Dictionary &on, const Vector3i &side, int mirrors, const Vector3i &at) const {
	PackedInt64Array out;
	unp::building::Standing standing;
	ERR_FAIL_COND_V(!standing_of(part, standing), out);
	int which = -1;
	for (int i = 0; i < unp::building::kSides; ++i) {
		which = unp::building::side_step(i) == to_cell(side) ? i : which;
	}
	const Spot spot = on.is_empty() ? Spot{ {}, -1 } : Spot{ to_cell(Vector3i(on["at"])), int(on["turn"]) };
	for (const std::uint32_t body : unp::building::mirrored_bodies(m_build, standing, std::uint32_t(int64_t(part.get("body", 0))), spot, bool(on.get("moving", false)), which, mirrors_of(mirrors, at))) {
		out.push_back(int64_t(body));
	}
	return out;
}

Array UnpBuild::get_mirrored_faces(const Vector3i &at, int paint, int turn, const Vector3 &way, int on, const Vector3i &mirrors) const {
	Array out;
	Spot spot;
	if (!spot_of(at, turn, spot)) {
		return out;
	}
	for (const auto &[part, which] : unp::building::mirrored_faces(m_build, spot, paint, { float(way.x), float(way.y), float(way.z) }, mirrors_of(on, mirrors))) {
		out.push_back(Array::make(from_cell(part.at), which, part.turn));
	}
	return out;
}

Dictionary UnpBuild::part_info(const Spot &at) const {
	Dictionary out;
	const unp::building::Part &part = *m_build.part(at);
	PackedInt32Array paint;
	for (int i = 0; i < part.form().paints; ++i) {
		paint.push_back(int32_t(part.paint[std::size_t(i)]));
	}
	out["at"] = from_cell(at.at);
	out["key"] = from_cell(Build::key_of(at, part));
	out["shape"] = part.shape;
	out["turn"] = part.turn;
	out["size"] = from_cell(part.turned().size);
	out["stretched"] = part.stretched();
	out["flags"] = part.flags;
	out["material"] = part.material;
	out["body"] = int64_t(part.body);
	out["head"] = int64_t(part.is_joint() ? part.head : 0u);
	out["paint"] = paint;
	return out;
}

Vector3i UnpBuild::get_low() const {
	Cell low, high;
	m_build.bounds(low, high);
	return from_cell(low);
}

Vector3i UnpBuild::get_high() const {
	Cell low, high;
	m_build.bounds(low, high);
	return from_cell(high);
}

TypedArray<Dictionary> UnpBuild::get_parts_in(const Vector3i &low, const Vector3i &high) const {
	TypedArray<Dictionary> out;
	for (const Spot &at : m_build.parts_in(to_cell(low.min(high)), to_cell(high.max(low)))) {
		out.push_back(part_info(at));
	}
	return out;
}

void UnpBuild::begin() { m_build.begin(); }

bool UnpBuild::place(const Vector3i &cell, int shape, int turn, int64_t body, int64_t head, int color, const Vector3i &size) {
	if (!is_shape(shape) || !is_turn(turn) || body < 0 || body > 0xFFFFFFFFll || head < 0 || head > 0xFFFFFFFFll) {
		return false;
	}
	unp::building::Part part;
	part.shape = std::uint16_t(shape);
	part.turn = std::uint8_t(turn);
	part.body = std::uint32_t(body);
	part.size = to_cell(size);
	if (part.is_joint()) {
		part.head = head > 0 && std::uint32_t(head) != part.body ? std::uint32_t(head) : m_build.new_body();
	}
	std::fill(part.paint.begin(), part.paint.begin() + part.form().paints, std::uint32_t(color) & 0xFFFFFF);
	for (int i = 0; i < part.form().paints; ++i) { // a machine's iron, a tire's rubber
		if (part.form().own_colors[std::size_t(i)] != unp::building::Shape::kPlacedColor) {
			part.paint[std::size_t(i)] = part.form().own_colors[std::size_t(i)];
		}
	}
	for (int i = 0; i < part.form().decor; ++i) { // what the game draws on it: in colours of its own
		part.paint[std::size_t(part.form().decor_from + i)] = part.form().decor_colors[std::size_t(i)];
	}
	return m_build.place(to_cell(cell), part);
}

bool UnpBuild::remove(const Vector3i &at, int turn) {
	Spot spot;
	return spot_of(at, turn, spot) && m_build.remove(spot);
}

bool UnpBuild::set_paint(const Vector3i &at, int paint, int color, int turn) {
	Spot spot;
	return spot_of(at, turn, spot) && m_build.set_paint(spot, paint, std::uint32_t(color) & 0xFFFFFF);
}

bool UnpBuild::set_flags(const Vector3i &at, int flags, int turn) {
	Spot spot;
	return spot_of(at, turn, spot) && m_build.set_flags(spot, std::uint8_t(flags & 0xFF));
}

bool UnpBuild::set_material(const Vector3i &at, int material, int turn) {
	Spot spot;
	return spot_of(at, turn, spot) && m_build.set_material(spot, material);
}

Dictionary UnpBuild::get_mass() const {
	float mass = 0;
	unp::building::Point centre;
	m_build.mass_of(mass, centre);
	Dictionary out;
	out["mass"] = mass;
	out["centre"] = Vector3(centre.x, centre.y, centre.z);
	return out;
}

double UnpBuild::get_material_density(int material) { return double(unp::building::material_density(material)); }

int UnpBuild::get_materials() { return unp::building::kMaterials; }

bool UnpBuild::reshape(const Vector3i &at, int turn, const Vector3i &to, const Vector3i &size) {
	Spot spot;
	return spot_of(at, turn, spot) && m_build.reshape(spot, to_cell(to), to_cell(size));
}

String UnpBuild::why_not_reshape(const Vector3i &at, int turn, const Vector3i &to, const Vector3i &size) const {
	Spot spot;
	if (!spot_of(at, turn, spot)) {
		return "There is no such part.";
	}
	const Build::Refusal refusal = m_build.why_not_reshape(spot, to_cell(to), to_cell(size));
	return refusal == Build::Refusal::kNoSuchPart ? String("It can't be stretched that way.") : refusal_text(refusal);
}

int UnpBuild::merge_bodies(int64_t a, int64_t b) { return m_build.merge_bodies(std::uint32_t(a), std::uint32_t(b)); }

String UnpBuild::why_not_merge(int64_t a, int64_t b) const {
	switch (m_build.why_not_merge(std::uint32_t(a), std::uint32_t(b))) {
		case Build::MergeRefusal::kNone: return "";
		case Build::MergeRefusal::kSame: return "That is the same body.";
		case Build::MergeRefusal::kOwnJoint: return "A joint's turning part can't be the same body as its base.";
		case Build::MergeRefusal::kLoop: return "These bodies are already joined by joints: one would hang on two joints.";
		default: return "There is no such body.";
	}
}

int64_t UnpBuild::new_body() const { return int64_t(m_build.new_body()); }

Array UnpBuild::get_part_mesh(const Vector3i &at, int turn) const {
	Spot spot;
	if (!spot_of(at, turn, spot)) {
		return Array();
	}
	return to_arrays(Build::part_mesh(*m_build.part(spot)));
}

Array UnpBuild::get_plane_faces(const Vector3i &at, int paint, int turn) const {
	Array out;
	Spot spot;
	if (!spot_of(at, turn, spot)) {
		return out;
	}
	for (const auto &[part, which] : m_build.plane_faces(spot, paint)) {
		out.push_back(Array::make(from_cell(part.at), which, part.turn));
	}
	return out;
}

Array UnpBuild::get_paint_faces(const String &which, int color, int most) const {
	Array out;
	if (which == "outside") {
		for (const auto &[part, paint] : m_build.outer_faces()) {
			if (out.size() >= most) {
				break;
			}
			out.push_back(Array::make(from_cell(part.at), paint, part.turn));
		}
		return out;
	}
	const bool all = which == "all";
	for (const auto &[at, part] : m_build.parts()) {
		for (int paint = 0; paint < part.form().paints && out.size() < most; ++paint) {
			if (all || part.paint[std::size_t(paint)] == (std::uint32_t(color) & 0xFFFFFFu)) {
				out.push_back(Array::make(from_cell(at.at), paint, at.turn));
			}
		}
	}
	return out;
}

PackedVector3Array UnpBuild::get_face_lines(const Array &faces) const {
	// An edge, its ends in thousandths of a cell (smaller first), and the way its face looks.
	struct Edge {
		std::array<std::int64_t, 9> key;
		bool operator==(const Edge &o) const { return key == o.key; }
	};
	struct EdgeHash {
		std::size_t operator()(const Edge &e) const {
			std::uint64_t h = 1469598103934665603ull;
			for (const std::int64_t v : e.key) {
				h = (h ^ std::uint64_t(v)) * 1099511628211ull;
			}
			return std::size_t(h);
		}
	};
	std::unordered_map<Edge, int, EdgeHash> count;
	std::vector<std::pair<Edge, std::array<unp::building::Point, 2>>> order;
	const auto round = [](float v) { return std::int64_t(std::llround(double(v) * 1000.0)); };
	for (int64_t i = 0; i < faces.size(); ++i) {
		const Array face = faces[i];
		if (face.size() < 2) {
			continue;
		}
		const Vector3i at = face[0];
		const int paint = face[1];
		Spot spot;
		if (!spot_of(at, face.size() > 2 ? int(face[2]) : -1, spot)) {
			continue;
		}
		const unp::building::Part *part = m_build.part(spot);
		const unp::building::Point corner{ float(at.x), float(at.y), float(at.z) };
		for (const unp::building::Face &one : part->turned().faces) {
			if (one.paint != paint) {
				continue;
			}
			for (std::size_t k = 0; k < one.points.size(); ++k) {
				unp::building::Point a = one.points[k] + corner, b = one.points[(k + 1) % one.points.size()] + corner;
				std::array<std::int64_t, 3> ka{ round(a.x), round(a.y), round(a.z) }, kb{ round(b.x), round(b.y), round(b.z) };
				if (kb < ka) {
					std::swap(ka, kb);
					std::swap(a, b);
				}
				Edge edge{ { ka[0], ka[1], ka[2], kb[0], kb[1], kb[2], round(one.normal.x * 0.1f), round(one.normal.y * 0.1f), round(one.normal.z * 0.1f) } };
				if (++count[edge] == 1) {
					order.push_back({ edge, { a, b } });
				}
			}
		}
	}
	PackedVector3Array out;
	for (const auto &[edge, ends] : order) {
		if (count[edge] == 1) {
			out.push_back(from_point(ends[0]) * unp::building::kCell);
			out.push_back(from_point(ends[1]) * unp::building::kCell);
		}
	}
	return out;
}

TypedArray<Dictionary> UnpBuild::get_in_the_way(const Vector3i &cell, int shape, int turn, const Vector3i &size) const {
	TypedArray<Dictionary> out;
	for (const Spot &at : m_build.in_the_way(to_cell(cell), shape, turn, to_cell(size))) {
		out.push_back(part_info(at));
	}
	return out;
}

int UnpBuild::paint_all(int color) {
	int changed = 0;
	std::vector<std::pair<Spot, int>> all;
	for (const auto &[at, part] : m_build.parts()) { // its faces: a control's knob or lens keeps its colour
		all.push_back({ at, part.form().decor > 0 ? part.form().decor_from : part.form().paints });
	}
	for (const auto &[at, paints] : all) {
		for (int i = 0; i < paints; ++i) {
			changed += m_build.set_paint(at, i, std::uint32_t(color) & 0xFFFFFF);
		}
	}
	return changed;
}

int UnpBuild::paint_outside(int color) {
	int changed = 0;
	for (const auto &[at, paint] : m_build.outer_faces()) {
		changed += m_build.set_paint(at, paint, std::uint32_t(color) & 0xFFFFFF);
	}
	return changed;
}

int UnpBuild::replace_color(int from, int to) {
	int changed = 0;
	std::vector<std::pair<Spot, int>> all;
	for (const auto &[at, part] : m_build.parts()) {
		for (int i = 0; i < part.form().paints; ++i) {
			if (part.paint[std::size_t(i)] == (std::uint32_t(from) & 0xFFFFFF)) {
				all.push_back({ at, i });
			}
		}
	}
	for (const auto &[at, paint] : all) {
		changed += m_build.set_paint(at, paint, std::uint32_t(to) & 0xFFFFFF);
	}
	return changed;
}

// A part's own chunks and those of its neighbours, whose faces it hides or shows.
TypedArray<Vector3i> UnpBuild::chunks_of(const unp::building::Step &step) {
	m_last = step;
	std::unordered_set<Cell, CellHash> seen;
	for (const unp::building::Change &change : step) {
		for (const unp::building::Part *part : { change.had ? &change.before : nullptr, change.has ? &change.after : nullptr }) {
			if (!part) {
				continue;
			}
			const Cell size = part->turned().size;
			const Cell low{ floor_div(change.at.x - 4, Build::kChunk), floor_div(change.at.y - 4, Build::kChunk), floor_div(change.at.z - 4, Build::kChunk) };
			const Cell high{ floor_div(change.at.x + size.x, Build::kChunk), floor_div(change.at.y + size.y, Build::kChunk), floor_div(change.at.z + size.z, Build::kChunk) };
			for (int x = low.x; x <= high.x; ++x) {
				for (int y = low.y; y <= high.y; ++y) {
					for (int z = low.z; z <= high.z; ++z) {
						seen.insert({ x, y, z });
					}
				}
			}
		}
	}
	TypedArray<Vector3i> out;
	for (const Cell &c : seen) {
		out.push_back(from_cell(c));
	}
	return out;
}

TypedArray<Vector3i> UnpBuild::end(int most_undo) { return chunks_of(m_build.end(most_undo)); }
TypedArray<Vector3i> UnpBuild::undo() { return chunks_of(m_build.undo()); }
TypedArray<Vector3i> UnpBuild::redo() { return chunks_of(m_build.redo()); }
void UnpBuild::move(const Vector3i &by) { m_build.move(to_cell(by)); }
void UnpBuild::clear() { m_build.clear(); }
PackedByteArray UnpBuild::get_step() const { return to_packed(Build::step_to_bytes(m_last)); }

TypedArray<Vector3i> UnpBuild::take_step(const PackedByteArray &bytes) {
	unp::building::Step done;
	m_build.take_step(bytes.ptr(), std::size_t(bytes.size()), done);
	return chunks_of(done);
}

// `shapes`: only parts of these, seen through all others; empty: every part.
Dictionary UnpBuild::cast(const Vector3 &from, const Vector3 &way, const PackedInt32Array &shapes) const {
	Dictionary out;
	unp::building::Hit hit;
	std::vector<bool> only(unp::building::shapes().size(), false);
	for (const int32_t shape : shapes) {
		if (shape >= 0 && std::size_t(shape) < only.size()) {
			only[std::size_t(shape)] = true;
		}
	}
	if (!m_build.cast({ float(from.x), float(from.y), float(from.z) }, { float(way.x), float(way.y), float(way.z) }, hit, shapes.is_empty() ? nullptr : &only)) {
		return out;
	}
	out["part"] = from_cell(hit.part);
	out["turn"] = hit.turn;
	out["free"] = from_cell(hit.free);
	out["front"] = from_cell(hit.front);
	out["side"] = from_cell(unp::building::side_step(hit.side));
	out["paint"] = hit.paint;
	out["moving"] = hit.moving;
	out["point"] = from_point(hit.point);
	out["normal"] = from_point(hit.normal);
	out["distance"] = hit.distance;
	return out;
}

TypedArray<Vector3i> UnpBuild::get_chunks() const {
	std::unordered_set<Cell, CellHash> seen;
	for (const auto &[spot, part] : m_build.parts()) {
		const Cell &at = spot.at;
		const Cell size = part.turned().size;
		for (int corner = 0; corner < 8; ++corner) { // no part is longer than a chunk (kMostStretch)
			seen.insert({ floor_div(at.x + (corner & 1 ? size.x - 1 : 0), Build::kChunk), floor_div(at.y + (corner & 2 ? size.y - 1 : 0), Build::kChunk),
					floor_div(at.z + (corner & 4 ? size.z - 1 : 0), Build::kChunk) });
		}
	}
	TypedArray<Vector3i> out;
	for (const Cell &c : seen) {
		out.push_back(from_cell(c));
	}
	return out;
}

Array UnpBuild::get_chunk_mesh(const Vector3i &chunk) const { return to_arrays(m_build.chunk_mesh(to_cell(chunk))); }

Dictionary UnpBuild::get_frame_for(const Vector3 &point) const {
	Dictionary out;
	Build::FrameSpot spot;
	const float cell = unp::building::kCell;
	if (m_build.frame_for({ float(point.x) / cell, float(point.y) / cell, float(point.z) / cell }, spot)) {
		out["at"] = Vector3i(spot.at.x, spot.at.y, spot.at.z);
		out["shape"] = spot.shape;
		out["turn"] = spot.turn;
		out["size"] = Vector3i(spot.size.x, spot.size.y, spot.size.z);
	}
	return out;
}

Array UnpBuild::get_chunk_meshes(const Vector3i &chunk) const {
	unp::building::Mesh glass;
	std::vector<unp::building::Point> lines;
	const unp::building::Mesh mesh = m_build.chunk_mesh(to_cell(chunk), &glass, &lines);
	Array out;
	out.push_back(to_arrays(mesh));
	out.push_back(to_arrays(glass));
	PackedVector3Array outline;
	for (const unp::building::Point &p : lines) {
		outline.push_back(Vector3(p.x, p.y, p.z));
	}
	out.push_back(outline);
	return out;
}

TypedArray<Dictionary> UnpBuild::get_bodies() const {
	TypedArray<Dictionary> out;
	for (const unp::building::BodyPlan &body : m_build.bodies()) {
		Dictionary one;
		one["id"] = int64_t(body.id);
		one["joint"] = from_cell(body.joint);
		one["parent"] = body.parent;
		one["kind"] = body.main ? StringName("main") : body.loose ? StringName("loose") : body.kind == unp::building::Joint::kServo ? StringName("servo") : body.kind == unp::building::Joint::kSlider ? StringName("carriage") : StringName("hinge");
		one["primary"] = body.main || body.loose || body.primary;
		one["key"] = unp::building::body_key(body.id);
		one["low"] = body.low;
		one["high"] = body.high;
		one["large"] = body.large;
		one["shape"] = body.shape;
		one["joint_turn"] = body.joint_turn;
		one["joint_key"] = from_cell(body.key);
		PackedInt32Array paint;
		for (const std::uint32_t color : body.paint) {
			paint.push_back(int32_t(color));
		}
		one["paint"] = paint;
		one["hinge"] = from_point(body.hinge);
		one["axis"] = from_point(body.axis);
		one["volume"] = body.volume;
		one["mass"] = body.mass;
		one["parts"] = body.parts;
		out.push_back(one);
	}
	return out;
}

Array UnpBuild::get_body_mesh(int body) const {
	const std::vector<unp::building::BodyPlan> plan = m_build.bodies();
	ERR_FAIL_COND_V(body < 0 || body >= int(plan.size()), Array());
	return to_arrays(m_build.body_mesh(plan, body));
}

const unp::building::Volumes &UnpBuild::volumes() const {
	if (!m_volumes_known || m_volumes_of != m_build.fingerprint()) {
		m_volumes = m_build.volumes();
		m_volumes_of = m_build.fingerprint();
		m_volumes_known = true;
	}
	return m_volumes;
}

TypedArray<Dictionary> UnpBuild::get_volumes() const {
	TypedArray<Dictionary> out;
	for (const unp::building::Volumes::One &one : volumes().list) {
		Dictionary d;
		d["first"] = from_cell(one.first);
		d["low"] = from_cell(one.low);
		d["high"] = from_cell(one.high);
		d["cells"] = int64_t(one.cells);
		d["space"] = one.space;
		d["body"] = int64_t(one.body);
		d["parts"] = int64_t(one.parts.size());
		out.push_back(d);
	}
	return out;
}

bool UnpBuild::is_too_large_for_volumes() const { return volumes().too_large; }

Array UnpBuild::get_volume_mesh(int volume, bool outer) const { return to_arrays(m_build.volume_mesh(volumes(), volume, outer)); }

PackedVector3Array UnpBuild::get_volume_edges(int volume, bool outer) const {
	PackedVector3Array out;
	for (const unp::building::Point &p : m_build.volume_edges(volumes(), volume, outer)) {
		out.push_back(Vector3(p.x, p.y, p.z));
	}
	return out;
}

int UnpBuild::get_volume_at(const Vector3i &cell) const { return volumes().at(to_cell(cell)); }

int UnpBuild::get_volume_along(const Vector3 &from, const Vector3 &way) const {
	return volumes().along({ float(from.x), float(from.y), float(from.z) }, { float(way.x), float(way.y), float(way.z) });
}

Dictionary UnpBuild::get_drive(const Dictionary &settings) const {
	unp::building::DrivePlan plan = unp::building::plan_drive(m_build, m_build.bodies());
	apply_settings(plan, settings);
	return drive_info(plan);
}

// The room the wheel at a cell needs, or all wheels of the axle or suspension arm there: {tires: [Transform3D
// of a tire, y along its axle, stretched to its size from one 1 m wide and across], parts: [what is in
// the way]}; {} if it has none.
Dictionary UnpBuild::get_wheel_room(const Dictionary &settings, const Vector3i &at) const {
	unp::building::DrivePlan plan = unp::building::plan_drive(m_build, m_build.bodies());
	apply_settings(plan, settings);
	const unp::building::Cell cell{ at.x, at.y, at.z };
	Dictionary out;
	Array tires, parts;
	std::vector<unp::building::Spot> said;
	for (std::size_t i = 0; i < plan.wheels.size(); ++i) {
		const unp::building::DrivePlan::Wheel &wheel = plan.wheels[i];
		if (!(wheel.at == cell || (wheel.axle >= 0 && plan.axles[std::size_t(wheel.axle)].at == cell) || (wheel.arm >= 0 && plan.arms[std::size_t(wheel.arm)].at == cell))) {
			continue;
		}
		const unp::building::WheelRoom room = unp::building::wheel_room(m_build, plan, int(i));
		const float across = wheel.size * wheel.fill;
		for (const unp::building::WheelRoom::Tire &tire : room.tires) {
			const Vector3 axle(tire.axle.x, tire.axle.y, tire.axle.z), up(0, 1, 0);
			tires.push_back(Transform3D(Basis(up * across, axle * wheel.width, up.cross(axle) * across), Vector3(tire.middle.x, tire.middle.y, tire.middle.z)));
		}
		for (const Spot &spot : room.in_the_way) {
			if (std::find(said.begin(), said.end(), spot) == said.end()) {
				said.push_back(spot);
				parts.push_back(get_part(Vector3i(spot.at.x, spot.at.y, spot.at.z), spot.turn));
			}
		}
	}
	if (!tires.is_empty()) {
		out["tires"] = tires;
		out["parts"] = parts;
	}
	return out;
}

// Where a part goes for its shaft to meet one of the part at `on` ({at, turn}), {} if none could:
// unp::building::fit_shaft(). `point` in metres, `size` as the part is made (0: its own).
Dictionary UnpBuild::get_shaft_fit(const Vector3i &on, int on_turn, const Vector3i &side, const Vector3 &point, int shape, const Vector3i &size, int turn, bool keep_turn) const {
	Dictionary out;
	Spot spot;
	ERR_FAIL_COND_V(!is_shape(shape) || !is_turn(turn), out);
	if (!spot_of(on, on_turn, spot)) {
		return out;
	}
	int pointed = 0;
	for (int axis = 0; axis < 3; ++axis) {
		if (side[axis] != 0) {
			pointed = axis * 2 + (side[axis] > 0 ? 1 : 0);
		}
	}
	unp::building::ShaftFit fit;
	const unp::building::Point at = unp::building::Point{ float(point.x), float(point.y), float(point.z) } * (1.0f / unp::building::kCell);
	if (unp::building::fit_shaft(m_build, spot, pointed, at, shape, to_cell(size), turn, keep_turn, fit)) {
		out["at"] = from_cell(fit.at);
		out["turn"] = fit.turn;
	}
	return out;
}

Ref<UnpBakedVehicle> UnpBuild::bake(const Dictionary &fills) const {
	Ref<UnpBakedVehicle> out;
	out.instantiate();
	std::vector<std::pair<unp::building::Cell, unp::building::Fill>> marks;
	const Array keys = fills.keys();
	for (int64_t i = 0; i < keys.size(); ++i) {
		const Variant kind = fills[keys[i]];
		if (keys[i].get_type() != Variant::VECTOR3I || (kind.get_type() != Variant::INT && kind.get_type() != Variant::FLOAT)) {
			continue;
		}
		const int k = int(kind);
		if (k == 1 || k == 2) {
			marks.push_back({ to_cell(keys[i]), k == 1 ? unp::building::Fill::kSolid : unp::building::Fill::kHidden });
		}
	}
	out->set_dry(m_build.dry_spaces(volumes()));
	if (marks.empty()) {
		out->bake(m_build, nullptr);
	} else {
		const unp::building::Filling filling = m_build.filling(marks);
		out->bake(m_build, &filling);
	}
	return out;
}

PackedByteArray UnpBuild::to_bytes() const { return to_packed(m_build.to_bytes()); }
bool UnpBuild::take_bytes(const PackedByteArray &bytes) { return m_build.take_bytes(bytes.ptr(), std::size_t(bytes.size())); }

} // namespace unp::gdext
