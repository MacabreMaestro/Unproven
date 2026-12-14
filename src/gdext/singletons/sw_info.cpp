#include "gdext/singletons/sw_info.h"

#include "core/common/version.h"

#include <godot_cpp/core/class_db.hpp>

namespace sw::gdext {

void SWInfo::_bind_methods() {
	ClassDB::bind_method(D_METHOD("get_version"), &SWInfo::get_version);
	ClassDB::bind_method(D_METHOD("get_jolt_version"), &SWInfo::get_jolt_version);
	ClassDB::bind_method(D_METHOD("get_build_type"), &SWInfo::get_build_type);
	ClassDB::bind_method(D_METHOD("is_double_precision"), &SWInfo::is_double_precision);
}

String SWInfo::get_version() const { return String(sw::version()); }

String SWInfo::get_jolt_version() const { return String(sw::jolt_version().c_str()); }

String SWInfo::get_build_type() const {
#if !defined(DEBUG_ENABLED)
	return "release";
#elif defined(NDEBUG)
	return "dev";
#else
	return "debug";
#endif
}

bool SWInfo::is_double_precision() const { return sw::is_double_precision(); }

} // namespace sw::gdext
