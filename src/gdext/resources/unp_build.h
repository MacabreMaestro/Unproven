#pragma once
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/basis.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/packed_string_array.hpp>
#include <godot_cpp/variant/typed_array.hpp>
#include <godot_cpp/variant/vector3i.hpp>

#include "core/building/build.h"

namespace unp::gdext {
using namespace godot;

class UnpBakedVehicle;
Array to_arrays(const unp::building::Mesh &mesh); // for ArrayMesh, [] if it is empty

// Something built from parts on a grid (core/building/build.h), for the vehicle editor and for what
// it spawns. Cells are whole numbers, positions metres. Parts are known by the cell of their low corner.
// Colours are 0xRRGGBB. The kinds of part are numbers: see get_shapes().
class UnpBuild : public RefCounted {
	GDCLASS(UnpBuild, RefCounted)

public:
	static PackedStringArray get_shapes();
	static Vector3i get_shape_size(int shape, int turn);
	static int get_shape_paints(int shape);
	static double get_shape_volume(int shape); // m^3
	static Array get_shape_mesh(int shape, int turn); // for ArrayMesh, the low corner at 0
	static bool is_joint(int shape);
	// {joint: &"servo", &"hinge" or &"", boxed, solid, low, high (radians a hinge turns)}
	static Dictionary get_shape_info(int shape);
	static double get_body_key(int64_t body);
	// What the turning half of a servo or hinge turns around in this turn: [point, axis], in cells.
	static Array get_joint_line(int shape, int turn);
	static int turn_around(int turn, int axis, bool back);
	static Basis get_turn_basis(int turn); // what a turn does to a part (about its own corner)
	// `turn` if it turns the direction `from` toward `to`, else the first one that does.
	static int turn_toward(const Vector3i &from, const Vector3i &to, int turn);
	// The mirror image of a part: what part, its turn, and [paint -> paint].
	static int get_mirrored_shape(int shape, int turn, int axis); // the other hand, or itself
	static int get_mirrored_turn(int shape, int turn, int axis);
	static int get_mirrored_paint(int shape, int turn, int axis, int paint);
	static double get_grid() { return double(unp::building::kCell); }
	static int get_reach() { return unp::building::Build::kReach; }

	int get_count() const { return int(m_build.count()); }
	std::int64_t get_fingerprint() const { return std::int64_t(m_build.fingerprint()); }
	// "" or why a part can't go there.
	String why_not(const Vector3i &cell, int shape, int turn) const;
	// What is there: {at, shape, turn, on_joint, joint, paint: colours}; {} if nothing.
	Dictionary get_part(const Vector3i &cell) const;
	Vector3i get_low() const;
	Vector3i get_high() const; // the last cells
	TypedArray<Vector3i> get_parts_in(const Vector3i &low, const Vector3i &high) const;

	// Everything between begin() and end() is one step for undo(). end(), undo(), redo() and
	// take_step() return the chunks to draw again.
	void begin();
	// `body`: what it belongs to (0 the main one); `head`: a joint's turning half, 0 for a new body.
	bool place(const Vector3i &cell, int shape, int turn, int64_t body, int64_t head, int color);
	bool remove(const Vector3i &at);
	bool set_paint(const Vector3i &at, int paint, int color);
	bool set_flags(const Vector3i &at, int flags);
	int merge_bodies(int64_t a, int64_t b);
	String why_not_merge(int64_t a, int64_t b) const;
	int64_t new_body() const;
	Array get_part_mesh(const Vector3i &at) const; // one part with its colours, its low corner at 0
	Array get_plane_faces(const Vector3i &at, int paint) const; // [[part, paint], ...]
	// Faces as painting would change them: "outside" (seen from outside), "same" (of this colour) or
	// "all", at most `most`: [[part, paint], ...].
	Array get_paint_faces(const String &which, int color, int most) const;
	// The outline of faces ([[part, paint], ...]) as pairs of points, metres: edges between faces
	// of the list that lie side by side the same way are left out.
	PackedVector3Array get_face_lines(const Array &faces) const;
	TypedArray<Vector3i> get_parts_at(const Vector3i &cell) const;
	TypedArray<Vector3i> get_in_the_way(const Vector3i &cell, int shape, int turn) const;
	// Every face, those that can be seen from outside, or those of one colour. How many changed.
	int paint_all(int color);
	int paint_outside(int color);
	int replace_color(int from, int to);
	TypedArray<Vector3i> end(int most_undo);
	TypedArray<Vector3i> undo();
	TypedArray<Vector3i> redo();
	bool can_undo() const { return m_build.can_undo(); }
	bool can_redo() const { return m_build.can_redo(); }
	void forget_steps() { m_build.forget_steps(); }
	void move(const Vector3i &by);
	void clear();
	// The last step, undone or redone ones too, for other players; and taking one of theirs.
	PackedByteArray get_step() const;
	TypedArray<Vector3i> take_step(const PackedByteArray &bytes);

	// {part, free, side: Vector3i (the way out), paint, moving, point, normal, distance}, or {}.
	Dictionary cast(const Vector3 &from, const Vector3 &way) const;

	TypedArray<Vector3i> get_chunks() const;
	Array get_chunk_mesh(const Vector3i &chunk) const; // [] if there is nothing in it

	// The bodies it is made of: {joint: Vector3i, parent, kind: &"main", &"pivot" or &"rotor", hinge, axis, volume, parts}.
	TypedArray<Dictionary> get_bodies() const;
	Array get_body_mesh(int body) const;

	// Makes it ready for the world (density in kg/m^3). Takes a while if it is large; on any thread, as
	// long as nothing changes the build meanwhile.
	Ref<UnpBakedVehicle> bake(double density) const;

	PackedByteArray to_bytes() const;
	bool take_bytes(const PackedByteArray &bytes);

	const unp::building::Build &build() const { return m_build; }

protected:
	static void _bind_methods();

private:
	TypedArray<Vector3i> chunks_of(const unp::building::Step &step);

	unp::building::Build m_build;
	unp::building::Step m_last;
};

} // namespace unp::gdext
