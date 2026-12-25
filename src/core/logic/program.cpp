#include "core/logic/program.h"

#include <algorithm>
#include <cctype>
#include <cmath>
#include <cstdlib>
#include <unordered_map>

namespace unp::logic {

namespace {

enum Op : std::uint8_t {
	kPush,       // a: constant
	kLoad,       // a: variable
	kStore,      // a: variable (pops)
	kInput,      // a: input (-1: none, 0)
	kInputAt,    // pops a number (from 1)
	kOutput,     // a: output (pops)
	kAdd,
	kSubtract,
	kMultiply,
	kDivide,
	kModulo,
	kPower,
	kNegate,
	kNot,
	kEqual,
	kNotEqual,
	kLess,
	kLessOrEqual,
	kGreater,
	kGreaterOrEqual,
	kAnd,
	kOr,
	kJump,       // a: step
	kJumpIfZero, // a: step (pops)
	kKeep,       // a: variable, b: step: on with b if it was set before, else marks it set
	kCall,       // a: function, b: arguments
};

enum Function : int {
	kAbs,
	kMin,
	kMax,
	kClamp,
	kLerp,
	kSin,
	kCos,
	kTan,
	kAsin,
	kAcos,
	kAtan,
	kAtan2,
	kSqrt,
	kPow,
	kExp,
	kLog,
	kFloor,
	kCeil,
	kRound,
	kSign,
	kDeg,
	kRad,
	kTime,
	kDt,
	kInputs,
	kRgb,
	kRed,
	kGreen,
	kBlue,
	kChoose,
};

const std::vector<FunctionInfo> kFunctions = {
	{ "abs", 1, 1, "abs(x)", "The size of x, without its sign." },
	{ "min", 2, 8, "min(a, b, ...)", "The smallest of the numbers." },
	{ "max", 2, 8, "max(a, b, ...)", "The largest of the numbers." },
	{ "clamp", 3, 3, "clamp(x, low, high)", "x, but at least low and at most high." },
	{ "lerp", 3, 3, "lerp(a, b, t)", "From a (t = 0) to b (t = 1)." },
	{ "sin", 1, 1, "sin(degrees)", "Sine of an angle in degrees." },
	{ "cos", 1, 1, "cos(degrees)", "Cosine of an angle in degrees." },
	{ "tan", 1, 1, "tan(degrees)", "Tangent of an angle in degrees." },
	{ "asin", 1, 1, "asin(x)", "The angle in degrees whose sine is x." },
	{ "acos", 1, 1, "acos(x)", "The angle in degrees whose cosine is x." },
	{ "atan", 1, 1, "atan(x)", "The angle in degrees whose tangent is x." },
	{ "atan2", 2, 2, "atan2(y, x)", "The angle in degrees of the point (x, y), -180 to 180." },
	{ "sqrt", 1, 1, "sqrt(x)", "Square root (0 for numbers below 0)." },
	{ "pow", 2, 2, "pow(x, y)", "x to the power of y, the same as x ^ y." },
	{ "exp", 1, 1, "exp(x)", "e to the power of x." },
	{ "log", 1, 1, "log(x)", "Natural logarithm (0 for 0 and below)." },
	{ "floor", 1, 1, "floor(x)", "x rounded down." },
	{ "ceil", 1, 1, "ceil(x)", "x rounded up." },
	{ "round", 1, 1, "round(x)", "x rounded to the nearest whole number." },
	{ "sign", 1, 1, "sign(x)", "-1, 0 or 1." },
	{ "deg", 1, 1, "deg(radians)", "Radians to degrees." },
	{ "rad", 1, 1, "rad(degrees)", "Degrees to radians." },
	{ "time", 0, 0, "time()", "Seconds since the vehicle was spawned." },
	{ "dt", 0, 0, "dt()", "Seconds since the last run (one frame)." },
	{ "inputs", 0, 0, "inputs()", "How many inputs the processor has." },
	{ "rgb", 3, 3, "rgb(red, green, blue)", "A colour for lights and backlights: each 0 to 255, as one number RRRGGGBBB." },
	{ "red", 1, 1, "red(colour)", "The red of a colour RRRGGGBBB, 0 to 255." },
	{ "green", 1, 1, "green(colour)", "The green of a colour RRRGGGBBB, 0 to 255." },
	{ "blue", 1, 1, "blue(colour)", "The blue of a colour RRRGGGBBB, 0 to 255." },
	{ "choose", 3, 3, "choose(condition, a, b)", "a while condition is true (not 0), else b." },
};

constexpr double kDegree = 3.14159265358979323846 / 180.0;

double finite(double value) { return std::isfinite(value) ? value : 0.0; }

// One part (0 to 255) of a colour RRRGGGBBB: `place` 1e6 for red, 1e3 for green, 1 for blue.
double colour_part(double colour, double place) {
	const double whole = std::clamp(std::round(finite(colour)), 0.0, 999999999.0);
	return std::min(std::fmod(std::floor(whole / place), 1000.0), 255.0);
}

struct Token {
	enum Kind { kEnd, kNumber, kName, kText, kSymbol } kind = kEnd;
	std::string text;
	double number = 0.0;
	int line = 1;
};

} // namespace

const std::vector<FunctionInfo> &functions() { return kFunctions; }

class Compiler {
public:
	Compiler(Program &program, const std::vector<std::string> &input_names) : m_program(program), m_inputs(input_names) {}

	bool compile(const std::string &source) {
		if (source.size() > Program::kMostSource) {
			return fail("The code is too long (at most " + std::to_string(Program::kMostSource) + " characters).", 1);
		}
		if (!read_tokens(source)) {
			return false;
		}
		while (peek().kind != Token::kEnd) {
			if (!statement()) {
				return false;
			}
		}
		return true;
	}

private:
	Program &m_program;
	const std::vector<std::string> &m_inputs;
	std::vector<Token> m_tokens;
	std::size_t m_at = 0;
	int m_depth = 0;
	int m_stack = 0;
	std::unordered_map<std::string, int> m_variables;
	std::vector<std::vector<std::size_t>> m_breaks; // per loop: jumps to its end

	bool fail(const std::string &why, int line) {
		if (m_program.m_error.empty()) {
			m_program.m_error = why;
			m_program.m_error_line = line;
		}
		return false;
	}
	bool fail_here(const std::string &why) { return fail(why, peek().line); }

	// ---------------------------------------------------------------- reading
	bool read_tokens(const std::string &s) {
		int line = 1;
		std::size_t i = 0;
		while (i < s.size()) {
			const char c = s[i];
			if (c == '\n') {
				line++;
				i++;
			} else if (std::isspace(static_cast<unsigned char>(c))) {
				i++;
			} else if (c == '#' || (c == '/' && i + 1 < s.size() && s[i + 1] == '/')) {
				while (i < s.size() && s[i] != '\n') {
					i++;
				}
			} else if (std::isdigit(static_cast<unsigned char>(c)) || (c == '.' && i + 1 < s.size() && std::isdigit(static_cast<unsigned char>(s[i + 1])))) {
				std::size_t end = i;
				while (end < s.size() && (std::isdigit(static_cast<unsigned char>(s[end])) || s[end] == '.')) {
					end++;
				}
				if (end < s.size() && (s[end] == 'e' || s[end] == 'E')) {
					std::size_t more = end + 1;
					if (more < s.size() && (s[more] == '+' || s[more] == '-')) {
						more++;
					}
					if (more < s.size() && std::isdigit(static_cast<unsigned char>(s[more]))) {
						end = more;
						while (end < s.size() && std::isdigit(static_cast<unsigned char>(s[end]))) {
							end++;
						}
					}
				}
				const std::string text = s.substr(i, end - i);
				if (std::count(text.begin(), text.end(), '.') > 1) {
					return fail("\"" + text + "\" isn't a number.", line);
				}
				Token token{ Token::kNumber, text, std::strtod(text.c_str(), nullptr), line };
				token.number = finite(token.number);
				m_tokens.push_back(token);
				i = end;
			} else if (std::isalpha(static_cast<unsigned char>(c)) || c == '_') {
				std::size_t end = i;
				while (end < s.size() && (std::isalnum(static_cast<unsigned char>(s[end])) || s[end] == '_')) {
					end++;
				}
				m_tokens.push_back({ Token::kName, s.substr(i, end - i), 0.0, line });
				i = end;
			} else if (c == '"') {
				std::string text;
				std::size_t end = i + 1;
				while (end < s.size() && s[end] != '"' && s[end] != '\n') {
					if (s[end] == '\\' && end + 1 < s.size() && (s[end + 1] == '"' || s[end + 1] == '\\')) {
						end++;
					}
					text += s[end];
					end++;
				}
				if (end >= s.size() || s[end] != '"') {
					return fail("A text is missing its closing \".", line);
				}
				m_tokens.push_back({ Token::kText, text, 0.0, line });
				i = end + 1;
			} else {
				static const char *kPairs[] = { "==", "!=", "<=", ">=", "&&", "||", "+=", "-=", "*=", "/=" };
				std::string symbol(1, c);
				if (i + 1 < s.size()) {
					const std::string two = s.substr(i, 2);
					for (const char *pair : kPairs) {
						if (two == pair) {
							symbol = two;
						}
					}
				}
				if (symbol.size() == 1 && std::string("+-*/%^(){},=<>!;").find(c) == std::string::npos) {
					return fail(std::string("\"") + c + "\" can't be used here.", line);
				}
				m_tokens.push_back({ Token::kSymbol, symbol, 0.0, line });
				i += symbol.size();
			}
		}
		m_tokens.push_back({ Token::kEnd, "", 0.0, line });
		return true;
	}

	const Token &peek(std::size_t ahead = 0) const { return m_tokens[std::min(m_at + ahead, m_tokens.size() - 1)]; }
	const Token &next() {
		const Token &token = peek();
		if (m_at < m_tokens.size() - 1) {
			m_at++;
		}
		return token;
	}
	bool is(const char *symbol, std::size_t ahead = 0) const {
		const Token &token = peek(ahead);
		return (token.kind == Token::kSymbol || token.kind == Token::kName) && token.text == symbol;
	}
	bool take(const char *symbol) {
		if (is(symbol)) {
			next();
			return true;
		}
		return false;
	}
	bool expect(const char *symbol) {
		if (take(symbol)) {
			return true;
		}
		const Token &token = peek();
		return fail_here(std::string("Expected \"") + symbol + "\"" + (token.kind == Token::kEnd ? " before the end." : ", not \"" + token.text + "\"."));
	}

	static bool is_word(const std::string &name) {
		static const char *kWords[] = { "let", "keep", "if", "else", "elif", "while", "break", "and", "or", "not", "true", "false", "pi", "output", "input" };
		for (const char *word : kWords) {
			if (name == word) {
				return true;
			}
		}
		return false;
	}

	// ---------------------------------------------------------------- writing
	void emit(Op op, int a = 0, int b = 0, int stack_change = 0) {
		m_program.m_steps.push_back({ op, a, b });
		m_stack += stack_change;
		m_program.m_stack_size = std::max(m_program.m_stack_size, m_stack);
	}
	std::size_t here() const { return m_program.m_steps.size(); }
	void land(std::size_t jump) { m_program.m_steps[jump].a = int(here()); }
	int constant(double value) {
		auto &constants = m_program.m_constants;
		for (std::size_t i = 0; i < constants.size(); i++) {
			if (constants[i] == value) {
				return int(i);
			}
		}
		constants.push_back(value);
		return int(constants.size() - 1);
	}

	// ---------------------------------------------------------------- statements
	bool block() {
		if (!expect("{")) {
			return false;
		}
		if (++m_depth > Program::kMostDepth) {
			return fail_here("Too many blocks inside each other.");
		}
		while (!is("}")) {
			if (peek().kind == Token::kEnd) {
				return fail_here("A block is missing its closing }.");
			}
			if (!statement()) {
				return false;
			}
		}
		next();
		m_depth--;
		return true;
	}

	bool new_variable(const Token &name, int &slot) {
		if (name.kind != Token::kName || is_word(name.text)) {
			return fail("Expected a name for the variable" + (name.text.empty() ? std::string(".") : ", not \"" + name.text + "\"."), name.line);
		}
		if (m_variables.count(name.text) != 0) {
			return fail("\"" + name.text + "\" is already there; to change it, leave out let or keep.", name.line);
		}
		if (int(m_program.m_variable_names.size()) >= Program::kMostVariables) {
			return fail("Too many variables (at most " + std::to_string(Program::kMostVariables) + ").", name.line);
		}
		slot = int(m_program.m_variable_names.size());
		m_variables[name.text] = slot;
		m_program.m_variable_names.push_back(name.text);
		return true;
	}

	bool statement() {
		take(";");
		if (peek().kind == Token::kEnd || is("}")) {
			return true;
		}
		const Token &first = peek();
		if (take("let")) {
			const Token name = next();
			int slot = 0;
			if (!expect("=") || !expression() || !new_variable(name, slot)) {
				return false;
			}
			emit(kStore, slot, 0, -1);
		} else if (take("keep")) {
			const Token name = next();
			int slot = 0;
			if (!new_variable(name, slot) || !expect("=")) {
				return false;
			}
			const std::size_t keep = here();
			emit(kKeep, slot);
			if (!expression()) {
				return false;
			}
			emit(kStore, slot, 0, -1);
			m_program.m_steps[keep].b = int(here());
		} else if (take("if")) {
			std::vector<std::size_t> to_end;
			while (true) {
				if (!expression()) {
					return false;
				}
				const std::size_t skip = here();
				emit(kJumpIfZero, 0, 0, -1);
				if (!block()) {
					return false;
				}
				if (is("else") || is("elif")) {
					to_end.push_back(here());
					emit(kJump);
				}
				land(skip);
				if (take("elif")) {
					continue;
				}
				if (is("else") && is("if", 1)) {
					next();
					next();
					continue;
				}
				if (take("else")) {
					if (!block()) {
						return false;
					}
				}
				break;
			}
			for (const std::size_t jump : to_end) {
				land(jump);
			}
		} else if (take("while")) {
			const std::size_t top = here();
			if (!expression()) {
				return false;
			}
			const std::size_t out = here();
			emit(kJumpIfZero, 0, 0, -1);
			m_breaks.emplace_back();
			if (!block()) {
				return false;
			}
			emit(kJump, int(top));
			land(out);
			for (const std::size_t jump : m_breaks.back()) {
				land(jump);
			}
			m_breaks.pop_back();
		} else if (take("break")) {
			if (m_breaks.empty()) {
				return fail("break is only for leaving a while loop.", first.line);
			}
			m_breaks.back().push_back(here());
			emit(kJump);
		} else if (take("output")) {
			if (!expect("(")) {
				return false;
			}
			const Token name = next();
			if (name.kind != Token::kText || name.text.empty()) {
				return fail("output() needs the name of the output in quotes first, like output(\"Output\", 1).", name.line);
			}
			if (!expect(",") || !expression() || !expect(")")) {
				return false;
			}
			auto &outputs = m_program.m_outputs;
			auto found = std::find(outputs.begin(), outputs.end(), name.text);
			if (found == outputs.end()) {
				if (int(outputs.size()) >= m_program.m_most_outputs) {
					return fail("Too many outputs: this processor has room for " + std::to_string(m_program.m_most_outputs) +
						" (as many as its inputs). A larger processor has room for more.", name.line);
				}
				outputs.push_back(name.text);
				found = outputs.end() - 1;
			}
			emit(kOutput, int(found - outputs.begin()), 0, -1);
		} else if (first.kind == Token::kName && !is_word(first.text)) {
			const Token name = next();
			const auto found = m_variables.find(name.text);
			if (found == m_variables.end()) {
				if (is("(")) {
					return fail("A function on its own does nothing: use its value, like let x = " + name.text + "(...).", name.line);
				}
				return fail("\"" + name.text + "\" isn't known: begin it with let or keep.", name.line);
			}
			Op change = kAdd;
			bool by = false;
			for (const auto &[symbol, op] : { std::pair{ "+=", kAdd }, std::pair{ "-=", kSubtract }, std::pair{ "*=", kMultiply }, std::pair{ "/=", kDivide } }) {
				if (take(symbol)) {
					change = op;
					by = true;
				}
			}
			if (by) {
				emit(kLoad, found->second, 0, 1);
				if (!expression()) {
					return false;
				}
				emit(change, 0, 0, -1);
			} else if (!expect("=") || !expression()) {
				return false;
			}
			emit(kStore, found->second, 0, -1);
		} else {
			return fail("\"" + first.text + "\" can't begin a line" + (first.kind == Token::kEnd ? "." : ": expected let, keep, if, while, output or a variable."), first.line);
		}
		return true;
	}

	// ---------------------------------------------------------------- expressions
	bool deeper() {
		if (++m_depth > Program::kMostDepth) {
			return fail_here("Too many brackets inside each other.");
		}
		return true;
	}

	bool expression() {
		if (!deeper() || !conjunction()) {
			return false;
		}
		while (take("or") || take("||")) {
			if (!conjunction()) {
				return false;
			}
			emit(kOr, 0, 0, -1);
		}
		m_depth--;
		return true;
	}

	bool conjunction() {
		if (!negation()) {
			return false;
		}
		while (take("and") || take("&&")) {
			if (!negation()) {
				return false;
			}
			emit(kAnd, 0, 0, -1);
		}
		return true;
	}

	bool negation() {
		if (take("not") || take("!")) {
			if (!deeper() || !negation()) {
				return false;
			}
			m_depth--;
			emit(kNot);
			return true;
		}
		return comparison();
	}

	bool comparison() {
		if (!sum()) {
			return false;
		}
		for (const auto &[symbol, op] : { std::pair{ "==", kEqual }, std::pair{ "!=", kNotEqual }, std::pair{ "<=", kLessOrEqual }, std::pair{ ">=", kGreaterOrEqual },
					 std::pair{ "<", kLess }, std::pair{ ">", kGreater } }) {
			if (take(symbol)) {
				if (!sum()) {
					return false;
				}
				emit(op, 0, 0, -1);
				return true;
			}
		}
		return true;
	}

	bool sum() {
		if (!product()) {
			return false;
		}
		while (is("+") || is("-")) {
			const Op op = next().text == "+" ? kAdd : kSubtract;
			if (!product()) {
				return false;
			}
			emit(op, 0, 0, -1);
		}
		return true;
	}

	bool product() {
		if (!unary()) {
			return false;
		}
		while (is("*") || is("/") || is("%")) {
			const std::string symbol = next().text;
			if (!unary()) {
				return false;
			}
			emit(symbol == "*" ? kMultiply : symbol == "/" ? kDivide : kModulo, 0, 0, -1);
		}
		return true;
	}

	bool unary() {
		if (take("-")) {
			if (!deeper() || !unary()) {
				return false;
			}
			m_depth--;
			emit(kNegate);
			return true;
		}
		if (!atom()) {
			return false;
		}
		if (take("^")) {
			if (!deeper() || !unary()) {
				return false;
			}
			m_depth--;
			emit(kPower, 0, 0, -1);
		}
		return true;
	}

	bool atom() {
		const Token token = next();
		if (token.kind == Token::kNumber) {
			emit(kPush, constant(token.number), 0, 1);
			return true;
		}
		if (token.kind == Token::kSymbol && token.text == "(") {
			return expression() && expect(")");
		}
		if (token.kind != Token::kName) {
			return fail(token.kind == Token::kEnd ? "Something is missing at the end." : "Expected a number or a name, not \"" + token.text + "\".", token.line);
		}
		if (token.text == "true" || token.text == "false" || token.text == "pi") {
			emit(kPush, constant(token.text == "true" ? 1.0 : token.text == "false" ? 0.0 : 3.14159265358979323846), 0, 1);
			return true;
		}
		if (token.text == "input") {
			if (!expect("(")) {
				return false;
			}
			const Token &what = peek();
			if (what.kind == Token::kText) {
				const std::string name = next().text;
				const auto found = std::find(m_inputs.begin(), m_inputs.end(), name);
				emit(kInput, found == m_inputs.end() ? -1 : int(found - m_inputs.begin()), 0, 1);
				if (std::find(m_program.m_named_inputs.begin(), m_program.m_named_inputs.end(), name) == m_program.m_named_inputs.end()) {
					m_program.m_named_inputs.push_back(name);
				}
			} else if (what.kind == Token::kNumber && is(")", 1)) {
				const int number = int(next().number);
				if (number < 1 || number > Program::kMostInputs) {
					return fail("Inputs are numbered from 1 to " + std::to_string(Program::kMostInputs) + ".", what.line);
				}
				emit(kInput, number - 1, 0, 1);
				if (std::find(m_program.m_numbered_inputs.begin(), m_program.m_numbered_inputs.end(), number) == m_program.m_numbered_inputs.end()) {
					m_program.m_numbered_inputs.push_back(number);
				}
			} else {
				if (!expression()) {
					return false;
				}
				emit(kInputAt);
			}
			return expect(")");
		}
		if (is_word(token.text)) {
			return fail("\"" + token.text + "\" can't be used as a value.", token.line);
		}
		if (take("(")) {
			int function = -1;
			for (std::size_t i = 0; i < kFunctions.size(); i++) {
				if (token.text == kFunctions[i].name) {
					function = int(i);
				}
			}
			if (function < 0) {
				return fail("There is no function \"" + token.text + "\".", token.line);
			}
			int count = 0;
			if (!is(")")) {
				do {
					if (!expression()) {
						return false;
					}
					count++;
				} while (take(","));
			}
			if (!expect(")")) {
				return false;
			}
			const FunctionInfo &info = kFunctions[std::size_t(function)];
			if (count < info.least || count > info.most) {
				return fail(std::string(info.name) + "() takes " +
								(info.least == info.most ? std::to_string(info.least) : std::to_string(info.least) + " to " + std::to_string(info.most)) +
								(info.most == 1 ? " number" : " numbers") + ": " + info.usage,
						token.line);
			}
			emit(kCall, function, count, 1 - count);
			return true;
		}
		const auto found = m_variables.find(token.text);
		if (found == m_variables.end()) {
			return fail("\"" + token.text + "\" isn't known: begin it with let or keep.", token.line);
		}
		emit(kLoad, found->second, 0, 1);
		return true;
	}
};

bool Program::compile(const std::string &source, const std::vector<std::string> &input_names, int most_outputs) {
	*this = Program();
	m_most_outputs = std::clamp(most_outputs, 1, kMostOutputs);
	Compiler compiler(*this, input_names);
	m_compiled = compiler.compile(source);
	if (!m_compiled) {
		const std::string error = m_error;
		const int line = m_error_line;
		*this = Program();
		m_error = error;
		m_error_line = line;
	}
	return m_compiled;
}

Program::State Program::new_state() const {
	State state;
	state.variables.assign(m_variable_names.size(), 0.0);
	state.kept.assign(m_variable_names.size(), 0);
	state.outputs.assign(m_outputs.size(), 0.0);
	state.stack.assign(std::size_t(m_stack_size) + 1, 0.0);
	return state;
}

bool Program::run(State &state, const double *inputs, int input_count, double dt) const {
	if (!m_compiled) {
		state.error = "The code isn't compiled.";
		return false;
	}
	if (state.variables.size() != m_variable_names.size() || state.outputs.size() != m_outputs.size() || state.stack.size() < std::size_t(m_stack_size) + 1) {
		state = new_state();
	}
	dt = finite(dt);
	state.time += dt;
	state.error.clear();
	double *stack = state.stack.data();
	int top = 0; // values on the stack
	auto input = [&](int index) { return index >= 0 && index < input_count && inputs != nullptr ? finite(inputs[index]) : 0.0; };
	const std::size_t end = m_steps.size();
	int budget = kMostSteps;
	for (std::size_t at = 0; at < end;) {
		if (--budget < 0) {
			state.error = "It took too many steps (a while loop that doesn't end?), so it stopped there.";
			return false;
		}
		const Step &step = m_steps[at++];
		switch (step.op) {
			case kPush:
				stack[top++] = m_constants[std::size_t(step.a)];
				break;
			case kLoad:
				stack[top++] = state.variables[std::size_t(step.a)];
				break;
			case kStore:
				state.variables[std::size_t(step.a)] = stack[--top];
				break;
			case kInput:
				stack[top++] = input(step.a);
				break;
			case kInputAt:
				stack[top - 1] = input(int(std::floor(stack[top - 1])) - 1);
				break;
			case kOutput:
				state.outputs[std::size_t(step.a)] = stack[--top];
				break;
			case kNegate:
				stack[top - 1] = -stack[top - 1];
				break;
			case kNot:
				stack[top - 1] = stack[top - 1] == 0.0 ? 1.0 : 0.0;
				break;
			case kJump:
				at = std::size_t(step.a);
				break;
			case kJumpIfZero:
				if (stack[--top] == 0.0) {
					at = std::size_t(step.a);
				}
				break;
			case kKeep:
				if (state.kept[std::size_t(step.a)] != 0) {
					at = std::size_t(step.b);
				} else {
					state.kept[std::size_t(step.a)] = 1;
				}
				break;
			case kCall: {
				const int count = step.b;
				double *a = stack + top - count;
				double out = 0.0;
				switch (step.a) {
					case kAbs: out = std::fabs(a[0]); break;
					case kMin: out = *std::min_element(a, a + count); break;
					case kMax: out = *std::max_element(a, a + count); break;
					case kClamp: out = std::min(std::max(a[0], std::min(a[1], a[2])), std::max(a[1], a[2])); break;
					case kLerp: out = a[0] + (a[1] - a[0]) * a[2]; break;
					case kSin: out = std::sin(a[0] * kDegree); break;
					case kCos: out = std::cos(a[0] * kDegree); break;
					case kTan: out = std::tan(a[0] * kDegree); break;
					case kAsin: out = std::asin(std::clamp(a[0], -1.0, 1.0)) / kDegree; break;
					case kAcos: out = std::acos(std::clamp(a[0], -1.0, 1.0)) / kDegree; break;
					case kAtan: out = std::atan(a[0]) / kDegree; break;
					case kAtan2: out = std::atan2(a[0], a[1]) / kDegree; break;
					case kSqrt: out = a[0] > 0.0 ? std::sqrt(a[0]) : 0.0; break;
					case kPow: out = std::pow(a[0], a[1]); break;
					case kExp: out = std::exp(std::min(a[0], 700.0)); break;
					case kLog: out = a[0] > 0.0 ? std::log(a[0]) : 0.0; break;
					case kFloor: out = std::floor(a[0]); break;
					case kCeil: out = std::ceil(a[0]); break;
					case kRound: out = std::round(a[0]); break;
					case kSign: out = a[0] > 0.0 ? 1.0 : a[0] < 0.0 ? -1.0 : 0.0; break;
					case kDeg: out = a[0] / kDegree; break;
					case kRad: out = a[0] * kDegree; break;
					case kTime: out = state.time; break;
					case kDt: out = dt; break;
					case kInputs: out = double(input_count); break;
					case kRgb: {
						const auto part = [](double v) { return std::clamp(std::round(finite(v)), 0.0, 255.0); };
						out = part(a[0]) * 1e6 + part(a[1]) * 1e3 + part(a[2]);
						break;
					}
					case kRed: out = colour_part(a[0], 1e6); break;
					case kGreen: out = colour_part(a[0], 1e3); break;
					case kBlue: out = colour_part(a[0], 1.0); break;
					case kChoose: out = a[0] != 0.0 ? a[1] : a[2]; break;
					default: break;
				}
				top -= count;
				stack[top++] = finite(out);
				break;
			}
			default: {
				const double b = stack[--top];
				double &a = stack[top - 1];
				switch (step.op) {
					case kAdd: a = a + b; break;
					case kSubtract: a = a - b; break;
					case kMultiply: a = a * b; break;
					case kDivide: a = b != 0.0 ? a / b : 0.0; break;
					case kModulo: a = b != 0.0 ? a - b * std::floor(a / b) : 0.0; break;
					case kPower: a = std::pow(a, b); break;
					case kEqual: a = a == b ? 1.0 : 0.0; break;
					case kNotEqual: a = a != b ? 1.0 : 0.0; break;
					case kLess: a = a < b ? 1.0 : 0.0; break;
					case kLessOrEqual: a = a <= b ? 1.0 : 0.0; break;
					case kGreater: a = a > b ? 1.0 : 0.0; break;
					case kGreaterOrEqual: a = a >= b ? 1.0 : 0.0; break;
					case kAnd: a = (a != 0.0 && b != 0.0) ? 1.0 : 0.0; break;
					case kOr: a = (a != 0.0 || b != 0.0) ? 1.0 : 0.0; break;
					default: break;
				}
				a = finite(a);
				break;
			}
		}
	}
	return true;
}

} // namespace unp::logic
