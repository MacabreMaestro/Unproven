#include <doctest/doctest.h>

#include "core/common/version.h"

#include <string>

TEST_CASE("version info is populated") {
	CHECK(std::string(bg::version()).size() >= 5); // "x.y.z"
	const std::string jolt = bg::jolt_version();
	CHECK(jolt.find('.') != std::string::npos);
	CHECK(bg::is_double_precision() == false); // flip when BG_DOUBLE_PRECISION is turned on
}
