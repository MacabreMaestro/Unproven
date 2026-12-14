#include <Jolt/Jolt.h>

#include "core/common/version.h"

#ifndef SW_VERSION_STRING
#define SW_VERSION_STRING "0.0.0-dev"
#endif

namespace sw {

const char *version() { return SW_VERSION_STRING; }

std::string jolt_version() {
	return std::to_string(JPH_VERSION_MAJOR) + "." + std::to_string(JPH_VERSION_MINOR) + "." +
			std::to_string(JPH_VERSION_PATCH);
}

bool is_double_precision() {
#ifdef JPH_DOUBLE_PRECISION
	return true;
#else
	return false;
#endif
}

} // namespace sw
