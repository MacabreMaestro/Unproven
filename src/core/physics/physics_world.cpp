#include <Jolt/Jolt.h>

#include "core/physics/physics_world.h"

#include "core/common/waves.h"
#include "core/worldgen/net.h"

#include <Jolt/Physics/Body/BodyCreationSettings.h>
#include <Jolt/Physics/Body/BodyLock.h>
#include <Jolt/Physics/Collision/PhysicsMaterialSimple.h>
#include <Jolt/Physics/Collision/CastResult.h>
#include <Jolt/Physics/Collision/CollideShape.h>
#include <Jolt/Physics/Collision/CollisionCollectorImpl.h>
#include <Jolt/Physics/Collision/RayCast.h>
#include <Jolt/Physics/Collision/Shape/BoxShape.h>
#include <Jolt/Physics/Collision/Shape/ConvexHullShape.h>
#include <Jolt/Physics/Collision/Shape/RotatedTranslatedShape.h>
#include <Jolt/Physics/Collision/Shape/SphereShape.h>
#include <Jolt/Physics/Collision/Shape/StaticCompoundShape.h>

#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <thread>

namespace unp::physics {

PhysicsWorld::PhysicsWorld(const WorldSettings &settings) :
		m_settings(settings) {
	m_temp = std::make_unique<JPH::TempAllocatorImpl>(settings.temp_allocator_bytes);
	const int threads = std::max(1, int(std::thread::hardware_concurrency()) - 1);
	m_jobs = std::make_unique<JPH::JobSystemThreadPool>(JPH::cMaxPhysicsJobs, JPH::cMaxPhysicsBarriers, threads);
	m_system = std::make_unique<JPH::PhysicsSystem>();
	m_system->Init(settings.max_bodies, settings.body_mutexes, settings.max_body_pairs,
			settings.max_contact_constraints, m_bp_layers, m_obj_vs_bp, m_obj_pair);
}

PhysicsWorld::~PhysicsWorld() {
	m_ground.reset();
	for (Hinge &hinge : m_hinges) {
		if (hinge.joint) {
			m_system->RemoveConstraint(hinge.joint);
		}
	}
	m_hinges.clear();
	m_drives.clear();
	JPH::BodyIDVector ids;
	m_system->GetBodies(ids);
	JPH::BodyInterface &bi = m_system->GetBodyInterface();
	for (const JPH::BodyID &id : ids) {
		if (bi.IsAdded(id)) {
			bi.RemoveBody(id);
		}
		bi.DestroyBody(id);
	}
}

JPH::BodyID PhysicsWorld::create_static_box(JPH::RVec3Arg position, JPH::Vec3Arg half_extents) {
	JPH::BodyCreationSettings bcs(new JPH::BoxShape(half_extents), position, JPH::Quat::sIdentity(),
			JPH::EMotionType::Static, Layers::NON_MOVING);
	return m_system->GetBodyInterface().CreateAndAddBody(bcs, JPH::EActivation::DontActivate);
}

JPH::BodyID PhysicsWorld::create_static_hull(JPH::RVec3Arg position, const std::vector<JPH::Vec3> &points, bool stairs) {
	JPH::ConvexHullShapeSettings hull(points.data(), int(points.size()));
	hull.mMaterial = stairs ? stairs_material() : nullptr;
	const JPH::ShapeSettings::ShapeResult shape = hull.Create();
	if (shape.HasError()) {
		return JPH::BodyID();
	}
	const JPH::BodyCreationSettings bcs(shape.Get(), position, JPH::Quat::sIdentity(), JPH::EMotionType::Static,
			Layers::NON_MOVING);
	return m_system->GetBodyInterface().CreateAndAddBody(bcs, JPH::EActivation::DontActivate);
}

JPH::BodyID PhysicsWorld::create_static_pieces(JPH::RVec3Arg position, JPH::QuatArg rotation, const std::vector<std::vector<JPH::Vec3>> &pieces, std::int64_t key) {
	JPH::RefConst<JPH::Shape> shape;
	if (const auto known = m_pieces.find(key); key >= 0 && known != m_pieces.end()) {
		shape = known->second;
	} else {
		JPH::StaticCompoundShapeSettings all;
		for (const std::vector<JPH::Vec3> &points : pieces) {
			const JPH::ShapeSettings::ShapeResult one = JPH::ConvexHullShapeSettings(points.data(), int(points.size())).Create();
			if (one.HasError()) {
				return JPH::BodyID();
			}
			shape = one.Get();
			all.AddShape(JPH::Vec3::sZero(), JPH::Quat::sIdentity(), shape);
		}
		if (pieces.size() != 1) {
			const JPH::ShapeSettings::ShapeResult together = all.Create();
			if (together.HasError()) {
				return JPH::BodyID();
			}
			shape = together.Get();
		}
		if (key >= 0) {
			m_pieces[key] = shape;
		}
	}
	const JPH::BodyCreationSettings bcs(shape, position, rotation, JPH::EMotionType::Static, Layers::NON_MOVING);
	return m_system->GetBodyInterface().CreateAndAddBody(bcs, JPH::EActivation::DontActivate);
}

JPH::BodyID PhysicsWorld::create_dynamic_box(JPH::RVec3Arg position, JPH::Vec3Arg half_extents,
		JPH::QuatArg rotation) {
	JPH::BodyCreationSettings bcs(new JPH::BoxShape(half_extents), position, rotation,
			JPH::EMotionType::Dynamic, Layers::MOVING);
	return m_system->GetBodyInterface().CreateAndAddBody(bcs, JPH::EActivation::Activate);
}

JPH::BodyID PhysicsWorld::create_dynamic_box(JPH::RVec3Arg position, JPH::Vec3Arg half_extents,
		JPH::QuatArg rotation, const BodyMaterial &material) {
	auto *shape = new JPH::BoxShape(half_extents);
	shape->SetDensity(std::max(1.0f, material.density));
	JPH::BodyCreationSettings bcs(shape, position, rotation, JPH::EMotionType::Dynamic, Layers::MOVING);
	bcs.mFriction = material.friction;
	bcs.mRestitution = material.restitution;
	return m_system->GetBodyInterface().CreateAndAddBody(bcs, JPH::EActivation::Activate);
}

const JPH::PhysicsMaterial *stairs_material() {
	static const JPH::Ref<JPH::PhysicsMaterial> stairs = new JPH::PhysicsMaterialSimple("stairs", JPH::Color::sYellow);
	return stairs.GetPtr();
}

JPH::RefConst<JPH::Shape> make_hull(const std::vector<HullPart> &parts) {
	JPH::StaticCompoundShapeSettings all;
	for (const HullPart &part : parts) {
		if (part.box) {
			const float rounding = std::min(0.02f, 0.4f * part.half.ReduceMin());
			if (rounding > 0.0005f) {
				JPH::BoxShape *box = new JPH::BoxShape(part.half, rounding);
				box->SetDensity(part.density);
				all.AddShape(part.middle, JPH::Quat::sIdentity(), box);
			}
			continue;
		}
		JPH::ConvexHullShapeSettings hull(part.points.data(), int(part.points.size()), 0.01f);
		hull.mDensity = part.density;
		hull.mMaterial = part.stairs ? stairs_material() : nullptr;
		const JPH::ShapeSettings::ShapeResult shape = hull.Create();
		if (!shape.HasError()) { // else a sliver
			all.AddShape(JPH::Vec3::sZero(), JPH::Quat::sIdentity(), shape.Get());
		}
	}
	if (all.mSubShapes.empty()) {
		return nullptr;
	}
	const JPH::ShapeSettings::ShapeResult out = all.Create();
	return out.HasError() ? nullptr : out.Get();
}

JPH::BodyID PhysicsWorld::create_ghost(JPH::RVec3Arg position, JPH::QuatArg rotation, float mass, JPH::Vec3Arg middle, JPH::Vec3Arg half) {
	// A speck at its middle, only so that Jolt has a centre of mass; the layer keeps it from everything.
	JPH::RotatedTranslatedShapeSettings speck(middle, JPH::Quat::sIdentity(), new JPH::SphereShapeSettings(0.01f));
	const JPH::ShapeSettings::ShapeResult made = speck.Create();
	if (made.HasError()) {
		return JPH::BodyID();
	}
	JPH::BodyCreationSettings bcs(made.Get(), position, rotation, JPH::EMotionType::Dynamic, Layers::GHOST);
	bcs.mOverrideMassProperties = JPH::EOverrideMassProperties::MassAndInertiaProvided;
	bcs.mMassPropertiesOverride.SetMassAndInertiaOfSolidBox(JPH::Vec3::sMax(half * 2.0f, JPH::Vec3::sReplicate(0.05f)), 1.0f);
	bcs.mMassPropertiesOverride.ScaleToMass(std::max(mass, 1.0f));
	return m_system->GetBodyInterface().CreateAndAddBody(bcs, JPH::EActivation::Activate);
}

JPH::BodyID PhysicsWorld::create_hull(const JPH::RefConst<JPH::Shape> &shape, JPH::RVec3Arg position, JPH::QuatArg rotation, float mass, float friction) {
	if (shape == nullptr) {
		return JPH::BodyID();
	}
	JPH::BodyCreationSettings bcs(shape, position, rotation, JPH::EMotionType::Dynamic, Layers::MOVING);
	bcs.mFriction = friction;
	bcs.mRestitution = 0.0f;
	bcs.mOverrideMassProperties = JPH::EOverrideMassProperties::CalculateInertia;
	bcs.mMassPropertiesOverride.mMass = std::max(mass, 1.0f);
	const JPH::BodyID id = m_system->GetBodyInterface().CreateAndAddBody(bcs, JPH::EActivation::Activate);
	if (id.IsInvalid()) {
		return id;
	}
	// What sticks out furthest on each of its six sides, in 5 x 5 places of each.
	const JPH::AABox bounds = shape->GetLocalBounds();
	std::vector<JPH::Vec3> &points = m_hulls[id.GetIndexAndSequenceNumber()];
	std::array<std::pair<float, JPH::Vec3>, 150> furthest;
	furthest.fill({ -1.0e9f, JPH::Vec3::sZero() });
	std::vector<JPH::AABox> boxes;
	if (shape->GetType() == JPH::EShapeType::Compound) {
		for (const JPH::CompoundShape::SubShape &sub : static_cast<const JPH::CompoundShape *>(shape.GetPtr())->GetSubShapes()) {
			boxes.push_back(sub.mShape->GetLocalBounds().Transformed(JPH::Mat44::sRotationTranslation(sub.GetRotation(), sub.GetPositionCOM())));
		}
	} else { // Jolt makes no compound of a single part
		boxes.push_back(bounds);
	}
	for (const JPH::AABox &box : boxes) {
		for (int corner = 0; corner < 8; ++corner) {
			const JPH::Vec3 point(corner & 1 ? box.mMax.GetX() : box.mMin.GetX(), corner & 2 ? box.mMax.GetY() : box.mMin.GetY(), corner & 4 ? box.mMax.GetZ() : box.mMin.GetZ());
			const JPH::Vec3 share = (point - bounds.mMin) / JPH::Vec3::sMax(bounds.GetSize(), JPH::Vec3::sReplicate(0.01f));
			for (int axis = 0; axis < 3; ++axis) {
				const int u = std::clamp(int(share[JPH::uint((axis + 1) % 3)] * 5.0f), 0, 4), v = std::clamp(int(share[JPH::uint((axis + 2) % 3)] * 5.0f), 0, 4);
				for (int side = 0; side < 2; ++side) {
					const float out = side ? point[JPH::uint(axis)] : -point[JPH::uint(axis)];
					auto &best = furthest[std::size_t((axis * 2 + side) * 25 + u * 5 + v)];
					if (out > best.first) {
						best = { out, point };
					}
				}
			}
		}
	}
	for (const auto &[out, point] : furthest) {
		if (out > -1.0e8f && std::find(points.begin(), points.end(), point) == points.end()) {
			points.push_back(point);
		}
	}
	return id;
}

int PhysicsWorld::create_hinge(const JPH::BodyID &base, const JPH::BodyID &moving, JPH::RVec3Arg point, JPH::Vec3Arg axis, float low, float high) {
	if (!is_dynamic(base) || !is_dynamic(moving) || base == moving) {
		return -1;
	}
	JPH::HingeConstraintSettings settings;
	settings.mPoint1 = settings.mPoint2 = point;
	settings.mHingeAxis1 = settings.mHingeAxis2 = axis.Normalized();
	settings.mNormalAxis1 = settings.mNormalAxis2 = settings.mHingeAxis1.GetNormalizedPerpendicular();
	const bool limited = low < high;
	settings.mLimitsMin = limited ? std::clamp(low, -JPH::JPH_PI, 0.0f) : -JPH::JPH_PI;
	settings.mLimitsMax = limited ? std::clamp(high, 0.0f, JPH::JPH_PI) : JPH::JPH_PI;
	settings.mMotorSettings = JPH::MotorSettings(2.0f, 1.0f, 0.0f, 0.0f);
	JPH::Ref<JPH::TwoBodyConstraint> made = m_system->GetBodyInterface().CreateConstraint(&settings, base, moving);
	if (made == nullptr) {
		return -1;
	}
	JPH::HingeConstraint *joint = static_cast<JPH::HingeConstraint *>(made.GetPtr());
	joint->SetMotorState(JPH::EMotorState::Velocity);
	joint->SetTargetAngularVelocity(0.0f);
	m_system->AddConstraint(made);
	Hinge hinge;
	hinge.base = base;
	hinge.moving = moving;
	hinge.joint = made;
	m_hinges.push_back(hinge);
	return int(m_hinges.size()) - 1;
}

int PhysicsWorld::create_slider(const JPH::BodyID &base, const JPH::BodyID &moving, JPH::RVec3Arg point, JPH::Vec3Arg axis, float low, float high) {
	if (!is_dynamic(base) || !is_dynamic(moving) || base == moving || !std::isfinite(low) || !std::isfinite(high)) {
		return -1;
	}
	JPH::SliderConstraintSettings settings;
	settings.mPoint1 = settings.mPoint2 = point;
	settings.SetSliderAxis(axis.Normalized());
	settings.mLimitsMin = std::min(low, 0.0f);
	settings.mLimitsMax = std::max(high, 0.0f);
	settings.mMotorSettings = JPH::MotorSettings(2.0f, 1.0f, 0.0f, 0.0f);
	JPH::Ref<JPH::TwoBodyConstraint> made = m_system->GetBodyInterface().CreateConstraint(&settings, base, moving);
	if (made == nullptr) {
		return -1;
	}
	JPH::SliderConstraint *joint = static_cast<JPH::SliderConstraint *>(made.GetPtr());
	joint->SetMotorState(JPH::EMotorState::Velocity);
	joint->SetTargetVelocity(0.0f);
	m_system->AddConstraint(made);
	Hinge slider;
	slider.base = base;
	slider.moving = moving;
	slider.joint = made;
	slider.slides = true;
	m_hinges.push_back(slider);
	return int(m_hinges.size()) - 1;
}

float PhysicsWorld::Hinge::now() const {
	return slides ? static_cast<const JPH::SliderConstraint *>(joint.GetPtr())->GetCurrentPosition()
				  : static_cast<const JPH::HingeConstraint *>(joint.GetPtr())->GetCurrentAngle();
}

float PhysicsWorld::Hinge::aimed() const {
	return slides ? static_cast<const JPH::SliderConstraint *>(joint.GetPtr())->GetTargetVelocity()
				  : static_cast<const JPH::HingeConstraint *>(joint.GetPtr())->GetTargetAngularVelocity();
}

void PhysicsWorld::Hinge::aim(float speed) {
	if (slides) {
		static_cast<JPH::SliderConstraint *>(joint.GetPtr())->SetTargetVelocity(speed);
	} else {
		static_cast<JPH::HingeConstraint *>(joint.GetPtr())->SetTargetAngularVelocity(speed);
	}
}

void PhysicsWorld::Hinge::limit(float most) {
	if (slides) {
		static_cast<JPH::SliderConstraint *>(joint.GetPtr())->GetMotorSettings().SetForceLimit(most);
	} else {
		static_cast<JPH::HingeConstraint *>(joint.GetPtr())->GetMotorSettings().SetTorqueLimit(most);
	}
}

void PhysicsWorld::set_hinge_drive(int hinge, bool spin, float value, float speed, float torque) {
	if (hinge < 0 || hinge >= int(m_hinges.size()) || !m_hinges[std::size_t(hinge)].joint) {
		return;
	}
	Hinge &of = m_hinges[std::size_t(hinge)];
	value = std::isfinite(value) ? value : 0.0f; // (a value that isn't a number would wake it every frame)
	spin = spin && !of.slides;
	speed = std::isfinite(speed) ? std::max(speed, 0.0f) : 0.0f;
	torque = std::isfinite(torque) ? std::max(torque, 0.0f) : 0.0f;
	if (of.spin == spin && of.value == value && of.speed == speed && of.torque == torque) {
		return;
	}
	// A servo that follows another one's angle is told something a hair different every frame; that
	// alone must not wake what lies still (it kept vehicles awake for good).
	const bool changed = of.spin != spin || std::fabs(of.value - value) > kHingeNoise || of.speed != speed || of.torque != torque;
	of.holding = of.holding && of.spin == spin && std::fabs(of.value - value) < kHingeNear; // told to go elsewhere: it goes
	of.spin = spin;
	of.value = value;
	of.speed = speed;
	of.torque = torque;
	if (changed) {
		of.limit(of.torque);
		m_system->GetBodyInterface().ActivateBody(of.moving);
		m_system->GetBodyInterface().ActivateBody(of.base);
	}
}

int PhysicsWorld::create_drive(vehicles::DriveSpec spec, const std::vector<WheelSetup> &wheels, const std::vector<JPH::BodyID> &bodies) {
	if (bodies.empty() || !std::all_of(bodies.begin(), bodies.end(), [this](const JPH::BodyID &id) { return is_valid(id); })) {
		return -1;
	}
	const float gravity = std::max(gravity_at(m_system->GetBodyInterface().GetCenterOfMassPosition(bodies[0])).Length(), 0.1f);
	auto slot = std::find(m_drives.begin(), m_drives.end(), nullptr); // that of one that is gone, if there is one
	if (slot == m_drives.end()) {
		slot = m_drives.insert(slot, nullptr);
	}
	*slot = std::make_unique<Drive>(*m_system, std::move(spec), wheels, bodies, gravity);
	return int(slot - m_drives.begin());
}

float PhysicsWorld::hinge_angle(int hinge) const {
	return hinge >= 0 && hinge < int(m_hinges.size()) && m_hinges[std::size_t(hinge)].joint ? m_hinges[std::size_t(hinge)].turned : 0.0f;
}

// Each step: how far round they are, and how fast they should turn to get where they should be.
void PhysicsWorld::drive_hinges(float dt) {
	JPH::BodyInterface &bodies = m_system->GetBodyInterface();
	for (Hinge &hinge : m_hinges) {
		if (!hinge.joint) {
			continue;
		}
		const float now = hinge.now();
		float moved = now - hinge.last;
		if (!hinge.slides) {
			moved -= JPH::JPH_PI * 2.0f * std::round(moved / (JPH::JPH_PI * 2.0f));
		}
		hinge.turned += moved;
		hinge.last = now;
		float wanted = hinge.spin ? hinge.value : (hinge.value - hinge.turned) * 6.0f;
		wanted = std::clamp(wanted, -hinge.speed, hinge.speed);
		// A servo where it should be is held still (target speed 0, its torque against what pushes it)
		// rather than corrected by ever smaller amounts, which kept what it moves awake for good.
		if (!hinge.spin) {
			const float off = std::fabs(hinge.value - hinge.turned);
			hinge.holding = hinge.holding ? off < kHingeFar : off < kHingeNear;
			if (hinge.holding) {
				wanted = 0.0f;
			}
		}
		if (std::fabs(wanted - hinge.aimed()) > 1e-4f) {
			hinge.aim(wanted);
			if (std::fabs(wanted) > 1e-3f) {
				bodies.ActivateBody(hinge.moving);
			}
		}
	}
	(void)dt;
}

namespace {
class AwakeFilter final : public JPH::BodyFilter {
public:
	bool ShouldCollideLocked(const JPH::Body &body) const override { return body.IsActive(); }
};
} // namespace

bool PhysicsWorld::is_touched(JPH::RVec3Arg middle, JPH::QuatArg rotation, JPH::Vec3Arg half_extents) const {
	const JPH::BoxShape box(half_extents, 0.0f);
	box.SetEmbedded();
	JPH::AnyHitCollisionCollector<JPH::CollideShapeCollector> found;
	const JPH::SpecifiedBroadPhaseLayerFilter moving(BroadPhaseLayers::MOVING);
	m_system->GetNarrowPhaseQuery().CollideShape(&box, JPH::Vec3::sReplicate(1.0f), JPH::RMat44::sRotationTranslation(rotation, middle), {}, middle, found, moving, NotGhostFilter(), AwakeFilter());
	return found.HadHit();
}

bool PhysicsWorld::is_free(JPH::RVec3Arg middle, JPH::QuatArg rotation, JPH::Vec3Arg half_extents) const {
	const JPH::BoxShape box(half_extents, 0.0f);
	box.SetEmbedded();
	JPH::AnyHitCollisionCollector<JPH::CollideShapeCollector> found;
	const JPH::SpecifiedBroadPhaseLayerFilter moving(BroadPhaseLayers::MOVING);
	const NotGhostFilter solid;
	m_system->GetNarrowPhaseQuery().CollideShape(&box, JPH::Vec3::sReplicate(1.0f), JPH::RMat44::sRotationTranslation(rotation, middle), {}, middle, found, moving, solid);
	return !found.HadHit();
}

void PhysicsWorld::set_ground(std::shared_ptr<const GroundSource> ground, bool sea) {
	const std::shared_ptr<const GroundSource> source = ground;
	m_shores.reset();
	m_ground = ground ? std::make_unique<GroundCollision>(*m_system, std::move(ground)) : nullptr;
	if (m_ground) {
		m_ground->set_chart(m_chart);
	}
	m_shores = m_ground && sea ? std::make_unique<ShoreMap>(source) : nullptr;
	m_sea = sea;
}

void PhysicsWorld::set_sea_state(double time, float storm, const unp::SeaHeading &heading) {
	m_sea_time = time;
	m_sea_heading = heading;
	m_sea_storm = storm;
}

double PhysicsWorld::sea_level(const Place &place) const {
	if (!m_ground) {
		return 0.0;
	}
	const double height = double(m_ground->ground().height(place.x, place.z));
	JPH::Vec3 push;
	return wave_height(place.x, place.z, m_sea_time, -height, double(m_sea_storm), m_sea_heading) + surf(place, height, push).height;
}

// The waves that roll in to a shore, where one is near: `height` of the ground above the sea.
Surf PhysicsWorld::surf(const Place &place, double height, JPH::Vec3 &push) const {
	push = JPH::Vec3::sZero();
	ShoreMap::Shore shore;
	if (!m_shores || height < -kSurfDeepest || height > kSurfHighest || !m_shores->at(place.x, place.z, shore)) {
		return {};
	}
	const Surf found = surf_at(place.x, place.z, m_sea_time, double(m_sea_storm), height, shore.out);
	push = JPH::Vec3(float(shore.way_x * found.push), 0.0f, float(shore.way_z * found.push));
	return found;
}

double PhysicsWorld::surf_reach(const Place &place) const {
	ShoreMap::Shore shore;
	return m_shores && place.altitude < kSurfHighest && m_shores->at(place.x, place.z, shore) && shore.out > -kSurfInland ? surf_run_up(double(m_sea_storm)) : -1.0;
}

void PhysicsWorld::finish_shores() const {
	if (m_shores) {
		m_shores->finish();
	}
}

bool PhysicsWorld::water_at(const Place &place, Water &out) const {
	InlandWater inland;
	if (m_ground && m_ground->ground().inland_water(place.x, place.z, inland) && (m_arctic_rivers || !inland.arctic_river)) {
		out = { inland.level, JPH::Vec3(inland.flow_x, 0.0f, inland.flow_z), inland.river ? Water::kRiver : Water::kLake, inland.oasis };
		return true;
	}
	if (m_sea && place.altitude < double(kHighestWave) && (!m_ground || m_ground->ground().sea_possible(place.x, place.z))) {
		out = { 0.0, JPH::Vec3::sZero() };
		if (m_ground) {
			const double height = double(m_ground->ground().height(place.x, place.z));
			out.level = wave_height(place.x, place.z, m_sea_time, -height, double(m_sea_storm), m_sea_heading) + surf(place, height, out.flow).height;
		}
		return true;
	}
	return false;
}

bool PhysicsWorld::wet_at(JPH::RVec3Arg at, const Place &place, Water &out, const JPH::BodyID &itself) const {
	return water_at(place, out) && !(place.altitude < out.level && is_dry(at, itself));
}

void PhysicsWorld::set_dry_spaces(const JPH::BodyID &id, std::shared_ptr<const DrySpaces> spaces) {
	if (spaces && !spaces->empty() && is_valid(id)) {
		m_dry[id.GetIndexAndSequenceNumber()] = std::move(spaces);
	}
}

bool PhysicsWorld::is_dry(JPH::RVec3Arg at, const JPH::BodyID &itself) const {
	const JPH::BodyInterface &bodies = m_system->GetBodyInterface();
	for (const auto &[key, spaces] : m_dry) {
		const JPH::BodyID id(key);
		if (id == itself) {
			continue;
		}
		JPH::RVec3 origin;
		JPH::Quat turn;
		bodies.GetPositionAndRotation(id, origin, turn);
		const JPH::Vec3 local = turn.Conjugated() * JPH::Vec3(at - origin);
		if (spaces->at(local.GetX(), local.GetY(), local.GetZ())) {
			return true;
		}
	}
	return false;
}

bool PhysicsWorld::find_water(WaterMover &mover, const JPH::BodyID &itself) const {
	const Place place = m_chart.place(to_planet(mover.middle));
	Water water;
	if (!wet_at(mover.middle, place, water, itself)) {
		return false;
	}
	mover.x = place.x;
	mover.z = place.z;
	mover.level = water.level;
	mover.above = place.altitude - water.level;
	mover.flow = water.flow;
	// Falling in, it is known a moment before.
	return mover.above < double(mover.half_high) + 0.5 + 0.1 * double(mover.velocity.Length());
}

std::vector<WaterMover> PhysicsWorld::water_movers(JPH::RVec3Arg around, double reach) const {
	std::vector<WaterMover> out;
	const JPH::BodyLockInterface &locks = m_system->GetBodyLockInterface();
	for (const JPH::BodyID &id : m_active) {
		WaterMover mover;
		{
			JPH::BodyLockRead lock(locks, id);
			if (!lock.Succeeded() || !lock.GetBody().IsDynamic() || lock.GetBody().GetObjectLayer() == Layers::GHOST) {
				continue;
			}
			const JPH::Body &body = lock.GetBody();
			const JPH::AABox bounds = body.GetShape()->GetLocalBounds();
			const JPH::RMat44 frame = body.GetCenterOfMassTransform();
			const JPH::Vec3 half = bounds.GetExtent();
			mover.id = id.GetIndexAndSequenceNumber();
			mover.middle = frame * bounds.GetCenter();
			// Small things are only noticed close by.
			const double size = double(half.Length());
			if (double((mover.middle - around).Length()) - size > std::min(reach, 16.0 + 60.0 * size)) {
				continue;
			}
			mover.set_box({ frame.GetAxisX(), frame.GetAxisY(), frame.GetAxisZ() }, { half.GetX(), half.GetY(), half.GetZ() }, up_at(mover.middle));
			mover.velocity = body.GetLinearVelocity();
		}
		if (find_water(mover, id)) {
			out.push_back(mover);
		}
	}
	return out;
}

void PhysicsWorld::set_chart(const Chart &chart, double side) {
	if (m_ground) {
		m_ground->set_chart(chart); // its tiles are made again when something needs them
	}
	JPH::BodyIDVector ids;
	m_system->GetBodies(ids);
	JPH::BodyInterface &bodies = m_system->GetBodyInterface();
	for (const JPH::BodyID &id : ids) {
		JPH::RVec3 at;
		JPH::Quat rotation;
		bodies.GetPositionAndRotation(id, at, rotation);
		Place place = m_chart.place(to_planet(at));
		const bool turned = side > 0.0 && worldgen::nearest_copy(place.x, place.z, chart.x, chart.z, side);
		const JPH::RVec3 there = to_jolt(chart.position(place));
		JPH::Quat turn = upright_at(at).Conjugated();
		if (turned) {
			turn = JPH::Quat(0, 1, 0, 0) * turn; // half way round
		}
		turn = (upright_at(there) * turn).Normalized();
		bodies.SetPositionAndRotation(id, there, (turn * rotation).Normalized(), JPH::EActivation::DontActivate);
		if (bodies.IsActive(id)) {
			bodies.SetLinearAndAngularVelocity(id, turn * bodies.GetLinearVelocity(id), turn * bodies.GetAngularVelocity(id));
		}
	}
	m_chart = chart;
}

void PhysicsWorld::require_ground(JPH::RVec3Arg at, JPH::Vec3Arg velocity, double radius) {
	if (!m_ground) {
		return;
	}
	const Place place = m_chart.place(to_planet(at));
	const JPH::Vec3 way = upright_at(at).Conjugated() * velocity * kAhead; // x and z as on the map
	const double low = place.altitude - radius - kGroundMargin + std::min(0.0, double(way.GetY()));
	const GroundSource &ground = m_ground->ground();
	const double far = std::hypot(double(way.GetX()), double(way.GetZ()));
	// Cliffs on the way count as well: the ground may rise as fast as one gets there.
	if (low - far > std::max(double(ground.height(place.x, place.z)), double(ground.height(place.x + way.GetX(), place.z + way.GetZ())))) {
		return;
	}
	m_ground->require(place.x, place.z, radius + kGroundMargin, way.GetX(), way.GetZ());
}

bool PhysicsWorld::watched(JPH::RVec3Arg at, double reach) const {
	for (const JPH::RVec3 &watcher : m_watchers) {
		if (double((at - watcher).LengthSq()) < reach * reach) {
			return true;
		}
	}
	return m_watchers.empty();
}

// What is far from everybody stops where it is.
void PhysicsWorld::rest_far_bodies() {
	if (m_watchers.empty()) {
		return;
	}
	JPH::BodyInterface &bodies = m_system->GetBodyInterface();
	m_active.clear();
	m_system->GetActiveBodies(JPH::EBodyType::RigidBody, m_active);
	for (const JPH::BodyID &id : m_active) {
		if (bodies.GetMotionType(id) == JPH::EMotionType::Dynamic && !watched(bodies.GetCenterOfMassPosition(id), kSimulated * 1.1)) {
			Resting resting{ id, JPH::Vec3::sZero(), JPH::Vec3::sZero() };
			bodies.GetLinearAndAngularVelocity(id, resting.velocity, resting.angular);
			bodies.DeactivateBody(id);
			m_resting.push_back(resting);
		}
	}
}

// And goes on when somebody comes near.
void PhysicsWorld::wake_near_bodies() {
	const auto done = [this](const Resting &resting) {
		if (!is_valid(resting.body)) {
			return true;
		}
		JPH::BodyInterface &bodies = m_system->GetBodyInterface();
		if (!watched(bodies.GetCenterOfMassPosition(resting.body), kSimulated)) {
			return false;
		}
		if (!bodies.IsActive(resting.body)) { // else something has woken it already
			bodies.ActivateBody(resting.body);
			bodies.SetLinearAndAngularVelocity(resting.body, resting.velocity, resting.angular);
		}
		return true;
	};
	m_resting.erase(std::remove_if(m_resting.begin(), m_resting.end(), done), m_resting.end());
}

void PhysicsWorld::prepare_bodies(float dt) {
	wake_near_bodies();
	rest_far_bodies();
	m_active.clear();
	m_system->GetActiveBodies(JPH::EBodyType::RigidBody, m_active);
	for (const JPH::BodyID &id : m_active) {
		JPH::BodyLockWrite lock(m_system->GetBodyLockInterface(), id);
		if (!lock.Succeeded() || !lock.GetBody().IsDynamic()) {
			continue;
		}
		JPH::Body &body = lock.GetBody();
		const JPH::RVec3 at = body.GetCenterOfMassPosition();
		const JPH::Vec3 half = body.GetWorldSpaceBounds().GetExtent();
		const JPH::Vec3 gravity = gravity_at(at);
		// Jolt itself pulls straight down; this is what is missing to the planet's centre.
		body.AddForce((gravity - m_system->GetGravity()) / body.GetMotionProperties()->GetInverseMass());
		if (body.GetObjectLayer() == Layers::GHOST) { // touches neither ground nor water
			continue;
		}
		const Place place = m_chart.place(to_planet(at));
		const JPH::Vec3 velocity = body.GetLinearVelocity();
		lock.ReleaseLock(); // adding ground tiles locks bodies itself
		require_ground(at, velocity, double(half.ReduceMax()));
		Water water;
		if (wet_at(at, place, water, id) && place.altitude < water.level + double(half.Length())) {
			JPH::BodyLockWrite again(m_system->GetBodyLockInterface(), id);
			if (again.Succeeded()) {
				JPH::Body &wet = again.GetBody();
				const float density = 1.0f / (wet.GetMotionProperties()->GetInverseMass() * std::max(wet.GetShape()->GetVolume(), 1e-6f));
				wet.ApplyBuoyancyImpulse(to_jolt(m_chart.position({ place.x, water.level, place.z })), up_at(at), 1000.0f / density, 0.5f, 0.05f,
						upright_at(at) * water.flow, gravity, dt);
			}
		}
	}
}

// A fast object or a hard push can end up under the surface. It rises out again: quickly from
// deep down, gently near the top.
void PhysicsWorld::raise_buried() {
	JPH::BodyInterface &bodies = m_system->GetBodyInterface();
	for (const JPH::BodyID &id : m_active) {
		if (!bodies.IsAdded(id) || bodies.GetMotionType(id) != JPH::EMotionType::Dynamic || bodies.GetObjectLayer(id) == Layers::GHOST) {
			continue;
		}
		const JPH::RVec3 at = bodies.GetCenterOfMassPosition(id);
		const float depth = depth_of(id, at);
		if (depth <= 0.05f) {
			continue;
		}
		const JPH::Vec3 up = up_at(at);
		// Set, not added: it must not shoot out.
		const bool hull = m_hulls.count(id.GetIndexAndSequenceNumber()) > 0;
		const float speed = hull ? std::min(0.6f + 4.0f * depth, 30.0f) : std::min(1.5f + 6.0f * depth, 60.0f);
		const auto rise = [&bodies, up, speed](const JPH::BodyID &body, bool still) {
			const JPH::Vec3 velocity = bodies.GetLinearVelocity(body);
			bodies.SetLinearVelocity(body, velocity + up * (speed - velocity.Dot(up)));
			if (still) { // the ground must not turn it over on the way
				bodies.SetAngularVelocity(body, bodies.GetAngularVelocity(body) * 0.5f);
			}
		};
		rise(id, hull);
		if (hull) { // with all that hangs on it
			for (const Hinge &hinge : m_hinges) {
				if (hinge.joint && (hinge.base == id || hinge.moving == id)) {
					rise(hinge.base == id ? hinge.moving : hinge.base, true);
				}
			}
		}
	}
}

// Metres under the surface: of the centre of mass, or for something big of the deepest place on it.
float PhysicsWorld::depth_of(const JPH::BodyID &id, JPH::RVec3Arg at) const {
	const GroundSource &ground = m_ground->ground();
	const Place place = m_chart.place(to_planet(at));
	const auto found = m_hulls.find(id.GetIndexAndSequenceNumber());
	if (found == m_hulls.end()) {
		return float(double(ground.height(place.x, place.z)) - place.altitude);
	}
	const double reach = double(m_system->GetBodyInterface().GetShape(id)->GetLocalBounds().GetExtent().Length());
	if (place.altitude > double(ground.height(place.x, place.z)) + reach * 3.0 + 5.0) {
		return 0.0f;
	}
	const JPH::Quat turn = m_system->GetBodyInterface().GetRotation(id);
	double deepest = 0.0;
	for (const JPH::Vec3 &point : found->second) {
		const Place there = m_chart.place(to_planet(at + turn * point));
		deepest = std::max(deepest, double(ground.height(there.x, there.z)) - there.altitude);
	}
	return float(deepest) - kSinksIn;
}

bool PhysicsWorld::is_valid(const JPH::BodyID &id) const {
	return !id.IsInvalid() && m_system->GetBodyInterface().IsAdded(id);
}

bool PhysicsWorld::is_dynamic(const JPH::BodyID &id) const {
	return is_valid(id) && m_system->GetBodyInterface().GetMotionType(id) == JPH::EMotionType::Dynamic;
}

namespace {
// Skips one body in queries.
class IgnoreBodyFilter final : public JPH::BodyFilter {
public:
	explicit IgnoreBodyFilter(const JPH::BodyID &id) :
			m_id(id) {}
	bool ShouldCollide(const JPH::BodyID &id) const override { return id != m_id; }
	bool ShouldCollideLocked(const JPH::Body &body) const override { return body.GetID() != m_id; }

private:
	JPH::BodyID m_id;
};
} // namespace

RayHit PhysicsWorld::cast_ray(JPH::RVec3Arg origin, JPH::Vec3Arg direction, float max_distance,
		const JPH::BodyID &ignore) const {
	RayHit out;
	if (direction.LengthSq() < 1.0e-12f || max_distance <= 0.0f) {
		return out;
	}
	const JPH::Vec3 dir = direction.Normalized() * max_distance;
	const JPH::RRayCast ray(origin, dir);
	JPH::RayCastResult result;
	const IgnoreBodyFilter body_filter(ignore);
	const NotGhostFilter solid;
	if (!m_system->GetNarrowPhaseQuery().CastRay(ray, result, {}, solid, body_filter)) {
		return out;
	}
	out.hit = true;
	out.body = result.mBodyID;
	out.position = ray.GetPointOnRay(result.mFraction);
	out.distance = result.mFraction * max_distance;
	JPH::BodyLockRead lock(m_system->GetBodyLockInterface(), result.mBodyID);
	if (lock.Succeeded()) {
		out.normal = lock.GetBody().GetWorldSpaceSurfaceNormal(result.mSubShapeID2, out.position);
	}
	return out;
}

void PhysicsWorld::apply_wind(JPH::Vec3Arg wind_velocity, float drag_scale) {
	const JPH::Vec3 wind = wind_velocity;
	apply_wind([wind](const Place &) { return wind; }, drag_scale);
}

void PhysicsWorld::apply_wind(const std::function<JPH::Vec3(const Place &)> &wind_at, float drag_scale) {
	constexpr float air_density = 1.225f; // kg/m^3
	constexpr float drag_coefficient = 1.05f; // flat-faced box
	JPH::BodyIDVector ids;
	m_system->GetBodies(ids);
	JPH::BodyInterface &bi = m_system->GetBodyInterface();
	for (const JPH::BodyID &id : ids) {
		if (bi.GetMotionType(id) != JPH::EMotionType::Dynamic) {
			continue;
		}
		// Cross-section facing the wind: project the world AABB onto the wind direction.
		JPH::Vec3 extent;
		float height = 0.0f;
		JPH::Vec3 wind = JPH::Vec3::sZero();
		float mass = 0.0f;
		bool active = false;
		{
			JPH::BodyLockRead lock(m_system->GetBodyLockInterface(), id);
			if (!lock.Succeeded()) {
				continue;
			}
			mass = 1.0f / std::max(lock.GetBody().GetMotionProperties()->GetInverseMass(), 1e-6f);
			active = lock.GetBody().IsActive();
			const JPH::AABox bounds = lock.GetBody().GetWorldSpaceBounds();
			extent = bounds.GetSize();
			const JPH::RVec3 at = lock.GetBody().GetCenterOfMassPosition();
			const Place place = m_chart.place(to_planet(at));
			if (!watched(at, kSimulated)) {
				continue;
			}
			wind = wind_at(place);
			height = float(place.altitude);
			if (m_ground) {
				height -= m_ground->ground().height(place.x, place.z);
			}
		}
		if (wind.Length() < kFeltWind) {
			continue; // no block notices, and what lies still can stay asleep
		}
		// Wind speed grows with height (power-law boundary layer), calm right at the ground. What it
		// has blown along already feels less of it.
		wind = wind * std::pow(std::clamp(height, 0.25f, 60.0f) / 10.0f, 0.2f) - bi.GetLinearVelocity(id);
		const float speed = wind.Length();
		if (speed < 0.01f) {
			continue;
		}
		const JPH::Vec3 wind_dir = wind / speed;
		const float area = std::fabs(wind_dir.GetX()) * extent.GetY() * extent.GetZ() +
				std::fabs(wind_dir.GetZ()) * extent.GetY() * extent.GetX() +
				std::fabs(wind_dir.GetY()) * extent.GetX() * extent.GetZ();
		// Blocks are blown about more than they really would be; vehicles stand as firmly as real ones.
		const float scale = m_hulls.count(id.GetIndexAndSequenceNumber()) ? std::min(drag_scale, 1.0f) : drag_scale;
		const float force = 0.5f * air_density * drag_coefficient * area * speed * speed * scale;
		// What lies still (asleep) is only woken by wind that could move it: a tenth of its weight.
		// Otherwise every breeze would keep every vehicle in the world awake, costing time each step.
		if (!active && force < 0.1f * mass * 9.81f) {
			continue;
		}
		// Waking what is awake already starts its time to fall asleep again (Jolt resets the sleep
		// timer on every activation): pushed so each step, a vehicle the wind can't move would stay
		// awake for good. So only what is asleep is woken; the rest is pushed as it is.
		bi.AddForce(id, wind_dir * force, active ? JPH::EActivation::DontActivate : JPH::EActivation::Activate);
	}
}

void PhysicsWorld::apply_impulse(const JPH::BodyID &id, JPH::Vec3Arg impulse) {
	if (is_dynamic(id)) {
		m_system->GetBodyInterface().AddImpulse(id, impulse);
		m_system->GetBodyInterface().ActivateBody(id);
	}
}

void PhysicsWorld::remove_body(const JPH::BodyID &id) {
	if (!is_valid(id)) {
		return;
	}
	JPH::BodyInterface &bi = m_system->GetBodyInterface();
	for (Hinge &hinge : m_hinges) {
		if (hinge.joint && (hinge.base == id || hinge.moving == id)) {
			m_system->RemoveConstraint(hinge.joint);
			hinge.joint = nullptr;
		}
	}
	for (std::unique_ptr<Drive> &drive : m_drives) {
		if (drive && drive->has(id) && !drive->remove_body(id)) {
			drive.reset();
		}
	}
	m_hulls.erase(id.GetIndexAndSequenceNumber());
	m_dry.erase(id.GetIndexAndSequenceNumber());
	const bool held = is_dynamic(id); // what lies on it or leans against it must notice
	JPH::AABox around = bi.GetTransformedShape(id).GetWorldSpaceBounds();
	bi.RemoveBody(id);
	bi.DestroyBody(id);
	if (held) {
		around.ExpandBy(JPH::Vec3::sReplicate(0.1f));
		bi.ActivateBodiesInAABox(around, {}, {});
	}
}

void PhysicsWorld::set_body_state(const JPH::BodyID &id, JPH::RVec3Arg position, JPH::QuatArg rotation, JPH::Vec3Arg velocity,
		JPH::Vec3Arg angular_velocity, bool awake) {
	if (!is_dynamic(id)) {
		return;
	}
	JPH::BodyInterface &bi = m_system->GetBodyInterface();
	bi.SetPositionAndRotation(id, position, rotation.Normalized(), awake ? JPH::EActivation::Activate : JPH::EActivation::DontActivate);
	if (awake) {
		bi.SetLinearAndAngularVelocity(id, velocity, angular_velocity);
	} else {
		bi.DeactivateBody(id); // also stops it
	}
}

std::vector<JPH::BodyID> PhysicsWorld::awake_bodies() const {
	JPH::BodyIDVector ids;
	m_system->GetActiveBodies(JPH::EBodyType::RigidBody, ids);
	std::vector<JPH::BodyID> out;
	out.reserve(ids.size());
	for (const JPH::BodyID &id : ids) {
		if (is_dynamic(id)) {
			out.push_back(id);
		}
	}
	return out;
}

void PhysicsWorld::optimize_broad_phase() { m_system->OptimizeBroadPhase(); }

void PhysicsWorld::step(float dt) {
	const auto start = std::chrono::steady_clock::now();
	prepare_bodies(dt);
	drive_hinges(dt);
	for (const std::unique_ptr<Drive> &drive : m_drives) {
		if (drive) {
			drive->begin(dt);
		}
	}
	m_system->Update(dt, m_settings.collision_steps, m_temp.get(), m_jobs.get());
	const Drive::GroundAt ground_at = [this](JPH::RVec3Arg at) {
		const Place place = m_chart.place(to_planet(at));
		return m_ground ? m_ground->ground().mix(place.x, place.z) : GroundMix{};
	};
	for (const std::unique_ptr<Drive> &drive : m_drives) {
		if (drive) {
			drive->finish(dt, ground_at, m_wet);
		}
	}
	if (m_ground) {
		raise_buried();
		m_ground->advance(dt);
	}
	m_last_step_ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - start).count();
}

JPH::RVec3 PhysicsWorld::get_position(const JPH::BodyID &id) const {
	return m_system->GetBodyInterface().GetPosition(id);
}

JPH::Quat PhysicsWorld::get_rotation(const JPH::BodyID &id) const {
	return m_system->GetBodyInterface().GetRotation(id);
}

JPH::RMat44 PhysicsWorld::get_world_transform(const JPH::BodyID &id) const {
	return m_system->GetBodyInterface().GetWorldTransform(id);
}

std::vector<PhysicsWorld::Moving> PhysicsWorld::moving() const {
	std::vector<Moving> out;
	for (const JPH::BodyID &id : m_active) {
		JPH::BodyLockRead lock(m_system->GetBodyLockInterface(), id);
		if (lock.Succeeded() && lock.GetBody().IsDynamic()) {
			out.push_back({ lock.GetBody().GetCenterOfMassPosition(), 0.6f * lock.GetBody().GetWorldSpaceBounds().GetExtent().Length(), lock.GetBody().GetLinearVelocity() });
		}
	}
	return out;
}

JPH::uint PhysicsWorld::get_body_count() const { return m_system->GetNumBodies(); }

JPH::uint PhysicsWorld::get_active_body_count() const {
	return m_system->GetNumActiveBodies(JPH::EBodyType::RigidBody);
}

} // namespace unp::physics
