# 0001: Run our own Jolt world inside the GDExtension

**Status:** accepted (2026-12-13)

**Context:** Godot 4.4+ ships Jolt as its built-in 3D physics engine. From C++, though, it's only reachable through the generic `PhysicsServer3D` API. A structural building game needs direct control: constraints, breakable joints, contact/step listeners, substeps, multithreaded jobs and optional double precision.

**Decision:** Link `jrouwe/JoltPhysics` (pinned submodule) into `unp_core` and run our own `JPH::PhysicsSystem`. Godot's built-in Jolt stays selected as the engine for incidental Godot-side physics such as UI picking and simple triggers.

**Consequences:** We sync transforms to rendering ourselves. Bodies in Godot's physics world and in ours don't interact, so player, vehicles and projectiles must live in our world (`JPH::CharacterVirtual` for the player).
