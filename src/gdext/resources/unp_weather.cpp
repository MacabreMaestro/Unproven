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
	ClassDB::bind_method(D_METHOD("create", "map", "storms"), &UnpWeather::create);
	ClassDB::bind_method(D_METHOD("is_created"), &UnpWeather::is_created);
	ClassDB::bind_method(D_METHOD("sample", "x", "z", "moment"), &UnpWeather::sample);
	ClassDB::bind_method(D_METHOD("picture", "x", "z", "extent", "resolution", "moment"), &UnpWeather::picture);
	ClassDB::bind_method(D_METHOD("air_picture", "x", "z", "extent", "resolution", "moment"), &UnpWeather::air_picture);
	ClassDB::bind_method(D_METHOD("whole_picture", "resolution", "moment"), &UnpWeather::whole_picture);
	ClassDB::bind_static_method("UnpWeather", D_METHOD("unroll", "whole_picture", "width"), &UnpWeather::unroll);
	ClassDB::bind_static_method("UnpWeather", D_METHOD("gust", "x", "z", "clock"), &UnpWeather::gust);
	ClassDB::bind_method(D_METHOD("drift"), &UnpWeather::drift);
}

void UnpWeather::create(const Ref<UnpWorldMap> &map, bool storms) {
	ERR_FAIL_COND_MSG(map.is_null() || !map->is_generated(), "UnpWeather.create: the map is empty.");
	m_side = map->world_map().side();
	m_weather = std::make_shared<const unp::worldgen::Weather>(std::uint64_t(map->get_seed()), m_side, &map->world_map(), storms);
}

unp::worldgen::WeatherMoment UnpWeather::to_moment(const PackedFloat64Array &moment) {
	constexpr int64_t kEach = 10;
	unp::worldgen::WeatherMoment out;
	ERR_FAIL_COND_V_MSG(moment.size() < 2 || (moment.size() - 2) % kEach != 0, out, "A moment of the weather is two numbers and ten for each place with its own.");
	out.clock = moment[0];
	out.time_of_day = moment[1];
	for (int64_t i = 2; i < moment.size(); i += kEach) {
		out.local.push_back({ moment[i], moment[i + 1], moment[i + 2], moment[i + 3], float(moment[i + 4]), float(moment[i + 5]), float(moment[i + 6]),
				float(moment[i + 7]), float(moment[i + 8]), float(moment[i + 9]) });
	}
	return out;
}

PackedFloat32Array UnpWeather::sample(double x, double z, const PackedFloat64Array &moment) const {
	PackedFloat32Array out;
	ERR_FAIL_COND_V_MSG(!m_weather, out, "UnpWeather: call create() first.");
	const unp::worldgen::WeatherSample s = m_weather->sample(x, z, to_moment(moment));
	for (const float value : { s.cloud, s.rain, s.storm, s.tower, s.wind_x, s.wind_z, s.fog }) {
		out.push_back(value);
	}
	return out;
}

float UnpWeather::gust(double x, double z, double clock) { return unp::worldgen::Weather::gust(x, z, clock); }

Vector2 UnpWeather::drift() const {
	ERR_FAIL_COND_V_MSG(!m_weather, Vector2(), "UnpWeather: call create() first.");
	return Vector2(m_weather->drift_x(), m_weather->drift_z());
}

Ref<Image> UnpWeather::picture(double x, double z, double extent, int resolution, const PackedFloat64Array &moment) const {
	ERR_FAIL_COND_V_MSG(!m_weather, Ref<Image>(), "UnpWeather: call create() first.");
	ERR_FAIL_COND_V(resolution < 4 || resolution > 1024, Ref<Image>());
	return to_image(m_weather->picture(x, z, extent, resolution, to_moment(moment)), resolution, resolution);
}

Ref<Image> UnpWeather::air_picture(double x, double z, double extent, int resolution, const PackedFloat64Array &moment) const {
	ERR_FAIL_COND_V_MSG(!m_weather, Ref<Image>(), "UnpWeather: call create() first.");
	ERR_FAIL_COND_V(resolution < 4 || resolution > 1024, Ref<Image>());
	const std::vector<float> values = m_weather->air_picture(x, z, extent, resolution, to_moment(moment));
	PackedByteArray bytes;
	bytes.resize(int64_t(values.size() * sizeof(float)));
	std::memcpy(bytes.ptrw(), values.data(), values.size() * sizeof(float));
	Ref<Image> out = Image::create_from_data(resolution, resolution, false, Image::FORMAT_RGBAF, bytes);
	out->convert(Image::FORMAT_RGBAH);
	return out;
}

Ref<Image> UnpWeather::whole_picture(int resolution, const PackedFloat64Array &moment) const {
	return picture(0.0, 0.0, m_side, resolution, moment);
}

Ref<Image> UnpWeather::unroll(const Ref<Image> &whole_picture, int width) {
	ERR_FAIL_COND_V(whole_picture.is_null() || width < 2 || width % 2 != 0, Ref<Image>());
	const PackedByteArray bytes = whole_picture->get_data();
	const std::vector<std::uint8_t> square(bytes.ptr(), bytes.ptr() + bytes.size());
	return to_image(unp::worldgen::WorldMap::unrolled(square, whole_picture->get_width(), width), width, width / 2);
}

} // namespace unp::gdext
