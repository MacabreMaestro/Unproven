#pragma once
// The weather everywhere in the world at any moment. Storms and showers are born, wander with the
// wind, grow, run into each other and die away; between them the sky is clearer or cloudier by
// region, with wind and patches of low fog that differ from place to place. The climate decides how
// much of it there is: deserts are dry and clear, the sea and the poles windy and grey, mountains
// gather clouds, fog lies over damp land in the morning and drifts about at sea.
//
// All of it follows from the map, the seed and the moment. Nothing is simulated or stored, so
// every player gets the same weather for any place. On top of that comes LocalWeather: weather
// somebody wants around one place, which everybody sees who comes there. Thread-safe.

#include <cstdint>
#include <vector>

namespace unp::worldgen {

class WorldMap;

// Weather wanted around a place. It forms within kLocalBlend seconds, reaches kLocalReach metres
// and melts into the world's own weather at its edge. What is negative stays as it is by itself.
struct LocalWeather {
	double x = 0.0; // metres
	double z = 0.0;
	double from = 0.0; // the clock
	double until = 1e18;
	float ground = 0.0f; // altitude its fog lies on, metres
	float cloud = -1.0f; // 0..1
	float rain = -1.0f;
	float fog = -1.0f;
	float wind = -1.0f;    // 0..1 of kFullWind
	float heading = -1.0f; // radians 0..2 pi, from +x toward +z: where the wind blows to
};
constexpr double kLocalBlend = 12.0;
constexpr double kLocalReach = 12000.0;
constexpr float kFullWind = 30.0f; // m/s

// A moment: the world's clock, the time of day (fog likes the morning), and what people set.
struct WeatherMoment {
	double clock = 0.0;
	double time_of_day = 0.5; // 0..1, 0 = midnight
	std::vector<LocalWeather> local;
};

struct WeatherSample {
	float cloud = 0.0f; // share of the sky covered, 0..1
	float rain = 0.0f;  // 0..1
	float storm = 0.0f; // 0..1, from the edge of a storm cloud to its middle
	float tower = 0.0f; // 0..1, how high the storm cloud here rises
	float wind_x = 0.0f; // m/s
	float wind_z = 0.0f;
	float fog = 0.0f;    // 0..1, how thick the fog near the ground is
	float fog_top = 0.0f; // altitude up to which it lies, metres
};

class Weather {
public:
	// `side`: metres, of the map. `map`: for the climate; without one it is mild everywhere.
	// `storms`: off for worlds that have only fair weather by themselves.
	Weather(std::uint64_t seed, double side, const WorldMap *map = nullptr, bool storms = true);

	WeatherSample sample(double x, double z, const WeatherMoment &moment) const;
	// Wind comes in gusts: multiply it by this.
	static float gust(double x, double z, double clock);
	// m/s: how the weather as a whole moves along, storms and clouds alike, in the map's own
	// square (in a turned square it goes the other way). The wind mostly blows that way too.
	float drift_x() const;
	float drift_z() const;
	// resolution^2 points over a square around (x, z), four bytes each: cloud, rain, storm, tower.
	// What is too small for its pixels is left out.
	std::vector<std::uint8_t> picture(double x, double z, double extent, int resolution, const WeatherMoment &moment) const;
	// The same with four numbers each: fog 0..1, altitude up to which it lies (metres), wind x and z.
	std::vector<float> air_picture(double x, double z, double extent, int resolution, const WeatherMoment &moment) const;

private:
	struct Storm {
		double x, z;
		float radius, rain, tower, wind;
		float vx, vz;
		float lumps, turn; // its outline
	};
	// What a place is like, each 0..1 except the ground's altitude in metres.
	struct Climate {
		float sea = 0.0f, dry = 0.0f, cold = 0.0f, high = 0.0f, ground = 0.0f, lush = 0.0f; // lush: rainforest
		float damp() const;
	};
	// Storms that reach into the circle.
	std::vector<Storm> storms_near(double x, double z, double reach, double clock, double smallest) const;
	enum class Want { Sky, Air, All };
	WeatherSample at(const std::vector<Storm> &storms, double x, double z, const WeatherMoment &moment, double pixel, Want want) const;
	void put_local(WeatherSample &out, double x, double z, const WeatherMoment &moment) const;
	Climate climate(double u, double v) const; // on the square
	float changing_noise(std::uint32_t salt, double u, double v, int cells, double clock, double period) const;
	float natural_storms(double u, double v, double clock) const;
	float region(double u, double v, double clock, double pixel) const;

	double m_side;
	std::uint32_t m_seed;
	float m_heading; // radians, most storms move about this way
	bool m_storms;
	int m_climate_size = 0;
	std::vector<Climate> m_climate; // a coarse picture of the map
};

} // namespace unp::worldgen
