#include "gdext/register_types.h"

#include "core/common/version.h"
#include "core/physics/jolt_runtime.h"
#include "gdext/nodes/unp_forest_view.h"
#include "gdext/nodes/unp_physics_world.h"
#include "gdext/nodes/unp_structure_view.h"
#include "gdext/nodes/unp_terrain_view.h"
#include "gdext/resources/unp_baked_vehicle.h"
#include "gdext/resources/unp_build.h"
#include "gdext/resources/unp_program.h"
#include "gdext/resources/unp_sounds.h"
#include "gdext/resources/unp_weather.h"
#include "gdext/resources/unp_world_map.h"
#include "gdext/resources/unp_world_surface.h"
#include "gdext/singletons/unp_info.h"

#include <gdextension_interface.h>
#include <godot_cpp/classes/engine.hpp>
#include <godot_cpp/core/defs.hpp>
#include <godot_cpp/core/memory.hpp>
#include <godot_cpp/godot.hpp>
#include <godot_cpp/variant/utility_functions.hpp>

using namespace godot;

namespace {
unp::gdext::UnpInfo *g_info = nullptr;

void unp_log(const char *message) {
	UtilityFunctions::print(String(message));
}
} // namespace

// Registration order: core runtime → classes → engine singletons. Unregister in reverse.
void initialize_unproven(ModuleInitializationLevel level) {
	if (level != MODULE_INITIALIZATION_LEVEL_SCENE) {
		return;
	}
	unp::physics::JoltRuntime::set_log_function(unp_log);
	unp::physics::JoltRuntime::init();

	// --- Classes (add new nodes/resources here) ---
	GDREGISTER_CLASS(unp::gdext::UnpInfo);
	GDREGISTER_CLASS(unp::gdext::UnpWeather);
	GDREGISTER_CLASS(unp::gdext::UnpPhysicsWorld);
	GDREGISTER_CLASS(unp::gdext::UnpWorldMap);
	GDREGISTER_CLASS(unp::gdext::UnpWorldSurface);
	GDREGISTER_CLASS(unp::gdext::UnpTerrainView);
	GDREGISTER_CLASS(unp::gdext::UnpForestView);
	GDREGISTER_CLASS(unp::gdext::UnpStructureView);
	GDREGISTER_CLASS(unp::gdext::UnpBakedVehicle);
	GDREGISTER_CLASS(unp::gdext::UnpBuild);
	GDREGISTER_CLASS(unp::gdext::UnpProgram);
	GDREGISTER_CLASS(unp::gdext::UnpSounds);

	// --- Engine singletons ---
	g_info = memnew(unp::gdext::UnpInfo);
	Engine::get_singleton()->register_singleton("UnpInfo", g_info);

	UtilityFunctions::print(String("[unproven] extension loaded: core ") + unp::version() +
			", Jolt " + String(unp::jolt_version().c_str()));
}

void uninitialize_unproven(ModuleInitializationLevel level) {
	if (level != MODULE_INITIALIZATION_LEVEL_SCENE) {
		return;
	}
	if (g_info) {
		Engine::get_singleton()->unregister_singleton("UnpInfo");
		memdelete(g_info);
		g_info = nullptr;
	}
	unp::physics::JoltRuntime::shutdown();
}

extern "C" {
GDExtensionBool GDE_EXPORT unproven_library_init(GDExtensionInterfaceGetProcAddress get_proc_address,
		const GDExtensionClassLibraryPtr library, GDExtensionInitialization *initialization) {
	GDExtensionBinding::InitObject init_obj(get_proc_address, library, initialization);
	init_obj.register_initializer(initialize_unproven);
	init_obj.register_terminator(uninitialize_unproven);
	init_obj.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SCENE);
	return init_obj.init();
}
}
