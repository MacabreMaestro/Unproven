#pragma once
// What became of structures: only those that aren't as the plan has them are kept, by their number
// (structure_plan.h). Drawing and physics both go by this.

#include "core/structures/structure_plan.h"

#include <cstdint>
#include <memory>
#include <unordered_map>

namespace unp::structures {

enum class Condition : std::uint8_t {
	Whole,
	Fallen,  // its ruin is there, or nothing if it leaves none
	Rising,  // being put together since `since`
	Falling, // since `since`
	Gone,    // nothing of it is there: cleared away
};
struct State {
	Condition condition = Condition::Whole;
	double since = 0.0; // seconds since the engine started
};
using States = std::unordered_map<StructureId, State>;
inline Condition at_first(bool prepared) { return prepared ? Condition::Fallen : Condition::Whole; }

// Seconds it takes to put one together, and to fall.
inline float rise_time(float size) { return 3.0f + 0.35f * (size < 40.0f ? size : 40.0f); }
inline float fall_time(float size) { return 1.1f + 0.06f * (size < 40.0f ? size : 40.0f); }

} // namespace unp::structures
