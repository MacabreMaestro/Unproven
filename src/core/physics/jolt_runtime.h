#pragma once

namespace unp::physics {

// Process-wide Jolt setup. Call init() once before creating any PhysicsWorld,
// shutdown() after the last one is destroyed.
class JoltRuntime {
public:
	using LogFn = void (*)(const char *message);

	static void set_log_function(LogFn fn); // optional; defaults to stderr
	static void init();
	static void shutdown();
	static bool is_initialized();
};

} // namespace unp::physics
