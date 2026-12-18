#include "gdext/resources/unp_weather.h"

#include <godot_cpp/core/class_db.hpp>

#include "core/worldgen/world_map.h"

#include <cstring>
#include <vector>

namespace unp::gdext {

namespace {

Ref<Image> to_image(const std::vector<std::uint8_t> &rgba, int width, int height) {
	PackedByteArray bytes;
	bytes.resize(int64_t(rgba.size()));
	std::memcpy(bytes.ptrw(), rgba.data(), rgba.size());
	return Image::create_from_data(width, height, false, Image::FORMAT_RGBA8, bytes);
}

} // namespace

void UnpWeather::_bind_methods() {
	ClassDB::bind_method(D_METHOD("create", "seed", "side"), &UnpWeather::create);
	ClassDB::bind_method(D_METHOD("is_created"), &UnpWeather::is_created);
	ClassDB::bind_method(D_METHOD("sample", "x", "z", "clock", "settings"), &UnpWeather::sample);
	ClassDB::bind_method(D_METHOD("picture", "x", "z", "extent", "resolution", "clock", "settings"), &UnpWeather::picture);
	ClassDB::bind_method(D_METHOD("whole_picture", "resolution", "clock", "settings"), &UnpWeather::whole_picture);
	ClassDB::bind_static_method("UnpWeather", D_METHOD("unroll", "whole_picture", "width"), &UnpWeather::unroll);
	ClassDB::bind_static_method("UnpWeather", D_METHOD("gust", "x", "z", "clock"), &UnpWeather::gust);
	ClassDB::bind_method(D_METHOD("drift"), &UnpWeather::drift);
	ClassDB::bind_method(D_METHOD("natural_choices", "x", "z", "clock"), &UnpWeather::natural_choices);
}

void UnpWeather::create(int64_t seed, double side) {
	ERR_FAIL_COND_MSG(!(side > 0.0), "UnpWeather.create: the world has no size.");
	m_weather = std::make_shared<const unp::worldgen::Weather>(std::uint64_t(seed), side);
	m_side = side;
}

unp::worldgen::WeatherSettings UnpWeather::to_settings(const PackedFloat32Array &settings) {
	ERR_FAIL_COND_V_MSG(settings.size() != 5, {}, "Weather settings are 5 numbers.");
	return { settings[0], settings[1], settings[2], settings[3], settings[4] };
}

PackedFloat32Array UnpWeather::sample(double x, double z, double clock, const PackedFloat32Array &settings) const {
	PackedFloat32Array out;
	ERR_FAIL_COND_V_MSG(!m_weather, out, "UnpWeather: call create() first.");
	const unp::worldgen::WeatherSample s = m_weather->sample(x, z, clock, to_settings(settings));
	for (const float value : { s.cloud, s.rain, s.storm, s.tower, s.wind_x, s.wind_z }) {
		out.push_back(value);
	}
	return out;
}

PackedFloat32Array UnpWeather::natural_choices(double x, double z, double clock) const {
	PackedFloat32Array out;
	ERR_FAIL_COND_V_MSG(!m_weather, out, "UnpWeather: call create() first.");
	const unp::worldgen::WeatherSettings s = m_weather->natural_settings(x, z, clock);
	for (const float value : { s.storms, s.intensity, s.clouds, s.wind }) {
		out.push_back(value);
	}
	return out;
}

float UnpWeather::gust(double x, double z, double clock) { return unp::worldgen::Weather::gust(x, z, clock); }

Vector2 UnpWeather::drift() const {
	ERR_FAIL_COND_V_MSG(!m_weather, Vector2(), "UnpWeather: call create() first.");
	return Vector2(m_weather->drift_x(), m_weather->drift_z());
}

Ref<Image> UnpWeather::picture(double x, double z, double extent, int resolution, double clock, const PackedFloat32Array &settings) const {
	ERR_FAIL_COND_V_MSG(!m_weather, Ref<Image>(), "UnpWeather: call create() first.");
	ERR_FAIL_COND_V(resolution < 4 || resolution > 1024, Ref<Image>());
	const std::vector<std::uint8_t> pixels = m_weather->picture(x, z, extent, resolution, clock, to_settings(settings));
	return to_image(pixels, resolution, resolution);
}

Ref<Image> UnpWeather::whole_picture(int resolution, double clock, const PackedFloat32Array &settings) const {
	return picture(0.0, 0.0, m_side, resolution, clock, settings);
}

Ref<Image> UnpWeather::unroll(const Ref<Image> &whole_picture, int width) {
	ERR_FAIL_COND_V(whole_picture.is_null() || width < 2 || width % 2 != 0, Ref<Image>());
	const PackedByteArray bytes = whole_picture->get_data();
	const std::vector<std::uint8_t> square(bytes.ptr(), bytes.ptr() + bytes.size());
	return to_image(unp::worldgen::WorldMap::unrolled(square, whole_picture->get_width(), width), width, width / 2);
}

} // namespace unp::gdext
