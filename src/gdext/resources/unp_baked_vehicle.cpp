#include "gdext/resources/unp_baked_vehicle.h"

#include "core/physics/physics_world.h"
#include "gdext/resources/drive_info.h"
#include "gdext/resources/unp_build.h"

#include <Jolt/Physics/Collision/CollisionCollectorImpl.h>
#include <Jolt/Physics/Collision/TransformedShape.h>

#include <godot_cpp/classes/image.hpp>
#include <godot_cpp/classes/mesh.hpp>
#include <godot_cpp/core/class_db.hpp>

#include <algorithm>

namespace unp::gdext {

namespace {
JPH::Vec3 to_vec3(const unp::building::Point &p) { return JPH::Vec3(p.x, p.y, p.z); }
Vector3 from_point(const unp::building::Point &p) { return Vector3(p.x, p.y, p.z); }
} // namespace

void UnpBakedVehicle::_bind_methods() {
	ClassDB::bind_method(D_METHOD("get_body_count"), &UnpBakedVehicle::get_body_count);
	ClassDB::bind_method(D_METHOD("get_body", "body"), &UnpBakedVehicle::get_body);
	ClassDB::bind_method(D_METHOD("get_drive", "settings"), &UnpBakedVehicle::get_drive);
	ClassDB::bind_method(D_METHOD("get_apart"), &UnpBakedVehicle::get_apart);
	ClassDB::bind_method(D_METHOD("get_mesh", "body"), &UnpBakedVehicle::get_mesh);
	ClassDB::bind_method(D_METHOD("get_far_indices", "body"), &UnpBakedVehicle::get_far_indices);
	ClassDB::bind_method(D_METHOD("get_glass_mesh", "body"), &UnpBakedVehicle::get_glass_mesh);
	ClassDB::bind_method(D_METHOD("get_dark_glass_mesh", "body"), &UnpBakedVehicle::get_dark_glass_mesh);
	ClassDB::bind_method(D_METHOD("get_collider_mesh", "body"), &UnpBakedVehicle::get_collider_mesh);
	ClassDB::bind_method(D_METHOD("get_bounds"), &UnpBakedVehicle::get_bounds);
	ClassDB::bind_method(D_METHOD("get_hidden"), &UnpBakedVehicle::get_hidden);
	ClassDB::bind_method(D_METHOD("get_filled"), &UnpBakedVehicle::get_filled);
	ClassDB::bind_method(D_METHOD("get_dry_spaces"), &UnpBakedVehicle::get_dry_spaces);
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
	m_drive = unp::building::plan_drive(build, plan);
	m_apart.clear();
	for (const auto &[spot, part] : build.parts()) {
		const unp::building::Drive drive = part.form().drive;
		if ((drive != unp::building::Drive::kWheel && drive != unp::building::Drive::kAxle && drive != unp::building::Drive::kArm && drive != unp::building::Drive::kSeat) ||
				std::find(m_hidden.begin(), m_hidden.end(), spot.at) != m_hidden.end()) {
			continue;
		}
		Apart one;
		one.spot = spot;
		one.shape = part.shape;
		one.key = unp::building::Build::key_of(spot, part);
		for (std::size_t i = 0; i < plan.size(); ++i) {
			one.body = plan[i].has(part.body) ? int(i) : one.body;
		}
		one.mesh = unp::building::Build::apart_mesh(part, 1);
		const unp::building::Turned &frame = part.turned();
		const unp::building::Point low{ float(spot.at.x), float(spot.at.y), float(spot.at.z) };
		if (drive == unp::building::Drive::kSeat) {
			one.middle = (low + frame.joint_point + unp::building::turn_point(spot.turn, unp::building::kSeatHand - unp::building::kSeatHips)) * unp::building::kCell;
			one.axis = unp::building::turn_point(spot.turn, (unp::building::kSeatHand - unp::building::kSeatFoot).normalized());
		} else { // between its two hubs, the last of its shafts
			const std::size_t last = frame.shafts.size() - 1;
			one.middle = (low + (frame.shafts[last - 1].at + frame.shafts[last].at) * 0.5f) * unp::building::kCell;
			one.axis = frame.shafts[last].way;
		}
		if (drive == unp::building::Drive::kAxle || drive == unp::building::Drive::kArm) {
			one.springs[0] = unp::building::Build::apart_mesh(part, 2);
			one.springs[1] = unp::building::Build::apart_mesh(part, 3);
		}
		m_apart.push_back(std::move(one));
	}
	unp::building::Cell low, high;
	build.bounds(low, high);
	const float cell = unp::building::kCell;
	m_bounds = AABB(Vector3(float(low.x), float(low.y), float(low.z)) * cell,
			Vector3(float(high.x - low.x + 1), float(high.y - low.y + 1), float(high.z - low.z + 1)) * cell);
}

Dictionary UnpBakedVehicle::get_dry_spaces() const {
	Dictionary out;
	if (!m_dry || m_dry->empty()) {
		return out;
	}
	const unp::DrySpaces &from = *m_dry;
	TypedArray<Image> images;
	const std::size_t layer = std::size_t(from.size[0]) * std::size_t(from.size[1]);
	for (int z = 0; z < from.size[2]; ++z) {
		PackedByteArray bytes;
		bytes.resize(int64_t(layer));
		std::copy_n(from.dry.begin() + std::ptrdiff_t(layer * std::size_t(z)), layer, bytes.ptrw());
		images.push_back(Image::create_from_data(from.size[0], from.size[1], false, Image::FORMAT_R8, bytes));
	}
	out["low"] = Vector3(from.low[0], from.low[1], from.low[2]);
	out["size"] = Vector3(float(from.size[0]), float(from.size[1]), float(from.size[2])) * from.step;
	out["images"] = images;
	return out;
}

TypedArray<Vector3i> UnpBakedVehicle::get_hidden() const {
	TypedArray<Vector3i> out;
	for (const unp::building::Cell &c : m_hidden) {
		out.push_back(Vector3i(c.x, c.y, c.z));
	}
	return out;
}

Dictionary UnpBakedVehicle::get_drive(const Dictionary &settings) const {
	if (m_drive.empty() && m_drive.seats.empty()) {
		return Dictionary();
	}
	unp::building::DrivePlan plan = m_drive;
	apply_settings(plan, settings);
	return drive_info(plan);
}

Array UnpBakedVehicle::get_apart() const {
	Array out;
	for (const Apart &one : m_apart) {
		Dictionary of;
		of["at"] = Vector3i(one.key.x, one.key.y, one.key.z);
		of["turn"] = one.spot.turn;
		of["shape"] = one.shape;
		of["body"] = one.body;
		of["low"] = Vector3(float(one.spot.at.x), float(one.spot.at.y), float(one.spot.at.z)) * unp::building::kCell;
		of["mesh"] = to_arrays(one.mesh);
		of["springs"] = one.springs[0].indices.empty() ? Array() : Array::make(to_arrays(one.springs[0]), to_arrays(one.springs[1]));
		of["middle"] = Vector3(one.middle.x, one.middle.y, one.middle.z);
		of["axis"] = Vector3(one.axis.x, one.axis.y, one.axis.z);
		out.push_back(of);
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
	out["joint_key"] = Vector3i(body.plan.key.x, body.plan.key.y, body.plan.key.z);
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

PackedInt32Array UnpBakedVehicle::get_far_indices(int body) const {
	PackedInt32Array out;
	ERR_FAIL_INDEX_V(body, int(m_bodies.size()), out);
	const std::vector<std::int32_t> &far = m_bodies[std::size_t(body)].mesh.far;
	out.resize(int64_t(far.size()));
	std::copy(far.begin(), far.end(), out.ptrw());
	return out;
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
