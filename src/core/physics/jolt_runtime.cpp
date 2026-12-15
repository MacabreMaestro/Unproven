#include <Jolt/Jolt.h>

#include "core/physics/jolt_runtime.h"

#include <Jolt/Core/Factory.h>
#include <Jolt/Core/IssueReporting.h>
#include <Jolt/RegisterTypes.h>

#include <cstdarg>
#include <cstdio>

namespace unp::physics {

namespace {
JoltRuntime::LogFn g_log = nullptr;
bool g_initialized = false;

void emit(const char *msg) {
	if (g_log) {
		g_log(msg);
	} else {
		std::fprintf(stderr, "%s\n", msg);
	}
}

void trace_impl(const char *fmt, ...) {
	char buffer[1024];
	va_list args;
	va_start(args, fmt);
	std::vsnprintf(buffer, sizeof(buffer), fmt, args);
	va_end(args);
	char line[1100];
	std::snprintf(line, sizeof(line), "[Jolt] %s", buffer);
	emit(line);
}

#ifdef JPH_ENABLE_ASSERTS
bool assert_failed_impl(const char *expr, const char *msg, const char *file, JPH::uint line_no) {
	char line[1024];
	std::snprintf(line, sizeof(line), "[Jolt ASSERT] %s:%u: (%s) %s", file, line_no, expr, msg ? msg : "");
	emit(line);
	return false; // false = log and continue; true = trigger a debugger breakpoint
}
#endif
} // namespace

void JoltRuntime::set_log_function(LogFn fn) { g_log = fn; }

void JoltRuntime::init() {
	if (g_initialized) {
		return;
	}
	JPH::RegisterDefaultAllocator();
	JPH::Trace = trace_impl;
	JPH_IF_ENABLE_ASSERTS(JPH::AssertFailed = assert_failed_impl;)
	JPH::Factory::sInstance = new JPH::Factory();
	JPH::RegisterTypes(); // aborts if your build's defines don't match the library's
	g_initialized = true;
}

void JoltRuntime::shutdown() {
	if (!g_initialized) {
		return;
	}
	JPH::UnregisterTypes();
	delete JPH::Factory::sInstance;
	JPH::Factory::sInstance = nullptr;
	g_initialized = false;
}

bool JoltRuntime::is_initialized() { return g_initialized; }

} // namespace unp::physics
