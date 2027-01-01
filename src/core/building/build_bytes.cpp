#include "core/building/build.h"

#include "core/building/engines.h"

#include <algorithm>
#include <cmath>
#include <map>
#include <tuple>
#include <unordered_set>

// Builds and changes to them as bytes, for files and other players. Whatever comes in is checked:
// it may be damaged, or made up.
namespace unp::building {

namespace {

constexpr std::uint8_t kMagic[4] = { 'U', 'N', 'P', 'B' };
constexpr std::uint8_t kFormat = 8;   // 1: before servos and hinges (legacy()); 2: bodies by the cell of their joint;
                                      // 3: bodies by number; 4: parts of many colours say how many; 5: stretched parts;
                                      // 6: materials; 7: mirrored parts (is_mirrored()); 8: setups (Part::setup)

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

// How a part is made: 0 as it is, 1 and its box if it is stretched, or 2 and its setup.
void write_make(Writer &out, const Part &part) {
	if (part.setup != 0) {
		out.number(2);
		out.number(part.setup);
	} else if (part.stretched()) {
		out.number(1);
		out.cell(part.turned().size);
	} else {
		out.number(0);
	}
}

Make read_make(Reader &in) {
	const std::uint32_t how = in.number();
	in.good &= how <= 2;
	if (how == 2) {
		const std::uint32_t setup = in.number();
		return { {}, in.good ? setup : 0u };
	}
	if (how != 1) {
		return {};
	}
	const Cell size = in.cell();
	for (int axis = 0; axis < 3; ++axis) {
		in.good &= size[axis] >= 1 && size[axis] <= kMostStretch;
	}
	return { in.good ? size : Cell{} };
}

bool one_color(const Part &part) {
	const int n = part.form().paints;
	return std::all_of(part.paint.begin(), part.paint.begin() + n, [&](std::uint32_t c) { return c == part.paint[0]; });
}

// Colours: 0 = all white, 1 = all the same one, 2 = one each (before format 4: as many as the part
// had then), 3 = how many, then one each.
template <class F>
void write_paint(Writer &out, const Part &part, F color) {
	const bool one = one_color(part);
	if (one && part.paint[0] == kWhite) {
		out.number(0);
	} else if (one) {
		out.number(1);
		out.number(color(part.paint[0]));
	} else {
		out.number(3);
		out.number(std::uint32_t(part.form().paints));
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
	} else if (how == 2) { // as many as the part had before format 4
		const Shape &form = part.form();
		const int had = form.old_paints > 0 ? form.old_paints : form.paints;
		for (int i = 0; i < had; ++i) {
			part.paint[std::size_t(i)] = color(in.number());
		}
		for (int i = had; i < form.paints; ++i) {
			part.paint[std::size_t(i)] = part.paint[std::size_t(form.copies)];
		}
	} else if (how == 3) {
		const std::uint32_t count = in.number();
		in.good &= count <= std::uint32_t(kPaints);
		const int paints = part.form().paints;
		for (std::uint32_t i = 0; in.good && i < count; ++i) {
			const std::uint32_t c = color(in.number());
			if (int(i) < paints) {
				part.paint[i] = c;
			}
		}
		for (int i = int(count); i < paints; ++i) {
			part.paint[std::size_t(i)] = part.paint[0];
		}
	} else {
		in.good &= how == 0;
	}
}

// Parts of the first format that are no more, and what they are now. Long blocks and plates
// are blocks, wide wedges and long pipes are as many short ones in a row (parts can be dragged out
// now), pivots and rotors are servos, the old pyramids are corners.
struct Legacy {
	int shape = -1;
	Cell size{ 1, 1, 1 }; // as it was
	int split = -1;       // -2: into blocks; 0..2: into pieces one long along this axis of it
	bool joint = false;   // all colours as its first one
	const Retired *was = nullptr; // it is another part now, turned
};

Legacy legacy(const std::string &name) {
	Legacy out;
	const struct {
		const char *old, *now;
		Cell size;
		int split;
	} known[] = {
		{ "block_1x2", "block", { 1, 1, 2 }, -2 }, { "block_1x4", "block", { 1, 1, 4 }, -2 },
		{ "plate_2x2", "block", { 2, 1, 2 }, -2 }, { "plate_4x4", "block", { 4, 1, 4 }, -2 },
		{ "block_2x2x2", "block", { 2, 2, 2 }, -2 }, { "block_4x4x4", "block", { 4, 4, 4 }, -2 },
		{ "wedge_2x1", "wedge", { 2, 1, 1 }, 0 }, { "wedge_4x1", "wedge", { 4, 1, 1 }, 0 },
		{ "pipe_small_1x4", "pipe_small", { 1, 1, 4 }, 2 }, { "pipe_large_1x4", "pipe_large", { 1, 1, 4 }, 2 },
		{ "pyramid", "corner", { 1, 1, 1 }, -1 }, { "inverted_pyramid", "inverse_pyramid", { 1, 1, 1 }, -1 },
		{ "pivot", "servo", { 1, 1, 1 }, -1 }, { "rotor", "servo", { 1, 1, 1 }, -1 },
	};
	for (const auto &one : known) {
		if (name == one.old) {
			out.shape = find_shape(one.now);
			out.size = one.size;
			out.split = one.split;
			out.joint = out.shape == find_shape("servo");
			return out;
		}
	}
	out.shape = find_shape(name);
	return out;
}

Cell turned_cell(int turn, const Cell &c) {
	const Point p = turn_point(turn, { float(c.x), float(c.y), float(c.z) });
	return { int(std::lround(p.x)), int(std::lround(p.y)), int(std::lround(p.z)) };
}

// The parts an old one is now, each at its place: as (place, part).
std::vector<std::pair<Cell, Part>> from_legacy(const Legacy &old, const Cell &at, const Part &was) {
	std::vector<std::pair<Cell, Part>> out;
	Part now = was;
	now.shape = std::uint16_t(old.shape);
	if (old.joint) {
		now.paint.fill(was.paint[0]);
	}
	if (old.split == -1) {
		out.push_back({ at, now });
		return out;
	}
	// Where its box went: what was at 0 is moved by `shift` (parts.cpp).
	const Cell far = turned_cell(was.turn, old.size);
	const Cell shift{ std::max(0, -far.x), std::max(0, -far.y), std::max(0, -far.z) };
	const auto low_of = [&](const Cell &low, const Cell &high) { // of a box of the old part, turned
		const Cell a = turned_cell(was.turn, low), b = turned_cell(was.turn, high);
		return Cell{ std::min(a.x, b.x), std::min(a.y, b.y), std::min(a.z, b.z) } + shift;
	};
	if (old.split == -2) {
		// Blocks: each side's colour as that side of the old one had it (its faces were the six sides in order).
		std::array<std::uint32_t, kSides> side_color{};
		for (int side = 0; side < kSides; ++side) {
			const Cell way = turned_cell(was.turn, side_step(side));
			const int axis = way.x ? 0 : way.y ? 1 : 2;
			side_color[std::size_t(axis * 2 + (way[axis] > 0 ? 1 : 0))] = was.paint[std::size_t(side)];
		}
		now.turn = 0;
		for (int side = 0; side < kSides; ++side) {
			now.paint[std::size_t(side)] = side_color[std::size_t(side)];
		}
		for (int x = 0; x < old.size.x; ++x) {
			for (int y = 0; y < old.size.y; ++y) {
				for (int z = 0; z < old.size.z; ++z) {
					out.push_back({ at + low_of({ x, y, z }, { x + 1, y + 1, z + 1 }), now });
				}
			}
		}
		return out;
	}
	for (int i = 0; i < old.size[old.split]; ++i) {
		Cell low, high = old.size;
		low[old.split] = i;
		high[old.split] = i + 1;
		out.push_back({ at + low_of(low, high), now });
	}
	return out;
}

} // namespace

// Parts sorted by kind and place, each place as the way from the one before: that packs well.
std::vector<std::uint8_t> Build::to_bytes() const {
	Writer out;
	out.bytes.assign(kMagic, kMagic + 4);
	out.bytes.push_back(kFormat);
	std::vector<std::pair<Cell, const Part *>> sorted;
	for (const auto &[at, part] : m_parts) {
		sorted.push_back({ at.at, &part });
	}
	std::sort(sorted.begin(), sorted.end(), [](const auto &p, const auto &q) {
		return std::tie(p.second->shape, p.second->turn, p.first.z, p.first.y, p.first.x) < std::tie(q.second->shape, q.second->turn, q.first.z, q.first.y, q.first.x);
	});
	std::map<std::uint16_t, std::uint32_t> names;
	std::map<std::uint32_t, std::uint32_t> colors;
	std::map<std::uint32_t, std::uint32_t> bodies{ { 0u, 0u } };
	std::vector<std::uint32_t> color_list, body_list;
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
		for (const std::uint32_t body : { part->body, part->is_joint() ? part->head : 0u }) {
			if (bodies.emplace(body, std::uint32_t(bodies.size())).second) {
				body_list.push_back(body);
			}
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
	out.number(std::uint32_t(body_list.size())); // the numbers of the bodies other than the main one
	for (const std::uint32_t body : body_list) {
		out.number(body);
	}
	out.number(std::uint32_t(sorted.size()));
	Cell before;
	for (const auto &[at, part] : sorted) {
		out.number(names[part->shape]);
		out.number(part->turn);
		out.cell(at - before);
		write_make(out, *part);
		out.number(bodies[part->body]);
		write_paint(out, *part, [&](std::uint32_t c) { return colors[c]; });
		out.number(part->material);
		if (part->is_joint()) {
			out.number(bodies[part->head]);
			out.number(part->flags);
		}
		before = at;
	}
	return out.bytes;
}

bool Build::take_bytes(const std::uint8_t *data, std::size_t size) {
	if (size < 5 || !std::equal(kMagic, kMagic + 4, data) || data[4] < 1 || data[4] > kFormat) {
		return false;
	}
	const int format = data[4];
	const bool old = format == 1;
	Reader in{ data, size, 5 };
	std::vector<Legacy> names;
	std::vector<std::uint32_t> colors;
	std::vector<Cell> joints;          // before format 3
	std::vector<std::uint32_t> bodies{ 0u }; // from format 3
	const std::uint32_t name_count = in.number();
	for (std::uint32_t i = 0; in.good && i < name_count; ++i) {
		const std::uint32_t length = in.number();
		if (!in.good || length > 64 || in.at + length > in.size) {
			return false;
		}
		const std::string name(reinterpret_cast<const char *>(data + in.at), length);
		names.push_back(old ? legacy(name) : Legacy{ find_shape(name) });
		if (names.back().shape < 0) {
			names.back().was = find_retired(name);
			names.back().shape = names.back().was != nullptr ? names.back().was->shape : -1;
		}
		in.at += length;
		if (names.back().shape < 0) {
			return false; // from a newer version
		}
	}
	const std::uint32_t color_count = in.number();
	for (std::uint32_t i = 0; in.good && i < color_count; ++i) {
		colors.push_back(in.number() & 0xFFFFFF);
	}
	const std::uint32_t joint_count = in.number();
	for (std::uint32_t i = 0; in.good && i < joint_count && i <= kMostParts; ++i) {
		if (format >= 3) {
			const std::uint32_t body = in.number();
			in.good &= body != 0;
			bodies.push_back(body);
		} else {
			joints.push_back(in.cell());
		}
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
	std::vector<std::pair<Cell, Part>> pending, engines; // engines: those of a set shape, once all else stands
	std::vector<std::pair<Cell, Cell>> moved;
	for (std::uint32_t i = 0; i < count; ++i) {
		const std::uint32_t shape = in.number(), turn = in.number();
		at = at + in.cell();
		const Make make = format >= 5 ? read_make(in) : Make{};
		const std::uint32_t body = in.number();
		if (!in.good || shape >= names.size() || turn >= std::uint32_t(kTurns) || (format >= 3 ? body >= bodies.size() : body > joints.size())) {
			return false;
		}
		const Legacy &kind = names[shape];
		Part part;
		part.shape = std::uint16_t(kind.shape);
		part.turn = std::uint8_t(kind.was != nullptr ? turn_after(int(turn), kind.was->turn) : int(turn));
		part.size = make.size;
		part.setup = make.setup;
		part.body = format >= 3 ? bodies[body] : body > 0 ? legacy_body(joints[body - 1]) : 0u;
		read_paint(in, part, color);
		if (kind.was != nullptr) {
			const std::array<std::uint32_t, kPaints> paint = part.paint;
			if (part.form().drive == Drive::kEngine) { // colours it didn't have are as it is placed now
				std::copy(part.form().own_colors.begin(), part.form().own_colors.begin() + part.form().paints, part.paint.begin());
			}
			for (int i = 0; i < kPaints; ++i) {
				if (kind.was->paint[std::size_t(i)] >= 0 && (i < part.form().paints || part.form().drive == Drive::kEngine)) {
					part.paint[std::size_t(kind.was->paint[std::size_t(i)])] = paint[std::size_t(i)];
				}
			}
		}
		if (format >= 6) {
			const std::uint32_t material = in.number();
			in.good &= material < std::uint32_t(kMaterials);
			part.material = std::uint8_t(in.good ? material : 0);
		}
		if (part.is_joint()) {
			if (format >= 3) {
				const std::uint32_t head = in.number();
				in.good &= head > 0 && head < bodies.size();
				part.head = in.good ? bodies[head] : 1u;
			} else {
				part.head = legacy_body(at); // what was on it named it by its cell
			}
			if (!old) {
				part.flags = std::uint8_t(in.number() & Part::kFlags);
			}
			if (kind.was != nullptr && kind.was->reversed) {
				part.flags |= Part::kReversed;
			}
		}
		if (!in.good) {
			return false;
		}
		if (kind.was != nullptr && kind.was->size != Cell{}) { // an engine of a set shape: its crankcase stays where it is
			const Retired &was = *kind.was;
			const auto cell_of = [](const Point &p) { return Cell{ int(std::floor(p.x + 0.01f)), int(std::floor(p.y + 0.01f)), int(std::floor(p.z + 0.01f)) }; };
			const Cell far = turned_cell(part.turn, was.size);
			const Point middle = turn_point(part.turn, was.middle);
			const Cell crank = at + Cell{ std::max(0, -far.x), std::max(0, -far.y), std::max(0, -far.z) } + cell_of(middle - Point{ 0.5f, 0.5f, 0.5f });
			part.setup = was.setup;
			const Cell to = crank - part.turned().key;
			moved.push_back({ at, crank });
			engines.push_back({ to, part });
			continue;
		}
		for (const auto &one : old ? from_legacy(kind, at, part) : std::vector<std::pair<Cell, Part>>{ { at, part } }) {
			pending.push_back(one);
		}
	}
	if (format < 3) { // parts on a joint that was taken away were of the main body
		std::unordered_set<std::uint32_t> heads;
		for (const auto &[where, piece] : pending) {
			if (piece.is_joint()) {
				heads.insert(piece.head);
			}
		}
		for (auto &[where, piece] : pending) {
			if (!heads.count(piece.body)) {
				piece.body = 0;
			}
		}
	}
	for (const auto &[where, piece] : pending) {
		if (read.why_not(where, piece.shape, piece.turn, piece.make()) != Refusal::kNone) {
			return false;
		}
		read.put(where, piece);
	}
	// Engines without their cylinders first, which took up other room than they do now: those that fit go on.
	for (auto &[where, piece] : engines) {
		const Cell crank = where + piece.turned().key;
		Part bare = piece;
		bare.setup = 0;
		const Cell at_bare = crank - bare.turned().key;
		if (!piece.form().radial) {
			if (read.why_not(at_bare, bare.shape, bare.turn) != Refusal::kNone) {
				return false;
			}
			read.put(at_bare, bare);
		}
	}
	for (auto &[where, piece] : engines) {
		const Cell crank = where + piece.turned().key;
		if (!piece.form().radial) {
			Part bare = piece;
			bare.setup = 0;
			read.drop({ crank - bare.turned().key, piece.turn });
			read.put(read.why_not(where, piece.shape, piece.turn, piece.make()) == Refusal::kNone ? where : crank - bare.turned().key,
					read.why_not(where, piece.shape, piece.turn, piece.make()) == Refusal::kNone ? piece : bare);
			continue;
		}
		// One with cylinders all around can't be without them: as many as there is room for, or none of it.
		for (int count = cylinders_of(piece.form(), piece.setup); count >= 3; count -= 2) {
			Crank fewer = Crank::of(piece.setup);
			fewer.count = int(std::find(kCounts.begin(), kCounts.end(), count) - kCounts.begin());
			piece.setup = fewer.setup();
			if (read.why_not(crank - piece.turned().key, piece.shape, piece.turn, piece.make()) == Refusal::kNone) {
				read.put(crank - piece.turned().key, piece);
				break;
			}
		}
	}
	if (!in.good || read.m_parts.size() > kMostParts) {
		return false;
	}
	*this = std::move(read);
	m_moved_keys = std::move(moved);
	return true;
}

std::vector<std::uint8_t> Build::step_to_bytes(const Step &step) {
	Writer out;
	out.number(std::uint32_t(step.size()));
	Cell before;
	for (const Change &change : step) {
		out.cell(change.at - before);
		before = change.at;
		out.number(std::uint32_t(change.turn));
		out.number(change.has ? 1u + std::uint32_t(change.after.shape) : 0u);
		if (change.has) {
			write_make(out, change.after);
			out.number(change.after.body);
			write_paint(out, change.after, [](std::uint32_t c) { return c; });
			out.number(change.after.material);
			if (change.after.is_joint()) {
				out.number(change.after.head);
				out.number(change.after.flags);
			}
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
		const std::uint32_t turn = in.number();
		const std::uint32_t shape = in.number();
		if (!in.good || turn >= std::uint32_t(kTurns)) {
			return false;
		}
		change.turn = int(turn);
		change.has = shape > 0;
		if (change.has) {
			const Make make = read_make(in);
			if (!in.good || shape > shapes().size() || !can_make(int(shape - 1), int(turn), make)) {
				return false;
			}
			change.after.shape = std::uint16_t(shape - 1);
			change.after.turn = std::uint8_t(turn);
			change.after.size = make.size;
			change.after.setup = make.setup;
			change.after.body = in.number();
			read_paint(in, change.after, [](std::uint32_t c) { return c & 0xFFFFFF; });
			const std::uint32_t material = in.number();
			in.good &= material < std::uint32_t(kMaterials);
			change.after.material = std::uint8_t(in.good ? material : 0);
			if (change.after.is_joint()) {
				change.after.head = in.number();
				in.good &= change.after.head != 0;
				change.after.flags = std::uint8_t(in.number() & Part::kFlags);
			}
		}
		if (!in.good) {
			return false;
		}
		step.push_back(change);
	}
	const auto take_away = [&](const Spot &where) {
		Change gone;
		gone.at = where.at;
		gone.turn = where.turn;
		gone.had = true;
		gone.before = m_parts.at(where);
		drop(where);
		done.push_back(gone);
	};
	for (Change &change : step) {
		const Part *here = part(change.spot());
		if (change.has && here && *here == change.after) {
			continue;
		}
		if (here) {
			take_away(change.spot());
		}
		if (change.has) {
			for (const Spot &other : in_the_way(change.at, change.after.shape, change.after.turn, change.after.make())) {
				take_away(other);
			}
			if (why_not(change.at, change.after.shape, change.after.turn, change.after.make()) == Refusal::kNone) {
				put(change.at, change.after);
				change.had = false;
				done.push_back(change);
			}
		}
	}
	return true;
}

} // namespace unp::building
