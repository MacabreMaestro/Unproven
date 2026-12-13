#include "gdext/singletons/bg_info.h"

#include "core/common/version.h"

#include <godot_cpp/core/class_db.hpp>

namespace bg::gdext {

void BGInfo::_bind_methods() {
	ClassDB::bind_method(D_METHOD("get_version"), &BGInfo::get_version);
	ClassDB::bind_method(D_METHOD("get_jolt_version"), &BGInfo::get_jolt_version);
	ClassDB::bind_method(D_METHOD("get_build_type"), &BGInfo::get_build_type);
	ClassDB::bind_method(D_METHOD("is_double_precision"), &BGInfo::is_double_precision);
}

String BGInfo::get_version() const { return String(bg::version()); }

String BGInfo::get_jolt_version() const { return String(bg::jolt_version().c_str()); }

String BGInfo::get_build_type() const {
#if !defined(DEBUG_ENABLED)
	return "release";
#elif defined(NDEBUG)
	return "dev";
#else
	return "debug";
#endif
}

bool BGInfo::is_double_precision() const { return bg::is_double_precision(); }

} // namespace bg::gdext
