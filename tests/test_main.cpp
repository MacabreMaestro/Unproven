#define DOCTEST_CONFIG_IMPLEMENT
#include <doctest/doctest.h>

#include "core/physics/jolt_runtime.h"

int main(int argc, char **argv) {
	unp::physics::JoltRuntime::init();
	doctest::Context context(argc, argv);
	const int result = context.run();
	unp::physics::JoltRuntime::shutdown();
	return result;
}
