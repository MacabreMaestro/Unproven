#pragma once
#include <Jolt/Jolt.h>

#include <Jolt/Physics/Collision/BroadPhase/BroadPhaseLayer.h>
#include <Jolt/Physics/Collision/ObjectLayer.h>

// Collision layers. Extend later: STRUCTURE, DEBRIS, CHARACTER, TERRAIN, SENSOR...
namespace unp::physics {

namespace Layers {
inline constexpr JPH::ObjectLayer NON_MOVING = 0;
inline constexpr JPH::ObjectLayer MOVING = 1;
// Moves, but touches nothing and no ray finds it: the secondary bodies of vehicles, which only turn
// on their joints.
inline constexpr JPH::ObjectLayer GHOST = 2;
inline constexpr JPH::ObjectLayer COUNT = 3;
} // namespace Layers

namespace BroadPhaseLayers {
inline constexpr JPH::BroadPhaseLayer NON_MOVING(0);
inline constexpr JPH::BroadPhaseLayer MOVING(1);
inline constexpr JPH::uint COUNT = 2;
} // namespace BroadPhaseLayers

class BPLayerInterface final : public JPH::BroadPhaseLayerInterface {
public:
	BPLayerInterface() {
		m_map[Layers::NON_MOVING] = BroadPhaseLayers::NON_MOVING;
		m_map[Layers::MOVING] = BroadPhaseLayers::MOVING;
		m_map[Layers::GHOST] = BroadPhaseLayers::MOVING;
	}
	JPH::uint GetNumBroadPhaseLayers() const override { return BroadPhaseLayers::COUNT; }
	JPH::BroadPhaseLayer GetBroadPhaseLayer(JPH::ObjectLayer layer) const override {
		JPH_ASSERT(layer < Layers::COUNT);
		return m_map[layer];
	}
#if defined(JPH_EXTERNAL_PROFILE) || defined(JPH_PROFILE_ENABLED)
	const char *GetBroadPhaseLayerName(JPH::BroadPhaseLayer layer) const override {
		switch ((JPH::BroadPhaseLayer::Type)layer) {
			case 0: return "NON_MOVING";
			case 1: return "MOVING";
			default: return "UNKNOWN";
		}
	}
#endif
private:
	JPH::BroadPhaseLayer m_map[Layers::COUNT];
};

class ObjectVsBroadPhaseFilter final : public JPH::ObjectVsBroadPhaseLayerFilter {
public:
	bool ShouldCollide(JPH::ObjectLayer layer, JPH::BroadPhaseLayer bp) const override {
		switch (layer) {
			case Layers::NON_MOVING: return bp == BroadPhaseLayers::MOVING;
			case Layers::MOVING: return true;
			default: return false; // GHOST
		}
	}
};

class ObjectPairFilter final : public JPH::ObjectLayerPairFilter {
public:
	bool ShouldCollide(JPH::ObjectLayer a, JPH::ObjectLayer b) const override {
		switch (a) {
			case Layers::NON_MOVING: return b == Layers::MOVING;
			case Layers::MOVING: return b == Layers::NON_MOVING || b == Layers::MOVING;
			default: return false; // GHOST
		}
	}
};

// For queries (rays, free space): everything but ghosts.
class NotGhostFilter final : public JPH::ObjectLayerFilter {
public:
	bool ShouldCollide(JPH::ObjectLayer layer) const override { return layer != Layers::GHOST; }
};

} // namespace unp::physics
