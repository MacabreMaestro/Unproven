#pragma once
#include <Jolt/Jolt.h>

#include <Jolt/Physics/Collision/BroadPhase/BroadPhaseLayer.h>
#include <Jolt/Physics/Collision/ObjectLayer.h>

// Collision layers. Extend later: STRUCTURE, DEBRIS, CHARACTER, TERRAIN, SENSOR...
namespace unp::physics {

namespace Layers {
inline constexpr JPH::ObjectLayer NON_MOVING = 0;
inline constexpr JPH::ObjectLayer MOVING = 1;
// Moves, but touches only what stands still: the ground (secondary bodies of vehicles).
inline constexpr JPH::ObjectLayer GROUND_ONLY = 2;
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
		m_map[Layers::GROUND_ONLY] = BroadPhaseLayers::MOVING;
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
			case Layers::GROUND_ONLY: return bp == BroadPhaseLayers::NON_MOVING;
			default: return false;
		}
	}
};

class ObjectPairFilter final : public JPH::ObjectLayerPairFilter {
public:
	bool ShouldCollide(JPH::ObjectLayer a, JPH::ObjectLayer b) const override {
		switch (a) {
			case Layers::NON_MOVING: return b == Layers::MOVING || b == Layers::GROUND_ONLY;
			case Layers::MOVING: return b == Layers::NON_MOVING || b == Layers::MOVING;
			case Layers::GROUND_ONLY: return b == Layers::NON_MOVING;
			default: return false;
		}
	}
};

} // namespace unp::physics
