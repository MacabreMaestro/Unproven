#include "gdext/resources/unp_baked_vehicle.h"

#include "core/physics/physics_world.h"
#include "gdext/resources/unp_build.h"

#include <Jolt/Physics/Collision/CollisionCollectorImpl.h>
#include <Jolt/Physics/Collision/TransformedShape.h>

#include <godot_cpp/classes/mesh.hpp>
#include <godot_cpp/core/class_db.hpp>

namespace unp::gdext {

namespace {
JPH::Vec3 to_vec3(const unp::building::Point &p) { return JPH::Vec3(p.x, p.y, p.z); }
Vector3 from_point(const unp::building::Point &p) { return Vector3(p.x, p.y, p.z); }
} // namespace

void UnpBakedVehicle::_bind_methods() {
	ClassDB::bind_method(D_METHOD("get_body_count"), &UnpBakedVehicle::get_body_count);
	ClassDB::bind_method(D_METHOD("get_body", "body"), &UnpBakedVehicle::get_body);
	ClassDB::bind_method(D_METHOD("get_mesh", "body"), &UnpBakedVehicle::get_mesh);
	ClassDB::bind_method(D_METHOD("get_glass_mesh", "body"), &UnpBakedVehicle::get_glass_mesh);
	ClassDB::bind_method(D_METHOD("get_dark_glass_mesh", "body"), &UnpBakedVehicle::get_dark_glass_mesh);
	ClassDB::bind_method(D_METHOD("get_collider_mesh", "body"), &UnpBakedVehicle::get_collider_mesh);
	ClassDB::bind_method(D_METHOD("get_bounds"), &UnpBakedVehicle::get_bounds);
	ClassDB::bind_method(D_METHOD("get_hidden"), &UnpBakedVehicle::get_hidden);
	ClassDB::bind_method(D_METHOD("get_filled"), &UnpBakedVehicle::get_filled);
}

void UnpBakedVehicle::bake(const unp::building::Build &build, const unp::building::Filling *filling) {
	const std::vector<unp::building::BodyPlan> plan = build.bodies(filling);
	m_bodies.assign(plan.size(), {});
	m_hidden.clear();
	m_filled = 0;
	if (filling != nullptr) {
		for (const auto &[spot, volume] : filling->volumes.standing) {
			if (filling->hides(volume)) {
				m_hidden.push_back(spot.at);
			}
		}
		for (std::size_t v = 0; v < filling->kinds.size(); ++v) {
			m_filled += filling->fills(int(v)) ? 1 : 0;
		}
	}
	std::vector<int> carrier(plan.size()); // the solid body each one's weight is on
	for (std::size_t i = 0; i < plan.size(); ++i) {
		Body &body = m_bodies[i];
		body.plan = plan[i];
		body.mesh = build.body_mesh(plan, int(i), filling, &body.glass, &body.dark);
		// Parents come first (Build::bodies()).
		const int parent = plan[i].parent;
		carrier[i] = int(i);
		const bool turns = !plan[i].main && !plan[i].loose;
		if (!turns || plan[i].primary) {
			std::vector<unp::physics::HullPart> parts;
			for (const unp::building::Solid &from : build.body_solids(plan, int(i), filling)) {
				unp::physics::HullPart part;
				part.box = from.box;
				part.middle = to_vec3(from.middle);
				part.half = to_vec3(from.half);
				part.density = from.density;
				part.stairs = from.stairs;
				for (const unp::building::Point &p : from.points) {
					part.points.push_back(to_vec3(p));
				}
				parts.push_back(std::move(part));
			}
			body.shape = unp::physics::make_hull(parts);
			body.solids = body.shape != nullptr ? int(parts.size()) : 0;
		}
		if (turns && body.shape == nullptr) {
			body.ghost = true;
			JPH::AABox box;
			for (const unp::building::Point &p : body.mesh.points) {
				box.Encapsulate(to_vec3(p));
			}
			if (!box.IsValid()) {
				box = JPH::AABox(to_vec3(plan[i].hinge), 0.05f);
			}
			body.middle = box.GetCenter();
			body.half = box.GetExtent();
		} else if (body.shape == nullptr && i > 0) {
			carrier[i] = carrier[std::size_t(parent)];
		}
		m_bodies[std::size_t(carrier[i])].mass += plan[i].mass;
	}
	unp::building::Cell low, high;
	build.bounds(low, high);
	const float cell = unp::building::kCell;
	m_bounds = AABB(Vector3(float(low.x), float(low.y), float(low.z)) * cell,
			Vector3(float(high.x - low.x + 1), float(high.y - low.y + 1), float(high.z - low.z + 1)) * cell);
}

TypedArray<Vector3i> UnpBakedVehicle::get_hidden() const {
	TypedArray<Vector3i> out;
	for (const unp::building::Cell &c : m_hidden) {
		out.push_back(Vector3i(c.x, c.y, c.z));
	}
	return out;
}

Dictionary UnpBakedVehicle::get_body(int index) const {
	Dictionary out;
	ERR_FAIL_INDEX_V(index, int(m_bodies.size()), out);
	const Body &body = m_bodies[std::size_t(index)];
	out["id"] = int64_t(body.plan.id);
	out["kind"] = body.plan.main ? StringName("main") : body.plan.loose ? StringName("loose") : body.plan.kind == unp::building::Joint::kServo ? StringName("servo") : body.plan.kind == unp::building::Joint::kSlider ? StringName("carriage") : StringName("hinge");
	out["parent"] = body.plan.parent;
	out["hinge"] = from_point(body.plan.hinge);
	out["axis"] = from_point(body.plan.axis);
	out["low"] = body.plan.low;
	out["high"] = body.plan.high;
	out["large"] = body.plan.large;
	out["torque"] = body.plan.torque;
	out["shape"] = body.plan.shape;
	out["joint_turn"] = body.plan.joint_turn;
	PackedInt32Array paint; // its joint part's colours, 0xRRGGBB (its pistons')
	for (const std::uint32_t color : body.plan.paint) {
		paint.push_back(int32_t(color));
	}
	out["paint"] = paint;
	out["primary"] = body.plan.main || body.plan.loose || body.plan.primary;
	out["joint"] = Vector3i(body.plan.joint.x, body.plan.joint.y, body.plan.joint.z);
	out["key"] = unp::building::body_key(body.plan.id);
	out["mass"] = body.mass;
	out["solids"] = body.solids;
	out["ghost"] = body.ghost;
	out["parts"] = body.plan.parts;
	return out;
}

Array UnpBakedVehicle::get_mesh(int body) const {
	ERR_FAIL_INDEX_V(body, int(m_bodies.size()), Array());
	return to_arrays(m_bodies[std::size_t(body)].mesh);
}

Array UnpBakedVehicle::get_glass_mesh(int body) const {
	ERR_FAIL_INDEX_V(body, int(m_bodies.size()), Array());
	return to_arrays(m_bodies[std::size_t(body)].glass);
}

Array UnpBakedVehicle::get_dark_glass_mesh(int body) const {
	ERR_FAIL_INDEX_V(body, int(m_bodies.size()), Array());
	return to_arrays(m_bodies[std::size_t(body)].dark);
}

Array UnpBakedVehicle::get_collider_mesh(int body) const {
	Array out;
	ERR_FAIL_INDEX_V(body, int(m_bodies.size()), out);
	const JPH::Shape *shape = m_bodies[std::size_t(body)].shape.GetPtr();
	if (shape == nullptr) {
		return out;
	}
	PackedVector3Array points;
	JPH::AllHitCollisionCollector<JPH::TransformedShapeCollector> leaves;
	const JPH::AABox everywhere = JPH::AABox::sBiggest();
	shape->CollectTransformedShapes(everywhere, shape->GetCenterOfMass(), JPH::Quat::sIdentity(), JPH::Vec3::sReplicate(1.0f), JPH::SubShapeIDCreator(), leaves, {});
	constexpr int kMost = 64;
	JPH::Float3 corners[kMost * 3];
	for (const JPH::TransformedShape &leaf : leaves.mHits) {
		JPH::TransformedShape::GetTrianglesContext context;
		leaf.GetTrianglesStart(context, everywhere, JPH::RVec3::sZero());
		for (int count = leaf.GetTrianglesNext(context, kMost, corners); count > 0; count = leaf.GetTrianglesNext(context, kMost, corners)) {
			for (int i = 0; i < count; ++i) { // the other way round: Godot's front faces are clockwise
				for (const int c : { 0, 2, 1 }) {
					const JPH::Float3 &p = corners[i * 3 + c];
					points.push_back(Vector3(p.x, p.y, p.z));
				}
			}
		}
	}
	out.resize(Mesh::ARRAY_MAX);
	out[Mesh::ARRAY_VERTEX] = points;
	return out;
}

} // namespace unp::gdext
