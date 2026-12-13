#include "gdext/register_types.h"

#include "core/physics/jolt_runtime.h"
#include "gdext/nodes/bg_physics_world.h"

#include <gdextension_interface.h>
#include <godot_cpp/core/defs.hpp>
#include <godot_cpp/godot.hpp>
#include <godot_cpp/variant/utility_functions.hpp>

using namespace godot;

static void bg_log(const char *message) {
	UtilityFunctions::print(String(message));
}

void initialize_buildgame(ModuleInitializationLevel level) {
	if (level != MODULE_INITIALIZATION_LEVEL_SCENE) {
		return;
	}
	bg::physics::JoltRuntime::set_log_function(bg_log);
	bg::physics::JoltRuntime::init();

	GDREGISTER_CLASS(bg::gdext::BGPhysicsWorld);
	// Later: BGStructure, BGWorldChunk, BGBuildTool, BGPartDefinition...

	UtilityFunctions::print("[buildgame] extension loaded");
}

void uninitialize_buildgame(ModuleInitializationLevel level) {
	if (level != MODULE_INITIALIZATION_LEVEL_SCENE) {
		return;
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
