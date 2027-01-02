#pragma once
// What every building and every other thing people put into the world is made from: boxes, roofs,
// cylinders and flat plates. One description gives everything that is needed of it:
//
//   near    the model as it is seen close by, in parts. Each part knows its middle and when its
//           turn comes, which is all that the shared effects need (assembly.gdshaderinc): the same
//           few lines of shader put a house, a trench or a vehicle together and let them fall apart.
//   far     only its large shapes, for a distance, with the places of its windows on them.
//   solid   what things bump into: a few boxes, roofs, ramps and cylinders, never the model itself.
//
// Metres, +y up, the front toward +z, the floor at y = 0. Everything stands a little way into the
// ground (kSkirt), so no gap shows on a slope.

#include "core/worldgen/noise.h"

#include <cstdint>
#include <vector>

namespace unp::structures {

struct V3 {
	float x = 0.0f, y = 0.0f, z = 0.0f;
	V3 operator+(const V3 &o) const { return { x + o.x, y + o.y, z + o.z }; }
	V3 operator-(const V3 &o) const { return { x - o.x, y - o.y, z - o.z }; }
	V3 operator*(float k) const { return { x * k, y * k, z * k }; }
};
V3 cross(const V3 &a, const V3 &b);
float dot(const V3 &a, const V3 &b);
V3 normalized(const V3 &v);

// What a face is made of. The colours come from the palette (palette.h), by builder, region and holder.
enum class Slot : std::uint8_t { Primary, Secondary, Trim, Roof, Accent, Glass, Metal, Concrete, Dark, Wood, Earth, Lamp, Canvas, Sign, Count };

constexpr float kSkirt = 2.0f; // metres walls go on below the floor

struct Mesh {
	std::vector<float> positions, normals; // x, y, z each
	std::vector<float> parts;              // for each corner: the middle of its part (x, y, z), its turn 0..1
	std::vector<float> walls;              // far: metres along the wall and up it, height of a storey, width of a bay (0: no windows);
	                                       // near: on a sign, the place on it (0..1 across and up), its width and height, else 0
	std::vector<std::uint8_t> slots;       // Slot
	std::vector<std::int32_t> indices;
	int triangles() const { return int(indices.size() / 3); }
};

struct Solid {
	enum Kind : std::uint8_t { Box, RoofX, RoofZ, RampUpX, RampUpZ, RampDownX, RampDownZ, Heap, Cylinder };
	Kind kind = Box; // RoofX: its ridge runs along x. RampUpX: highest where x is. Heap: a point in the middle.
	V3 lo, hi;
	std::vector<V3> corners() const; // of the convex shape it is
};

// Which side of a box: front (+z), back, left (-x), right.
enum class Side : std::uint8_t { Front, Back, Left, Right };

struct Shape {
	Mesh near, far;
	std::vector<Solid> solids;
	V3 lo, hi; // around the near model, without what is below the floor
};

class Kit {
public:
	Kit(Shape &shape, std::uint32_t seed) : rng(seed), m_shape(shape) {}

	worldgen::Rng rng;

	// Until the next call everything belongs to one part.
	void begin_part() { ++m_part, m_joined = true; }
	void end_part() { m_joined = false; }

	void face(Slot slot, const std::vector<V3> &points); // flat, anticlockwise seen from outside
	void box(Slot slot, V3 lo, V3 hi, Slot top = Slot::Count);
	void gable(V3 lo, V3 hi, bool along_x, float over = 0.4f, Slot roof = Slot::Roof, Slot wall = Slot::Primary); // from the walls' top lo.y to the ridge hi.y
	void hip(V3 lo, V3 hi, float over = 0.4f, Slot roof = Slot::Roof);
	void cylinder(Slot slot, float x, float z, float y0, float y1, float r0, float r1 = -1.0f, int sides = 12, Slot top = Slot::Count);
	void beam(Slot slot, V3 from, V3 to, float width);
	void vault(V3 lo, V3 hi, int bands, Slot roof, Slot wall); // half round, along z

	// The body of a building: a box that is solid and seen from afar.
	void body(V3 lo, V3 hi, Slot slot = Slot::Primary, Slot top = Slot::Roof);
	void base(V3 lo, V3 hi); // a band of the second colour around its foot
	void parapet(V3 lo, V3 hi, float height = 0.6f); // around a flat roof at lo.y
	// The same shapes for a distance and to bump into.
	void far_box(Slot slot, V3 lo, V3 hi, Slot top = Slot::Roof, float storey = 0.0f, float bay = 0.0f, float from = 0.0f);
	void far_gable(V3 lo, V3 hi, bool along_x, Slot roof = Slot::Roof, Slot wall = Slot::Primary);
	void solid(Solid::Kind kind, V3 lo, V3 hi) { m_shape.solids.push_back({ kind, lo, hi }); }

	// Flat things on a wall. `at`: where the wall is, `along`: their middle along it, `y`: their foot.
	void plate(Slot slot, Side side, float at, float along, float y, float width, float height, float out = 0.06f);
	void window(Side side, float at, float along, float y, float width = 1.0f, float height = 1.4f);
	void door(Side side, float at, float along, float y = 0.0f, float width = 1.0f, float height = 2.2f);
	// Storeys of windows all round a body, as far_box() paints them from afar. `skip_door`: none there.
	void windows(V3 lo, V3 hi, int storeys, float storey, float bay = 3.0f, const char *sides = "fblr", float width = 1.0f, float height = 1.4f, bool skip_door = false);
	void sign(Side side, float at, float along, float y, float width, float height = 0.8f);
	void awning(float x0, float x1, float z, float y, float deep = 1.4f);
	void chimney(float x, float z, float y0, float y1, float width = 0.8f);

	// What is left: walls with a broken top, rubble, beams.
	void broken_wall(V3 from, V3 to, float height_from, float height_to, Slot slot = Slot::Primary, float thick = 0.35f);
	void heap(float x, float z, float half_x, float half_z, float height, Slot slot = Slot::Secondary); // solid too
	// The usual ruin of a house: its back and one side still stand, the rest lies in front.
	void ruin(V3 lo, V3 hi, float height);
	// Of a tall one: the lower floors stand, `stump` metres high, with rubble around.
	void stump(V3 lo, V3 hi, float stump);

	void finish(); // works out the middles of the parts and their turns

private:
	void quad(Mesh &mesh, Slot slot, const V3 *points, int count, const float *wall = nullptr);

	Shape &m_shape;
	int m_part = 0;
	bool m_joined = false;
	std::vector<int> m_part_of; // of each corner of the near mesh
};

} // namespace unp::structures
