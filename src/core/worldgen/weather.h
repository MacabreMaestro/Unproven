#pragma once
// The weather everywhere in the world at any moment. Storms and showers are born, wander with the
// wind, grow, run into each other and die away; between them the sky is clearer or cloudier by
// region, with wind that differs from place to place.
//
// All of it follows from the seed, the world's clock and a few settings. Nothing is simulated or
// stored, so every player gets the same weather for any place, and a server only has to share its
// clock and settings. Thread-safe.

#include <cstdint>
#include <vector>

namespace unp::worldgen {

// What the weather should be like, each 0..1. `natural` 1: it takes its own course, with long
// calm and long stormy times, and the rest doesn't matter. In between it is a mixture, so
// settings can change smoothly.
struct WeatherSettings {
	float natural = 1.0f;
	float storms = 0.4f;    // how much of the world has storms; 1 = all of it
	float intensity = 0.5f; // how heavy they are
	float clouds = 0.4f;
	float wind = 0.4f;
};

struct WeatherSample {
	float cloud = 0.0f; // share of the sky covered, 0..1
	float rain = 0.0f;  // 0..1
	float storm = 0.0f; // 0..1, from the edge of a storm cloud to its middle
	float tower = 0.0f; // 0..1, how high the storm cloud here rises
	float wind_x = 0.0f; // m/s
	float wind_z = 0.0f;
};

class Weather {
public:
	// `side`: metres, of the map.
	Weather(std::uint64_t seed, double side);

	WeatherSample sample(double x, double z, double clock, const WeatherSettings &settings) const;
	// What the natural weather is like around a place now, as the settings that would give about
	// the same (natural = 0): for showing them, and to start from when they are set by hand.
	WeatherSettings natural_settings(double x, double z, double clock) const;
	// Wind comes in gusts: multiply it by this.
	static float gust(double x, double z, double clock);
	// m/s: how the weather as a whole moves along, storms and clouds alike, in the map's own
	// square (in a turned square it goes the other way).
	float drift_x() const;
	float drift_z() const;
	// resolution^2 points over a square around (x, z), four bytes each: cloud, rain, storm, tower.
	// What is too small for its pixels is left out.
	std::vector<std::uint8_t> picture(double x, double z, double extent, int resolution, double clock, const WeatherSettings &settings) const;

private:
	struct Storm {
		double x, z;
		float radius, rain, tower, wind;
		float vx, vz;
		float lumps, turn; // its outline
	};
	// Storms that reach into the circle.
	std::vector<Storm> storms_near(double x, double z, double reach, double clock, const WeatherSettings &settings, double smallest) const;
	WeatherSample at(const std::vector<Storm> &storms, double x, double z, double clock, const WeatherSettings &settings, double pixel, bool wind) const;
	float changing_noise(std::uint32_t salt, double u, double v, int cells, double clock, double period) const;
	float natural_storms(double u, double v, double clock) const;
	float region(double u, double v, double clock, double pixel) const;

	double m_side;
	std::uint32_t m_seed;
	float m_heading; // radians, most storms move about this way
};

} // namespace unp::worldgen
