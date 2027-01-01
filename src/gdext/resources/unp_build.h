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
// it spawns. Cells are whole numbers, positions metres. Parts are known by the cell of their low corner
// and their turn: two can begin in one cell if they are turned differently and don't meet. Where a
// method takes `turn` = -1, it means the part that begins in that cell (of the lowest turn, if several
// do). A part can be stretched: its `size` is then its box, else Vector3i.ZERO (or its own size).
// Colours are 0xRRGGBB. The kinds of part are numbers: see get_shapes().
class UnpBuild : public RefCounted {
	GDCLASS(UnpBuild, RefCounted)

public:
	static PackedStringArray get_shapes();
	static Vector3i get_shape_size(int shape, int turn, int setup);
	static int get_shape_paints(int shape);
	static double get_shape_volume(int shape); // m^3
	static Array get_shape_mesh(int shape, int turn, const Vector3i &size, int setup); // for ArrayMesh, the low corner at 0
	static Array get_shape_meshes(int shape, int turn); // [the same but its glass, its glass] ([] where it has none)
	// Whether a part can be stretched to that box (Vector3i.ZERO: as it is).
	static bool can_stretch(int shape, int turn, const Vector3i &size);
	// [at, size]: the box a part has once a side of its own is dragged out by `cells` (building::drag_side()).
	static Array get_dragged_box(int shape, int turn, const Vector3i &at, const Vector3i &size, int side, int cells);
	static int get_most_stretch() { return unp::building::kMostStretch; }
	static bool is_joint(int shape);
	// {joint: &"servo", &"hinge" or &"", boxed, solid, stretchy, low, high (radians a hinge turns)}
	static Dictionary get_shape_info(int shape);
	static double get_body_key(int64_t body);
	// What the turning half of a servo or hinge turns around in this turn: [point, axis], in cells.
	static Array get_joint_line(int shape, int turn);
	// The pistons of a joint, only drawn (Rod in parts.h): {base, head, axis (cells of the part turned
	// so), radius, cylinder, rod (cells), paint (which of the part's colours)} each; none for other parts.
	static Array get_shape_rods(int shape, int turn);
	static int get_turns() { return unp::building::kTurns; }
	// The ways a part can be turned without mirroring it, those of `turn` (0..23, or 24..47 if it is mirrored).
	static PackedInt32Array get_turns_like(int turn);
	static int turn_around(int turn, int axis, bool back);
	static Basis get_turn_basis(int turn); // what a turn does to a part (about its own corner)
	// `turn` if it turns the direction `from` toward `to`, else the first one that does (mirrored as `turn` is).
	static int turn_toward(const Vector3i &from, const Vector3i &to, int turn);
	// The mirror image of a part: what part, its turn, and [paint -> paint].
	static int get_mirrored_shape(int shape, int turn, int axis); // itself, but for a window's frames
	static int get_mirrored_turn(int shape, int turn, int axis);
	static int get_mirrored_paint(int shape, int turn, int axis, int paint);
	// The cell the settings and links of a part go by (get_part()'s `key`), from its low corner. `size`: ZERO its own.
	static Vector3i get_shape_key(int shape, int turn, const Vector3i &size, int setup);
	// The first turn a part looks and works the same in (a block: 0). One that is its own mirror image
	// needs no mirrored turn.
	static int get_same_turn(int shape, int turn);
	// What a part there no longer is under that name is now: [name, turn (then turned as it was), setup], [] if none.
	static Array get_retired(const String &name);
	static double get_grid() { return double(unp::building::kCell); }
	static int get_reach() { return unp::building::Build::kReach; }

	int get_count() const { return int(m_build.count()); }
	std::int64_t get_fingerprint() const { return std::int64_t(m_build.fingerprint()); }
	// "" or why a part can't go there.
	String why_not(const Vector3i &cell, int shape, int turn, const Vector3i &size, int setup) const;
	// What is there: {at, key (the cell its settings and links go by), shape, turn, size (its box), stretched, flags, material, body, head, paint: colours}; {}
	// if nothing. With turn -1 and no part beginning there, a part that has the cell.
	Dictionary get_part(const Vector3i &cell, int turn) const;
	// The part whose settings and links go by this cell (get_part()'s `key`), {} if none does. Where two
	// parts begin in one cell only one of them fills it: that one.
	Dictionary get_keyed(const Vector3i &key) const;
	// Mirrors for the methods below: `on` has bit 1, 2, 4 for x, y, z; `at` where each stands, in half cells.
	// The part and its images ({at, shape, turn, size}, whatever else it has kept; its `paint` as in a mirror), itself first.
	static Array get_images(const Dictionary &part, int on, const Vector3i &at);
	// What can be placed of groups of parts, each a part and its images (building::plan_placing()): one
	// list for each, of "" (it goes in), "there" (the same part is there), "alone" (it would, but
	// one of its images can't), "own" (its own images or those of a part before are in its way) or why it can't.
	Array get_placing(const Array &groups) const;
	// The parts given ([{at, turn}]) and what is where their images would be; `inside`: only what is all in it.
	TypedArray<Dictionary> get_reached(const Array &parts, int on, const Vector3i &at, bool inside) const;
	// The bodies of a new part ({at, shape, turn, size?, body}) and its images, put on the part `on` ({at, turn, moving}; {}: on
	// none) against its side that looks `side` (building::mirrored_bodies()).
	PackedInt64Array get_mirrored_bodies(const Dictionary &part, const Dictionary &on, const Vector3i &side, int mirrors, const Vector3i &at) const;
	// A face and those painted with it on the other sides, as get_plane_faces() gives them. `way`: which
	// way it looks (zero: any).
	Array get_mirrored_faces(const Vector3i &at, int paint, int turn, const Vector3 &way, int on, const Vector3i &mirrors) const;
	Vector3i get_low() const;
	Vector3i get_high() const; // the last cells
	// Every part with a cell in the box, as get_part() gives it.
	TypedArray<Dictionary> get_parts_in(const Vector3i &low, const Vector3i &high) const;

	// Everything between begin() and end() is one step for undo(). end(), undo(), redo() and
	// take_step() return the chunks to draw again.
	void begin();
	// `body`: what it belongs to (0 the main one); `head`: a joint's turning half, 0 for a new body.
	bool place(const Vector3i &cell, int shape, int turn, int64_t body, int64_t head, int color, const Vector3i &size, int setup);
	bool remove(const Vector3i &at, int turn);
	bool set_paint(const Vector3i &at, int paint, int color, int turn);
	bool set_flags(const Vector3i &at, int flags, int turn);
	// What a part is made of (unp::building::kMaterials; 0 light alloy, 1 wood, 2 aluminium, 3 steel).
	bool set_material(const Vector3i &at, int material, int turn);
	// {mass: kg, centre: Vector3, metres} of every part.
	Dictionary get_mass() const;
	static double get_material_density(int material); // kg/m^3
	static int get_materials();
	// A part stretched: its box made `size`, its low corner moved to `to`, everything else kept.
	bool reshape(const Vector3i &at, int turn, const Vector3i &to, const Vector3i &size);
	String why_not_reshape(const Vector3i &at, int turn, const Vector3i &to, const Vector3i &size) const;
	int merge_bodies(int64_t a, int64_t b);
	String why_not_merge(int64_t a, int64_t b) const;
	int64_t new_body() const;
	Array get_part_mesh(const Vector3i &at, int turn) const; // one part with its colours, its low corner at 0
	// Faces are [part, paint, turn] below.
	Array get_plane_faces(const Vector3i &at, int paint, int turn) const;
	// Faces as painting would change them: "outside" (seen from outside), "same" (of this colour) or
	// "all", at most `most`.
	Array get_paint_faces(const String &which, int color, int most) const;
	// The outline of faces as pairs of points, metres: edges between faces of the list that lie side
	// by side the same way are left out.
	PackedVector3Array get_face_lines(const Array &faces) const;
	// The parts a part would go into there, as get_part() gives them.
	TypedArray<Dictionary> get_in_the_way(const Vector3i &cell, int shape, int turn, const Vector3i &size, int setup) const;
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

	// {part, turn (with `part`, which one), free, front, side: Vector3i (the way out), paint, moving,
	// point, normal, distance}, or {}.
	Dictionary cast(const Vector3 &from, const Vector3 &way, const PackedInt32Array &shapes) const;

	TypedArray<Vector3i> get_chunks() const;
	Array get_chunk_mesh(const Vector3i &chunk) const; // [] if there is nothing in it
	// [what get_chunk_mesh() gives, the same for its glass, the outlines of its glass parts (pairs of points)]
	Array get_chunk_meshes(const Vector3i &chunk) const;
	// Where a frame goes on the glass at `point` (metres, on it): {at, shape, turn, size}, {} if none.
	Dictionary get_frame_for(const Vector3 &point) const;

	// The bodies it is made of: {joint: Vector3i, parent, kind: &"main", &"pivot" or &"rotor", hinge, axis, volume, parts}.
	TypedArray<Dictionary> get_bodies() const;
	Array get_body_mesh(int body) const;

	// Spaces closed off on every side (Volumes, build.h): {first: Vector3i (its first cell, where a
	// mark for it goes), low, high (its cells' box), cells, space (m^3), body, parts (that stand in
	// it)}. [] if there are none, or too many cells to look at (is_too_large_for_volumes()). Found
	// again only when the parts have changed.
	TypedArray<Dictionary> get_volumes() const;
	bool is_too_large_for_volumes() const;
	Array get_volume_mesh(int volume, bool outer = false) const; // its walls from inside (outer: a hidden one's own walls taken in), for ArrayMesh
	PackedVector3Array get_volume_edges(int volume, bool outer = false) const; // where those walls fold or end: pairs of ends, metres
	int get_volume_at(const Vector3i &cell) const; // -1: none
	int get_volume_along(const Vector3 &from, const Vector3 &way) const; // the first on a ray, metres; -1: none

	// Makes it ready for the world (each part as heavy as its material). Takes a while if it is large; on any thread, as
	// long as nothing changes the build meanwhile. `fills`: Vector3i (a cell in a space) -> 1 (solid)
	// or 2 (solid and hidden); other spaces stay rooms.
	Ref<UnpBakedVehicle> bake(const Dictionary &fills = Dictionary()) const;

	// What its machines make together, with the settings of its parts (drive_info.h). Found anew each time.
	Dictionary get_drive(const Dictionary &settings) const;
	Dictionary get_wheel_room(const Dictionary &settings, const Vector3i &at) const;
	Dictionary get_shaft_fit(const Vector3i &on, int on_turn, const Vector3i &side, const Vector3 &point, int shape, const Vector3i &size, int turn, bool keep_turn, int setup) const;

	// Engines (core/building/engines.h). A crankshaft's section has a `setup` (get_part()), which says what
	// cylinders it has; what is called a layout here is that in directions of the vehicle, the same for all sections
	// of an engine: {radial, places (bits: every 30 degrees from get_engine_frame()'s y toward its x), intakes,
	// edge, cylinders, head, liquid}. Sections are parts as get_part() gives them.
	static Dictionary get_engine_size(int size); // {across, length, reach (cells), litres, limit, idle, counts (radial ones)}
	static Dictionary read_setup(int shape, int turn, int setup);
	static int make_setup(int shape, int turn, const Dictionary &layout);
	static Basis get_engine_frame(int turn);
	// The sections of the engine that the one in a cell is of (-1: the one whose settings go by that cell, too), [] if it is of none.
	Array get_engine_at(const Vector3i &cell, int turn) const;
	Dictionary get_engine_figures(const Array &sections, const Dictionary &settings) const;
	// Where manifolds go for the cylinder nearest `point` (metres): parts to place, one for each cylinder of its bank.
	Array get_manifolds_for(const Vector3i &on, int on_turn, const Vector3 &point, int shape) const;
	Array get_manifolds_on(const Array &sections) const;
	// Other setups for sections, and which parts go for it (Build::refit()).
	Array get_refit_cost(const Array &sections, const PackedInt32Array &setups) const;
	String why_not_refit(const Array &sections, const PackedInt32Array &setups) const;
	bool refit(const Array &sections, const PackedInt32Array &setups);
	// Of take_bytes(): cells that settings went by -> those they go by now (Build::moved_keys()).
	Dictionary get_moved_keys() const;
	// The ends of engines, where shafts go on: [point, way (metres, unit), radius]; a section's alone.
	Array get_couplings() const;
	static Array get_shape_couplings(int shape, int turn, int setup);
	// The edges of what a machine takes up, two points each (metres from its low corner).
	static PackedVector3Array get_shape_outline(int shape, int turn, int setup);

	PackedByteArray to_bytes() const;
	bool take_bytes(const PackedByteArray &bytes);

	const unp::building::Build &build() const { return m_build; }

protected:
	static void _bind_methods();

private:
	TypedArray<Vector3i> chunks_of(const unp::building::Step &step);
	// The part meant by a cell and a turn (-1: the one that begins there); false if none.
	bool spot_of(const Vector3i &at, int turn, unp::building::Spot &out) const;
	Dictionary part_info(const unp::building::Spot &at) const;
	std::vector<unp::building::Spot> spots_of(const godot::Array &parts) const;

	const unp::building::Volumes &volumes() const; // found again when the parts have changed

	unp::building::Build m_build;
	unp::building::Step m_last;
	mutable unp::building::Volumes m_volumes;
	mutable std::uint64_t m_volumes_of = 0; // the fingerprint they are of
	mutable bool m_volumes_known = false;
};

} // namespace unp::gdext
