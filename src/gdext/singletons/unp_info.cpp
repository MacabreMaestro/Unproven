#include "gdext/singletons/unp_info.h"

#include "core/common/version.h"

#include <godot_cpp/core/class_db.hpp>

namespace unp::gdext {

void UnpInfo::_bind_methods() {
	ClassDB::bind_method(D_METHOD("get_version"), &UnpInfo::get_version);
	ClassDB::bind_method(D_METHOD("get_jolt_version"), &UnpInfo::get_jolt_version);
	ClassDB::bind_method(D_METHOD("get_build_type"), &UnpInfo::get_build_type);
	ClassDB::bind_method(D_METHOD("is_double_precision"), &UnpInfo::is_double_precision);
}

String UnpInfo::get_version() const { return String(unp::version()); }

String UnpInfo::get_jolt_version() const { return String(unp::jolt_version().c_str()); }

String UnpInfo::get_build_type() const {
#if !defined(DEBUG_ENABLED)
	return "release";
#elif defined(NDEBUG)
	return "dev";
#else
	return "debug";
#endif
}

bool UnpInfo::is_double_precision() const { return unp::is_double_precision(); }

} // namespace unp::gdext
