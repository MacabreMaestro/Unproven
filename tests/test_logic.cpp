#include <doctest/doctest.h>

#include "core/logic/program.h"

#include <cmath>
#include <string>
#include <vector>

using unp::logic::Program;

namespace {
// Compiles (it must) and runs once with these inputs: the outputs.
std::vector<double> run(const std::string &code, const std::vector<double> &inputs = {}, const std::vector<std::string> &names = {}) {
	Program program;
	INFO(code);
	REQUIRE_MESSAGE(program.compile(code, names), program.error());
	Program::State state = program.new_state();
	REQUIRE(program.run(state, inputs.data(), int(inputs.size()), 0.02));
	return state.outputs;
}

// It must not compile: the line it says.
int error_line(const std::string &code) {
	Program program;
	INFO(code);
	CHECK_FALSE(program.compile(code, {}));
	CHECK_FALSE(program.error().empty());
	return program.error_line();
}
} // namespace

TEST_CASE("the preset program of a processor") {
	const std::string preset = "# The first input times 1.8\noutput(\"Output\", input(1) * 1.8)\n";
	CHECK(run(preset, { 50.0 })[0] == doctest::Approx(90.0));
	CHECK(run(preset)[0] == 0.0); // nothing linked
	Program program;
	REQUIRE(program.compile(preset, {}));
	CHECK(program.outputs() == std::vector<std::string>{ "Output" });
	CHECK(program.numbered_inputs() == std::vector<int>{ 1 });
}

TEST_CASE("a processor has room for as many outputs as inputs") {
	std::string code;
	for (int i = 1; i <= 17; i++) {
		code += "output(\"O" + std::to_string(i) + "\", " + std::to_string(i) + ")\n";
	}
	Program program;
	CHECK_FALSE(program.compile(code, {}, 16)); // the smallest: 16 inputs, 16 outputs
	CHECK(program.error_line() == 17);
	REQUIRE(program.compile(code, {}, 24));
	CHECK(program.outputs().size() == 17);
	CHECK(program.compile("output(\"A\", 1)\noutput(\"A\", 2)\n", {}, 1)); // one output set twice
	CHECK(program.compile(code, {})); // without a size: at most kMostOutputs
}

TEST_CASE("numbers, operators and their order") {
	CHECK(run("output(\"a\", 1 + 2 * 3)")[0] == 7.0);
	CHECK(run("output(\"a\", (1 + 2) * 3)")[0] == 9.0);
	CHECK(run("output(\"a\", -2 ^ 2)")[0] == -4.0);
	CHECK(run("output(\"a\", 2 ^ 3 ^ 2)")[0] == 512.0);
	CHECK(run("output(\"a\", 7 % 3)")[0] == 1.0);
	CHECK(run("output(\"a\", -1 % 360)")[0] == 359.0);
	CHECK(run("output(\"a\", 1 / 0)")[0] == 0.0); // never infinite
	CHECK(run("output(\"a\", 1.5e2)")[0] == 150.0);
	CHECK(run("output(\"a\", 3 > 2 and not (1 == 2) or false)")[0] == 1.0);
	CHECK(run("output(\"a\", 3 > 2 && !true)")[0] == 0.0);
	CHECK(run("output(\"a\", pi)")[0] == doctest::Approx(3.14159265));
}

TEST_CASE("variables, if and while") {
	CHECK(run("let x = 3\nx += 4\nx *= 2\noutput(\"a\", x)")[0] == 14.0);
	CHECK(run("let x = 5\nif x > 10 { x = 1 } else if x > 4 { x = 2 } else { x = 3 }\noutput(\"a\", x)")[0] == 2.0);
	CHECK(run("let x = 5\nif x > 10 { x = 1 } elif x > 6 { x = 2 }\noutput(\"a\", x)")[0] == 5.0);
	CHECK(run("let i = 0\nlet sum = 0\nwhile i < 10 { i += 1\n sum += i }\noutput(\"a\", sum)")[0] == 55.0);
	CHECK(run("let i = 0\nwhile true { i += 1\n if i >= 7 { break } }\noutput(\"a\", i)")[0] == 7.0);
}

TEST_CASE("kept variables and outputs last from one run to the next") {
	Program program;
	REQUIRE(program.compile("keep count = 10\ncount += 1\noutput(\"count\", count)\nif count > 12 { output(\"late\", 1) }", {}));
	Program::State state = program.new_state();
	for (int i = 0; i < 4; i++) {
		REQUIRE(program.run(state, nullptr, 0, 0.5));
	}
	CHECK(state.outputs[0] == 14.0);
	CHECK(state.outputs[1] == 1.0);
	CHECK(state.time == doctest::Approx(2.0));
}

TEST_CASE("inputs by name and by number") {
	const std::vector<std::string> names = { "Throttle", "Steering" };
	CHECK(run("output(\"a\", input(\"Steering\") - input(\"Throttle\"))", { 10.0, 25.0 }, names)[0] == 15.0);
	CHECK(run("output(\"a\", input(\"Nothing\"))", { 10.0 }, names)[0] == 0.0);
	CHECK(run("output(\"a\", input(2) + inputs())", { 10.0, 25.0 }, names)[0] == 27.0);
	CHECK(run("let n = 1\noutput(\"a\", input(n + 1))", { 10.0, 25.0 })[0] == 25.0);
	CHECK(run("output(\"a\", input(9))", { 10.0 })[0] == 0.0);
	Program program;
	REQUIRE(program.compile("let a = input(\"Throttle\")\nlet b = input(\"Throttle\") + input(\"Brake\")", names));
	CHECK(program.named_inputs() == std::vector<std::string>{ "Throttle", "Brake" });
}

TEST_CASE("functions") {
	CHECK(run("output(\"a\", clamp(250, 0, 180))")[0] == 180.0);
	CHECK(run("output(\"a\", max(1, 7, 3) - min(4, 2))")[0] == 5.0);
	CHECK(run("output(\"a\", sin(90) + cos(0))")[0] == doctest::Approx(2.0));
	CHECK(run("output(\"a\", atan2(1, 1))")[0] == doctest::Approx(45.0));
	CHECK(run("output(\"a\", sqrt(-4) + abs(-3) + sign(-8))")[0] == 2.0);
	CHECK(run("output(\"a\", lerp(0, 180, 0.5))")[0] == 90.0);
	CHECK(run("output(\"a\", round(2.5) + floor(-0.5) + ceil(0.2))")[0] == 3.0);
	CHECK(run("output(\"a\", dt())")[0] == doctest::Approx(0.02));
}

TEST_CASE("mistakes are found, with their line") {
	CHECK(error_line("let x = 1\nlet y = z") == 2);
	CHECK(error_line("let x = 1\n\nx = = 2") == 3);
	CHECK(error_line("let x = 1\nlet x = 2") == 2);
	CHECK(error_line("if 1 { output(\"a\", 1)") == 1);
	CHECK(error_line("output(a, 1)") == 1);
	CHECK(error_line("let x = foo(1)") == 1);
	CHECK(error_line("let x = clamp(1, 2)") == 1);
	CHECK(error_line("break") == 1);
	CHECK(error_line("let s = \"open") == 1);
	CHECK(error_line("let x = 1 $ 2") == 1);
	CHECK(error_line("let if = 2") == 1);
	CHECK(error_line("1 + 2") == 1);
	CHECK(error_line("let x = 1..2") == 1);
	Program program;
	CHECK_FALSE(program.compile(std::string(100, '(') + "1" + std::string(100, ')'), {})); // too deep, safely
	CHECK_FALSE(program.compile(std::string(Program::kMostSource + 1, ' '), {}));
	CHECK_FALSE(program.is_compiled());
}

TEST_CASE("a program that doesn't end is stopped") {
	Program program;
	REQUIRE(program.compile("let i = 0\noutput(\"before\", 5)\nwhile true { i += 1 }\noutput(\"after\", 1)", {}));
	Program::State state = program.new_state();
	CHECK_FALSE(program.run(state, nullptr, 0, 0.02));
	CHECK_FALSE(state.error.empty());
	CHECK(state.outputs[0] == 5.0);
	CHECK(state.outputs[1] == 0.0);
	CHECK_FALSE(program.run(state, nullptr, 0, 0.02)); // and every time, without harm
}

TEST_CASE("colours as one number") {
	CHECK(run("output(\"a\", rgb(255, 128, 0))")[0] == 255128000.0);
	CHECK(run("output(\"a\", choose(2 > 1, 5, 6))")[0] == 5.0);
	CHECK(run("output(\"a\", choose(0, 5, 6))")[0] == 6.0);
	CHECK(run("output(\"a\", rgb(300, -4, 7.6))")[0] == 255000008.0); // each kept to 0..255
	CHECK(run("output(\"a\", red(255128007))")[0] == 255.0);
	CHECK(run("output(\"a\", green(255128007))")[0] == 128.0);
	CHECK(run("output(\"a\", blue(255128007))")[0] == 7.0);
	CHECK(run("output(\"a\", blue(999))")[0] == 255.0); // more than 255 counts as 255
	CHECK(run("output(\"a\", red(-5))")[0] == 0.0);
}
