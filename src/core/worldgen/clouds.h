#pragma once
// Textures the clouds are made from (project/assets/shaders/clouds.gdshader). Both repeat and
// look the same turned half way round, so clouds fit the world where it comes round again
// (net.h), and follow from the seed alone, so everyone sees the same ones.

#include <cstdint>
#include <vector>

namespace unp::worldgen {

// Where clouds are: one byte per pixel, resolution x resolution. Every value is equally common,
// so "above 70%" covers 30% of the sky.
std::vector<std::uint8_t> cloud_cover(std::uint64_t seed, int resolution);
// Billowing shapes to carve them with: one byte per pixel, resolution^3, one layer after another
// from the bottom up.
std::vector<std::uint8_t> cloud_billows(std::uint64_t seed, int resolution);

} // namespace unp::worldgen
