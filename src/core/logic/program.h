#pragma once
#include <cstdint>
#include <string>
#include <vector>

// The language of processors (the processor part of vehicles): a little program that turns the
// numbers coming in (from knobs, dials, joints, other processors) into numbers going out, run once
// a frame. It is compiled once, when a vehicle is spawned or the code changes, to a short list of
// steps that run fast and can't run away: every run has a budget of steps, the stack and the
// variables are counted at compile time, and nothing reaches outside the program.
//
//   # Comments start with # or //.
//   let speed = input("Throttle") * 1.8    # a variable, worked out again on every run
//   keep total = 0                          # kept from one run to the next; 0 at the first
//   total += speed * dt()
//   if speed > 50 { output("Output", 180) } else if speed < 0 { output("Output", 0) } else { output("Output", speed) }
//   while total > 360 { total -= 360 }
//
// All values are numbers (double); true is 1 and false 0, and any number but 0 counts as true.
// input("Name") takes the input of that name (the name of what is linked to it), input(1) the first;
// an input that isn't there gives 0. output("Name", value) sets an output; outputs keep their value
// until set again. The names of the outputs are those used in output(), in the order first used.
namespace unp::logic {

struct Step {
	std::uint8_t op = 0;
	std::int32_t a = 0;
	std::int32_t b = 0;
};

class Program {
public:
	static constexpr std::size_t kMostSource = 20000; // characters
	static constexpr int kMostVariables = 256;
	static constexpr int kMostInputs = 64;
	static constexpr int kMostOutputs = 32;
	static constexpr int kMostSteps = 20000; // run each time, against loops that don't end
	static constexpr int kMostDepth = 64;    // brackets and blocks inside each other

	// False if it can't be compiled: then error() says why, error_line() where (from 1). The names
	// of the inputs: what input("Name") finds; an unknown name gives 0. `most_outputs`: how many
	// outputs the processor has room for (at most kMostOutputs); naming more is a mistake.
	bool compile(const std::string &source, const std::vector<std::string> &input_names, int most_outputs = kMostOutputs);

	bool is_compiled() const { return m_compiled; }
	const std::string &error() const { return m_error; }
	int error_line() const { return m_error_line; }
	// The outputs, in the order first used.
	const std::vector<std::string> &outputs() const { return m_outputs; }
	// The names given to input() as text, and the numbers of the inputs taken by number (from 1).
	const std::vector<std::string> &named_inputs() const { return m_named_inputs; }
	const std::vector<int> &numbered_inputs() const { return m_numbered_inputs; }
	int variable_count() const { return int(m_variable_names.size()); }
	std::size_t step_count() const { return m_steps.size(); }

	// What a program keeps between runs.
	struct State {
		std::vector<double> variables;
		std::vector<std::uint8_t> kept;
		std::vector<double> outputs;
		std::vector<double> stack;
		double time = 0.0;
		std::string error; // of the last run, "" if it ran to the end
	};
	State new_state() const;
	// One run: `inputs` as many as there are names (fewer: the rest are 0), `dt` seconds since the
	// last. False, with state.error set, if it stopped early (too many steps); the outputs set
	// until then stay.
	bool run(State &state, const double *inputs, int input_count, double dt) const;

private:
	bool m_compiled = false;
	int m_most_outputs = kMostOutputs;
	std::string m_error;
	int m_error_line = 0;
	std::vector<Step> m_steps;
	std::vector<double> m_constants;
	std::vector<std::string> m_variable_names;
	std::vector<std::string> m_outputs;
	std::vector<std::string> m_named_inputs;
	std::vector<int> m_numbered_inputs;
	int m_stack_size = 0;

	friend class Compiler;
};

// The functions code can call, for the help of the code editor: name, arguments, what it does.
struct FunctionInfo {
	const char *name;
	int least;
	int most;
	const char *usage;
	const char *does;
};
const std::vector<FunctionInfo> &functions();

} // namespace unp::logic
