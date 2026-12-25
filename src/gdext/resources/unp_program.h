#pragma once
// A processor's program for GDScript (see core/logic/program.h): compiled once, run every frame.
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/packed_float64_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/packed_string_array.hpp>

#include "core/logic/program.h"

namespace unp::gdext {
using namespace godot;

class UnpProgram : public RefCounted {
	GDCLASS(UnpProgram, RefCounted)

public:
	// False if it can't be compiled (get_error(), get_error_line()). `inputs`: the names of the
	// processor's inputs, in order. `most_outputs`: how many outputs it has room for (as many as its
	// inputs; naming more is a mistake). What it kept from earlier runs starts again.
	bool compile(const String &source, const PackedStringArray &inputs, int most_outputs = unp::logic::Program::kMostOutputs);
	bool is_compiled() const { return m_program.is_compiled(); }
	String get_error() const;
	int get_error_line() const { return m_program.error_line(); }
	PackedStringArray get_outputs() const;
	PackedStringArray get_named_inputs() const;
	PackedInt32Array get_numbered_inputs() const;

	// One run; false if it stopped early (get_run_error()). The outputs: get_output_values().
	bool run(const PackedFloat64Array &inputs, double delta);
	PackedFloat64Array get_output_values() const;
	String get_run_error() const;
	void reset();

	// [{name, usage, does}] of every function, for the help of the code editor.
	static Array get_functions();

protected:
	static void _bind_methods();

private:
	unp::logic::Program m_program;
	unp::logic::Program::State m_state;
};

} // namespace unp::gdext
