#pragma once
// The world's weather for GDScript (see core/worldgen/weather.h). It only answers questions about
// a place at a moment, so any thread may ask.
// `moment`: [clock in seconds, time of day 0..1] and then for every LocalWeather ten numbers: x, z,
// from, until, ground, cloud, rain, fog, wind, heading (negative: as it is by itself).
#include <godot_cpp/classes/image.hpp>
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/packed_float64_array.hpp>

#include "core/worldgen/weather.h"
#include "gdext/resources/unp_world_map.h"

#include <memory>

namespace unp::gdext {
using namespace godot;

class UnpWeather : public RefCounted {
	GDCLASS(UnpWeather, RefCounted)

public:
	// `storms`: off for worlds that have only fair weather by themselves.
	void create(const Ref<UnpWorldMap> &map, bool storms);
	bool is_created() const { return m_weather != nullptr; }
	// [cloud, rain, storm, tower, wind x, wind z, fog] at world metres; wind in m/s, the rest 0..1.
	PackedFloat32Array sample(double x, double z, const PackedFloat64Array &moment) const;
	static float gust(double x, double z, double clock);
	// m/s, x and z: how the weather moves along, storms and clouds alike.
	Vector2 drift() const;
	// RGBA8: cloud, rain, storm, tower over a square of `extent` metres around (x, z).
	Ref<Image> picture(double x, double z, double extent, int resolution, const PackedFloat64Array &moment) const;
	// Half floats: fog 0..1, altitude up to which it lies, wind x and z.
	Ref<Image> air_picture(double x, double z, double extent, int resolution, const PackedFloat64Array &moment) const;

	// The first for the whole world: as a square like the map's, or unrolled (width x width / 2).
	Ref<Image> whole_picture(int resolution, const PackedFloat64Array &moment) const;
	static Ref<Image> unroll(const Ref<Image> &whole_picture, int width);

	const std::shared_ptr<const unp::worldgen::Weather> &weather() const { return m_weather; }
	static unp::worldgen::WeatherMoment to_moment(const PackedFloat64Array &moment);

protected:
	static void _bind_methods();

private:
	std::shared_ptr<const unp::worldgen::Weather> m_weather;
	double m_side = 0.0;
};

} // namespace unp::gdext
