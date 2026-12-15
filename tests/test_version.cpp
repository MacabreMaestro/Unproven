#include <doctest/doctest.h>

#include "core/common/version.h"

#include <string>

TEST_CASE("version info is populated") {
	CHECK(std::string(unp::version()).size() >= 5); // "x.y.z"
	const std::string jolt = unp::jolt_version();
	CHECK(jolt.find('.') != std::string::npos);
	CHECK(unp::is_double_precision() == false); // flip when UNP_DOUBLE_PRECISION is turned on
}
