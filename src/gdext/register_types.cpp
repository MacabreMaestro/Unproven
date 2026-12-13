#include "gdext/register_types.h"

#include "core/common/version.h"
#include "core/physics/jolt_runtime.h"
#include "gdext/nodes/bg_physics_world.h"
#include "gdext/singletons/bg_info.h"

#include <gdextension_interface.h>
#include <godot_cpp/classes/engine.hpp>
#include <godot_cpp/core/defs.hpp>
#include <godot_cpp/core/memory.hpp>
#include <godot_cpp/godot.hpp>
#include <godot_cpp/variant/utility_functions.hpp>

using namespace godot;

namespace {
bg::gdext::BGInfo *g_info = nullptr;

void bg_log(const char *message) {
	UtilityFunctions::print(String(message));
}
} // namespace

// Registration order: core runtime → classes → engine singletons. Unregister in reverse.
void initialize_buildgame(ModuleInitializationLevel level) {
	if (level != MODULE_INITIALIZATION_LEVEL_SCENE) {
		return;
	}
	bg::physics::JoltRuntime::set_log_function(bg_log);
	bg::physics::JoltRuntime::init();

	// --- Classes (add new nodes/resources here) ---
	GDREGISTER_CLASS(bg::gdext::BGInfo);
	GDREGISTER_CLASS(bg::gdext::BGPhysicsWorld);
	// Later: BGStructure, BGWorldChunk, BGWorldStreamer, BGBuildTool, BGPlayerBody, BGPartDefinition...

	// --- Engine singletons ---
	g_info = memnew(bg::gdext::BGInfo);
	Engine::get_singleton()->register_singleton("BGInfo", g_info);

	UtilityFunctions::print(String("[buildgame] extension loaded: core ") + bg::version() +
			", Jolt " + String(bg::jolt_version().c_str()));
}

void uninitialize_buildgame(ModuleInitializationLevel level) {
	if (level != MODULE_INITIALIZATION_LEVEL_SCENE) {
		return;
	}
	if (g_info) {
		Engine::get_singleton()->unregister_singleton("BGInfo");
		memdelete(g_info);
		g_info = nullptr;
	}
	bg::physics::JoltRuntime::shutdown();
}

extern "C" {
GDExtensionBool GDE_EXPORT buildgame_library_init(GDExtensionInterfaceGetProcAddress get_proc_address,
		const GDExtensionClassLibraryPtr library, GDExtensionInitialization *initialization) {
	GDExtensionBinding::InitObject init_obj(get_proc_address, library, initialization);
	init_obj.register_initializer(initialize_buildgame);
	init_obj.register_terminator(uninitialize_buildgame);
	init_obj.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SCENE);
	return init_obj.init();
}
}
