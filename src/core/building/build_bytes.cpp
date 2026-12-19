#include "core/building/build.h"

#include <algorithm>
#include <map>
#include <tuple>

// Builds and changes to them as bytes, for files and other players. Whatever comes in is checked:
// it may be damaged, or made up.
namespace unp::building {

namespace {

constexpr std::uint8_t kMagic[4] = { 'U', 'N', 'P', 'B' };
constexpr std::uint8_t kFormat = 1;

struct Writer {
	std::vector<std::uint8_t> bytes;
	void number(std::uint32_t v) {
		while (v >= 0x80) {
			bytes.push_back(std::uint8_t(v) | 0x80);
			v >>= 7;
		}
		bytes.push_back(std::uint8_t(v));
	}
	void whole(int v) { number((std::uint32_t(v) << 1) ^ std::uint32_t(v >> 31)); }
	void cell(const Cell &c) {
		whole(c.x);
		whole(c.y);
		whole(c.z);
	}
};

struct Reader {
	const std::uint8_t *data;
	std::size_t size, at = 0;
	bool good = true;
	std::uint32_t number() {
		std::uint32_t v = 0;
		for (int shift = 0; shift < 35; shift += 7) {
			if (at >= size) {
				good = false;
				return 0;
			}
			const std::uint8_t b = data[at++];
			v |= std::uint32_t(b & 0x7F) << shift;
			if (!(b & 0x80)) {
				return v;
			}
		}
		good = false;
		return 0;
	}
	int whole() {
		const std::uint32_t v = number();
		return int(v >> 1) ^ -int(v & 1);
	}
	Cell cell() {
		Cell c;
		c.x = whole();
		c.y = whole();
		c.z = whole();
		for (int axis = 0; axis < 3; ++axis) {
			good &= c[axis] >= -2 * Build::kReach && c[axis] <= 2 * Build::kReach;
		}
		return c;
	}
};

bool one_color(const Part &part) {
	const int n = part.form().paints;
	return std::all_of(part.paint.begin(), part.paint.begin() + n, [&](std::uint32_t c) { return c == part.paint[0]; });
}

// Colours: 0 = all white, 1 = all the same one, 2 = one each.
template <class F>
void write_paint(Writer &out, const Part &part, F color) {
	const bool one = one_color(part);
	if (one && part.paint[0] == kWhite) {
		out.number(0);
	} else if (one) {
		out.number(1);
		out.number(color(part.paint[0]));
	} else {
		out.number(2);
		for (int i = 0; i < part.form().paints; ++i) {
			out.number(color(part.paint[std::size_t(i)]));
		}
	}
}

template <class F>
void read_paint(Reader &in, Part &part, F color) {
	const std::uint32_t how = in.number();
	if (how == 1) {
		part.paint.fill(color(in.number()));
	} else if (how == 2) {
		for (int i = 0; i < part.form().paints; ++i) {
			part.paint[std::size_t(i)] = color(in.number());
		}
	} else {
		in.good &= how == 0;
	}
}

} // namespace

// Parts sorted by kind and place, each place as the way from the one before: that packs well.
std::vector<std::uint8_t> Build::to_bytes() const {
	Writer out;
	out.bytes.assign(kMagic, kMagic + 4);
	out.bytes.push_back(kFormat);
	std::vector<std::pair<Cell, const Part *>> sorted;
	for (const auto &[at, part] : m_parts) {
		sorted.push_back({ at, &part });
	}
	std::sort(sorted.begin(), sorted.end(), [](const auto &p, const auto &q) {
		return std::tie(p.second->shape, p.second->turn, p.first.z, p.first.y, p.first.x) < std::tie(q.second->shape, q.second->turn, q.first.z, q.first.y, q.first.x);
	});
	std::map<std::uint16_t, std::uint32_t> names;
	std::map<std::uint32_t, std::uint32_t> colors;
	std::map<std::tuple<int, int, int>, std::uint32_t> joints;
	std::vector<std::uint32_t> color_list;
	std::vector<Cell> joint_list;
	std::vector<std::uint16_t> name_list;
	for (const auto &[at, part] : sorted) {
		if (names.emplace(part->shape, std::uint32_t(names.size())).second) {
			name_list.push_back(part->shape);
		}
		for (int i = 0; i < part->form().paints; ++i) {
			const std::uint32_t c = part->paint[std::size_t(i)];
			if (colors.emplace(c, std::uint32_t(colors.size())).second) {
				color_list.push_back(c);
			}
		}
		if (part->on_joint && joints.emplace(std::make_tuple(part->joint.x, part->joint.y, part->joint.z), std::uint32_t(joints.size())).second) {
			joint_list.push_back(part->joint);
		}
	}
	out.number(std::uint32_t(name_list.size()));
	for (const std::uint16_t shape : name_list) {
		const std::string &name = shapes()[shape].name;
		out.number(std::uint32_t(name.size()));
		out.bytes.insert(out.bytes.end(), name.begin(), name.end());
	}
	out.number(std::uint32_t(color_list.size()));
	for (const std::uint32_t c : color_list) {
		out.number(c);
	}
	out.number(std::uint32_t(joint_list.size()));
	for (const Cell &c : joint_list) {
		out.cell(c);
	}
	out.number(std::uint32_t(sorted.size()));
	Cell before;
	for (const auto &[at, part] : sorted) {
		out.number(names[part->shape]);
		out.number(part->turn);
		out.cell(at - before);
		out.number(part->on_joint ? 1 + joints[{ part->joint.x, part->joint.y, part->joint.z }] : 0);
		write_paint(out, *part, [&](std::uint32_t c) { return colors[c]; });
		before = at;
	}
	return out.bytes;
}

bool Build::take_bytes(const std::uint8_t *data, std::size_t size) {
	if (size < 5 || !std::equal(kMagic, kMagic + 4, data) || data[4] != kFormat) {
		return false;
	}
	Reader in{ data, size, 5 };
	std::vector<int> names;
	std::vector<std::uint32_t> colors;
	std::vector<Cell> joints;
	const std::uint32_t name_count = in.number();
	for (std::uint32_t i = 0; in.good && i < name_count; ++i) {
		const std::uint32_t length = in.number();
		if (!in.good || length > 64 || in.at + length > in.size) {
			return false;
		}
		names.push_back(find_shape(std::string(reinterpret_cast<const char *>(data + in.at), length)));
		in.at += length;
		if (names.back() < 0) {
			return false; // from a newer version
		}
	}
	const std::uint32_t color_count = in.number();
	for (std::uint32_t i = 0; in.good && i < color_count; ++i) {
		colors.push_back(in.number() & 0xFFFFFF);
	}
	const std::uint32_t joint_count = in.number();
	for (std::uint32_t i = 0; in.good && i < joint_count; ++i) {
		joints.push_back(in.cell());
	}
	const std::uint32_t count = in.number();
	if (!in.good || count > kMostParts) {
		return false;
	}
	const auto color = [&](std::uint32_t i) {
		in.good &= i < colors.size();
		return in.good ? colors[i] : kWhite;
	};
	Build read;
	Cell at;
	for (std::uint32_t i = 0; i < count; ++i) {
		const std::uint32_t shape = in.number(), turn = in.number();
		at = at + in.cell();
		const std::uint32_t joint = in.number();
		if (!in.good || shape >= names.size() || turn >= std::uint32_t(kTurns) || joint > joints.size()) {
			return false;
		}
		Part part;
		part.shape = std::uint16_t(names[shape]);
		part.turn = std::uint8_t(turn);
		part.on_joint = joint > 0;
		if (joint > 0) {
			part.joint = joints[joint - 1];
		}
		read_paint(in, part, color);
		if (!in.good || read.why_not(at, part.shape, part.turn) != Refusal::kNone) {
			return false;
		}
		read.put(at, part);
	}
	if (!in.good) {
		return false;
	}
	*this = std::move(read);
	return true;
}

std::vector<std::uint8_t> Build::step_to_bytes(const Step &step) {
	Writer out;
	out.number(std::uint32_t(step.size()));
	Cell before;
	for (const Change &change : step) {
		out.cell(change.at - before);
		before = change.at;
		out.number(change.has ? 1u + std::uint32_t(change.after.shape) : 0u);
		if (change.has) {
			out.number(change.after.turn);
			out.number(change.after.on_joint ? 1 : 0);
			if (change.after.on_joint) {
				out.cell(change.after.joint - change.at);
			}
			write_paint(out, change.after, [](std::uint32_t c) { return c; });
		}
	}
	return out.bytes;
}

// The last word counts: what is in the way of a part that comes in gives way to it. All have the
// same build in the end, since all take the changes in the host's order.
bool Build::take_step(const std::uint8_t *data, std::size_t size, Step &done) {
	Reader in{ data, size };
	const std::uint32_t count = in.number();
	if (!in.good || count > kMostParts * 2) {
		return false;
	}
	Step step;
	Cell at;
	for (std::uint32_t i = 0; i < count; ++i) {
		Change change;
		at = at + in.cell();
		change.at = at;
		const std::uint32_t shape = in.number();
		change.has = shape > 0;
		if (change.has) {
			const std::uint32_t turn = in.number();
			if (!in.good || shape > shapes().size() || turn >= std::uint32_t(kTurns)) {
				return false;
			}
			change.after.shape = std::uint16_t(shape - 1);
			change.after.turn = std::uint8_t(turn);
			change.after.on_joint = in.number() == 1;
			if (change.after.on_joint) {
				change.after.joint = at + in.cell();
			}
			read_paint(in, change.after, [](std::uint32_t c) { return c & 0xFFFFFF; });
		}
		if (!in.good) {
			return false;
		}
		step.push_back(change);
	}
	const auto take_away = [&](const Cell &where) {
		Change gone;
		gone.at = where;
		gone.had = true;
		gone.before = m_parts.at(where);
		drop(where);
		done.push_back(gone);
	};
	for (Change &change : step) {
		const Part *here = part(change.at);
		if (change.has && here && *here == change.after) {
			continue;
		}
		if (here) {
			take_away(change.at);
		}
		if (change.has) {
			const Cell size_of = change.after.turned().size;
			for (const Cell &other : parts_in(change.at, change.at + size_of - Cell{ 1, 1, 1 })) {
				take_away(other);
			}
			if (why_not(change.at, change.after.shape, change.after.turn) == Refusal::kNone) {
				put(change.at, change.after);
				change.had = false;
				done.push_back(change);
			}
		}
	}
	return true;
}

} // namespace unp::building
