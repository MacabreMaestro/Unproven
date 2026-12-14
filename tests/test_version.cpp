#include <doctest/doctest.h>

#include "core/common/version.h"

#include <string>

TEST_CASE("version info is populated") {
	CHECK(std::string(sw::version()).size() >= 5); // "x.y.z"
	const std::string jolt = sw::jolt_version();
	CHECK(jolt.find('.') != std::string::npos);
	CHECK(sw::is_double_precision() == false); // flip when SW_DOUBLE_PRECISION is turned on
}
