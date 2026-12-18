#pragma once
// The world's weather for GDScript (see core/worldgen/weather.h). It only answers questions about
// a place at a moment, so any thread may ask. `clock`: the world's, in seconds.
// `settings`: [natural, storms, intensity, clouds, wind], each 0..1 (WeatherSettings).
#include <godot_cpp/classes/image.hpp>
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>

#include "core/worldgen/weather.h"

#include <memory>

namespace unp::gdext {
using namespace godot;

class UnpWeather : public RefCounted {
	GDCLASS(UnpWeather, RefCounted)

public:
	// `side`: metres, of the world's map.
	void create(int64_t seed, double side);
	bool is_created() const { return m_weather != nullptr; }
	// [cloud, rain, storm, tower, wind x, wind z] at world metres; the first four 0..1, wind in m/s.
	PackedFloat32Array sample(double x, double z, double clock, const PackedFloat32Array &settings) const;
	// [storms, intensity, clouds, wind]: the settings that give about what the natural weather
	// is like at a place now.
	PackedFloat32Array natural_choices(double x, double z, double clock) const;
	static float gust(double x, double z, double clock);
	// m/s, x and z: how the weather moves along, storms and clouds alike.
	Vector2 drift() const;
	// RGBA8: cloud, rain, storm, tower over a square of `extent` metres around (x, z).
	Ref<Image> picture(double x, double z, double extent, int resolution, double clock, const PackedFloat32Array &settings) const;

	// The same for the whole world: as a square like the map's, or unrolled (width x width / 2).
	Ref<Image> whole_picture(int resolution, double clock, const PackedFloat32Array &settings) const;
	static Ref<Image> unroll(const Ref<Image> &whole_picture, int width);

	const std::shared_ptr<const unp::worldgen::Weather> &weather() const { return m_weather; }
	static unp::worldgen::WeatherSettings to_settings(const PackedFloat32Array &settings);

protected:
	static void _bind_methods();

private:
	std::shared_ptr<const unp::worldgen::Weather> m_weather;
	double m_side = 0.0;
};

} // namespace unp::gdext
