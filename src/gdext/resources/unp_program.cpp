#include "gdext/resources/unp_program.h"

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/dictionary.hpp>

#include <string>
#include <vector>

namespace unp::gdext {

void UnpProgram::_bind_methods() {
	ClassDB::bind_method(D_METHOD("compile", "source", "inputs", "most_outputs"), &UnpProgram::compile, DEFVAL(unp::logic::Program::kMostOutputs));
	ClassDB::bind_method(D_METHOD("is_compiled"), &UnpProgram::is_compiled);
	ClassDB::bind_method(D_METHOD("get_error"), &UnpProgram::get_error);
	ClassDB::bind_method(D_METHOD("get_error_line"), &UnpProgram::get_error_line);
	ClassDB::bind_method(D_METHOD("get_outputs"), &UnpProgram::get_outputs);
	ClassDB::bind_method(D_METHOD("get_named_inputs"), &UnpProgram::get_named_inputs);
	ClassDB::bind_method(D_METHOD("get_numbered_inputs"), &UnpProgram::get_numbered_inputs);
	ClassDB::bind_method(D_METHOD("run", "inputs", "delta"), &UnpProgram::run);
	ClassDB::bind_method(D_METHOD("get_output_values"), &UnpProgram::get_output_values);
	ClassDB::bind_method(D_METHOD("get_run_error"), &UnpProgram::get_run_error);
	ClassDB::bind_method(D_METHOD("reset"), &UnpProgram::reset);
	ClassDB::bind_static_method("UnpProgram", D_METHOD("get_functions"), &UnpProgram::get_functions);
}

bool UnpProgram::compile(const String &source, const PackedStringArray &inputs, int most_outputs) {
	std::vector<std::string> names;
	for (int64_t i = 0; i < inputs.size(); i++) {
		names.emplace_back(inputs[i].utf8().get_data());
	}
	const bool ok = m_program.compile(std::string(source.utf8().get_data()), names, most_outputs);
	m_state = m_program.new_state();
	return ok;
}

String UnpProgram::get_error() const { return String::utf8(m_program.error().c_str()); }

PackedStringArray UnpProgram::get_outputs() const {
	PackedStringArray out;
	for (const std::string &name : m_program.outputs()) {
		out.push_back(String::utf8(name.c_str()));
	}
	return out;
}

PackedStringArray UnpProgram::get_named_inputs() const {
	PackedStringArray out;
	for (const std::string &name : m_program.named_inputs()) {
		out.push_back(String::utf8(name.c_str()));
	}
	return out;
}

PackedInt32Array UnpProgram::get_numbered_inputs() const {
	PackedInt32Array out;
	for (const int number : m_program.numbered_inputs()) {
		out.push_back(number);
	}
	return out;
}

bool UnpProgram::run(const PackedFloat64Array &inputs, double delta) {
	return m_program.run(m_state, inputs.ptr(), int(inputs.size()), delta);
}

PackedFloat64Array UnpProgram::get_output_values() const {
	PackedFloat64Array out;
	out.resize(int64_t(m_state.outputs.size()));
	for (std::size_t i = 0; i < m_state.outputs.size(); i++) {
		out.set(int64_t(i), m_state.outputs[i]);
	}
	return out;
}

String UnpProgram::get_run_error() const { return String::utf8(m_state.error.c_str()); }

void UnpProgram::reset() { m_state = m_program.new_state(); }

Array UnpProgram::get_functions() {
	Array out;
	for (const unp::logic::FunctionInfo &info : unp::logic::functions()) {
		Dictionary one;
		one["name"] = String(info.name);
		one["usage"] = String(info.usage);
		one["does"] = String(info.does);
		one["least"] = info.least;
		one["most"] = info.most;
		out.push_back(one);
	}
	return out;
}

} // namespace unp::gdext
