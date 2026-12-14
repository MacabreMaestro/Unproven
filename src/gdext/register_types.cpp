#include "gdext/register_types.h"

#include "core/common/version.h"
#include "core/physics/jolt_runtime.h"
#include "gdext/nodes/sw_physics_world.h"
#include "gdext/resources/sw_terrain.h"
#include "gdext/resources/sw_world_map.h"
#include "gdext/singletons/sw_info.h"

#include <gdextension_interface.h>
#include <godot_cpp/classes/engine.hpp>
#include <godot_cpp/core/defs.hpp>
#include <godot_cpp/core/memory.hpp>
#include <godot_cpp/godot.hpp>
#include <godot_cpp/variant/utility_functions.hpp>

using namespace godot;

namespace {
sw::gdext::SWInfo *g_info = nullptr;

void sw_log(const char *message) {
	UtilityFunctions::print(String(message));
}
} // namespace

// Registration order: core runtime → classes → engine singletons. Unregister in reverse.
void initialize_stormwright(ModuleInitializationLevel level) {
	if (level != MODULE_INITIALIZATION_LEVEL_SCENE) {
		return;
	}
	sw::physics::JoltRuntime::set_log_function(sw_log);
	sw::physics::JoltRuntime::init();

	// --- Classes (add new nodes/resources here) ---
	GDREGISTER_CLASS(sw::gdext::SWInfo);
	GDREGISTER_CLASS(sw::gdext::SWPhysicsWorld);
	GDREGISTER_CLASS(sw::gdext::SWWorldMap);
	GDREGISTER_CLASS(sw::gdext::SWTerrain);
	// Later: SWStructure, SWWorldChunk, SWWorldStreamer, SWPartDefinition...

	// --- Engine singletons ---
	g_info = memnew(sw::gdext::SWInfo);
	Engine::get_singleton()->register_singleton("SWInfo", g_info);

	UtilityFunctions::print(String("[stormwright] extension loaded: core ") + sw::version() +
			", Jolt " + String(sw::jolt_version().c_str()));
}

void uninitialize_stormwright(ModuleInitializationLevel level) {
	if (level != MODULE_INITIALIZATION_LEVEL_SCENE) {
		return;
	}
	if (g_info) {
		Engine::get_singleton()->unregister_singleton("SWInfo");
		memdelete(g_info);
		g_info = nullptr;
	}
	sw::physics::JoltRuntime::shutdown();
}

extern "C" {
GDExtensionBool GDE_EXPORT stormwright_library_init(GDExtensionInterfaceGetProcAddress get_proc_address,
		const GDExtensionClassLibraryPtr library, GDExtensionInitialization *initialization) {
	GDExtensionBinding::InitObject init_obj(get_proc_address, library, initialization);
	init_obj.register_initializer(initialize_stormwright);
	init_obj.register_terminator(uninitialize_stormwright);
	init_obj.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SCENE);
	return init_obj.init();
}
}
