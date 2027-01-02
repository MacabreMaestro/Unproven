#include "core/structures/places.h"

#include <algorithm>
#include <cmath>
#include <queue>

namespace unp::structures {

using worldgen::SettlementKind;
using worldgen::SiteKind;

namespace {

struct Corner {
	float x = 0.0f, z = 0.0f, y = 0.0f;
	float away = 0.0f;       // along the streets from the middle
	int back = -1;           // the street that leads there
	std::vector<int> streets;
	bool open = false;       // can be built on
};
struct Street {
	int a = 0, b = 0;
	float length = 0.0f;
	float x = 0.0f, z = 0.0f; // from a to b, length 1
	bool main = false, used = false;
	float half = 3.0f, walk = 0.0f;
	WayKind kind = WayKind::Lane;
	std::vector<int> points; // numbers of the heights along it, evenly spaced
	float middle = 0.0f;     // metres from the town's middle
};

class Town {
public:
	Town(Drafter &drafter, const TownPlan &town) : d(drafter), plan(town) {}

	void lay() {
		big = plan.kind >= SettlementKind::City;
		village = plan.kind == SettlementKind::Village;
		hamlet = village && plan.population < 320.0f;
		shape_outline();
		lay_net();
		if (root < 0) {
			return;
		}
		choose_mains();
		set_heights();
		lay_streets();
		place_public();
		place_sites();
		fill();
		light();
		if (plan.port || plan.at_war) {
			shore();
		}
	}

private:
	Drafter &d;
	const TownPlan &plan;
	bool big = false, village = false, hamlet = false;
	float ax = 1.0f, az = 0.0f; // along its first streets
	struct Arm {
		float x, z, more;
	};
	std::vector<Arm> arms;
	std::vector<Corner> corners;
	std::vector<Street> streets;
	std::vector<float> heights;
	int root = -1;
	float reached = 1.0f; // metres to its furthest corner

	// How far the town reaches that way, compared to its radius.
	float reach(float x, float z) const {
		float out = 0.78f;
		for (const Arm &arm : arms) {
			const float along = std::max(0.0f, x * arm.x + z * arm.z);
			const float sharp = along * along;
			out += arm.more * (arm.more > 0.3f ? sharp * sharp : sharp);
		}
		return std::clamp(out, 0.45f, 1.5f);
	}

	void shape_outline() {
		for (int i = 0; i < 5; ++i) {
			float x = d.rng.range(-1.0f, 1.0f);
			float z = d.rng.range(-1.0f, 1.0f);
			const float length = std::max(0.05f, std::sqrt(x * x + z * z));
			arms.push_back({ x / length, z / length, d.rng.range(-0.28f, 0.28f) });
		}
		for (const Arrival &one : plan.arrivals) { // it grew along the roads
			arms.push_back({ one.x, one.z, village ? 0.75f : 0.45f });
		}
		if (!plan.arrivals.empty()) {
			ax = plan.arrivals.front().x, az = plan.arrivals.front().z;
		} else { // along the slope
			const float gx = d.land.height(60.0f, 0.0f) - d.land.height(-60.0f, 0.0f), gz = d.land.height(0.0f, 60.0f) - d.land.height(0.0f, -60.0f);
			const float length = std::sqrt(gx * gx + gz * gz);
			if (length > 0.5f) {
				ax = -gz / length, az = gx / length;
			}
		}
	}

	float steepness(float x, float z) {
		constexpr float kBy = 20.0f;
		const float gx = d.land.height(x + kBy, z) - d.land.height(x - kBy, z), gz = d.land.height(x, z + kBy) - d.land.height(x, z - kBy);
		return std::sqrt(gx * gx + gz * gz) / (2.0f * kBy);
	}
	bool dry(float x, float z) {
		const Land::Spot &spot = d.land.spot(x, z);
		return !spot.wet && spot.bad < 0.5f && spot.height > d.lowest;
	}

	void lay_net() {
		const float r = plan.radius;
		const float along = village ? std::clamp(r * 0.55f, 46.0f, 90.0f) : 104.0f; // between streets
		const float deep = village ? std::clamp(r * 0.5f, 44.0f, 62.0f) : big ? 68.0f : 62.0f;
		const float bend = d.rng.range(-0.16f, 0.16f);
		const int ni = int(r * 1.5f / along) + 1, nj = int(r * 1.5f / deep) + 1;
		const int wide = 2 * ni + 1;
		corners.resize(std::size_t(wide) * std::size_t(2 * nj + 1));
		const float steepest = village ? 0.2f : 0.17f;
		for (int j = -nj; j <= nj; ++j) {
			for (int i = -ni; i <= ni; ++i) {
				const float ju = d.rng.range(-0.13f, 0.13f);
				const float jv = d.rng.range(-0.1f, 0.1f);
				const float u = (float(i) + ju) * along;
				const float v = (float(j) + jv) * deep + bend * u * u / r;
				Corner &c = corners[std::size_t(j + nj) * std::size_t(wide) + std::size_t(i + ni)];
				c.x = u * ax - v * az, c.z = u * az + v * ax;
				const float away = std::sqrt(c.x * c.x + c.z * c.z);
				if (away > 1.0f && away > r * reach(c.x / away, c.z / away)) {
					continue;
				}
				c.open = dry(c.x, c.z) && steepness(c.x, c.z) < steepest;
				if (c.open && (root < 0 || away < corners[std::size_t(root)].away)) {
					root = int(&c - corners.data());
				}
				c.away = away;
			}
		}
		if (root < 0) {
			return;
		}
		const float keep_along = village ? 0.5f : 0.9f, keep_across = village ? 0.4f : 0.72f;
		const auto join = [&](int a, int b, float chance) {
			const bool kept = d.rng.uniform() < chance;
			Corner &p = corners[std::size_t(a)], &q = corners[std::size_t(b)];
			if (!kept || !p.open || !q.open) {
				return;
			}
			const float dx = q.x - p.x, dz = q.z - p.z, length = std::sqrt(dx * dx + dz * dz);
			const int steps = std::max(2, int(length / d.land.step()));
			float before = d.land.height(p.x, p.z);
			for (int k = 1; k <= steps; ++k) {
				const float t = float(k) / float(steps), x = p.x + dx * t, z = p.z + dz * t;
				const float y = d.land.height(x, z);
				if (!dry(x, z) || std::fabs(y - before) > 0.24f * length / float(steps)) {
					return;
				}
				before = y;
			}
			Street s;
			s.a = a, s.b = b, s.length = length, s.x = dx / length, s.z = dz / length;
			const float mx = (p.x + q.x) * 0.5f, mz = (p.z + q.z) * 0.5f;
			s.middle = std::sqrt(mx * mx + mz * mz);
			p.streets.push_back(int(streets.size()));
			q.streets.push_back(int(streets.size()));
			streets.push_back(s);
		};
		for (int j = -nj; j <= nj; ++j) {
			for (int i = -ni; i <= ni; ++i) {
				const int at = (j + nj) * wide + i + ni;
				if (i < ni) {
					join(at, at + 1, j == 0 ? 1.0f : keep_along);
				}
				if (j < nj) {
					join(at, at + wide, i == 0 && !hamlet ? 1.0f : keep_across);
				}
			}
		}
		root = middle_of_largest();
		walk_from_root();
	}

	// Streams and steep slopes may cut a town's ground into parts that no street joins. It stands on the
	// one with the most crossings, from the crossing there that is closest to its middle.
	int middle_of_largest() const {
		std::vector<std::uint8_t> seen(corners.size(), 0);
		std::vector<int> group;
		std::size_t most = 0;
		int best = root;
		for (std::size_t first = 0; first < corners.size(); ++first) {
			if (seen[first] || !corners[first].open) {
				continue;
			}
			group.assign(1, int(first));
			seen[first] = 1;
			int middle = int(first);
			for (std::size_t k = 0; k < group.size(); ++k) {
				const Corner &c = corners[std::size_t(group[k])];
				if (c.away < corners[std::size_t(middle)].away) {
					middle = group[k];
				}
				for (const int at : c.streets) {
					const Street &s = streets[std::size_t(at)];
					const int to = s.a == group[k] ? s.b : s.a;
					if (!seen[std::size_t(to)]) {
						seen[std::size_t(to)] = 1;
						group.push_back(to);
					}
				}
			}
			if (group.size() > most) {
				most = group.size(), best = middle;
			}
		}
		return best;
	}

	// The shortest ways from the middle; what can't be reached is left out.
	void walk_from_root() {
		for (Corner &c : corners) {
			c.away = 1e9f;
		}
		using Item = std::pair<float, int>;
		std::priority_queue<Item, std::vector<Item>, std::greater<Item>> open;
		corners[std::size_t(root)].away = 0.0f;
		open.push({ 0.0f, root });
		while (!open.empty()) {
			const auto [away, at] = open.top();
			open.pop();
			const Corner &c = corners[std::size_t(at)];
			if (away > c.away) {
				continue;
			}
			reached = std::max(reached, std::sqrt(c.x * c.x + c.z * c.z));
			for (const int k : c.streets) {
				Street &s = streets[std::size_t(k)];
				s.used = true;
				const int to = s.a == at ? s.b : s.a;
				Corner &next = corners[std::size_t(to)];
				if (away + s.length < next.away) {
					next.away = away + s.length;
					next.back = k;
					open.push({ next.away, to });
				}
			}
		}
	}

	struct Exit {
		int corner;
		Arrival arrival;
	};
	std::vector<Exit> exits;
	void choose_mains() {
		for (const Arrival &one : plan.arrivals) {
			int best = root;
			float most = -1e9f;
			for (std::size_t k = 0; k < corners.size(); ++k) {
				const Corner &c = corners[k];
				if (c.away > 1e8f) {
					continue;
				}
				const float along = c.x * one.x + c.z * one.z, aside = std::fabs(c.x * one.z - c.z * one.x);
				if (along - 0.8f * aside > most) {
					most = along - 0.8f * aside;
					best = int(k);
				}
			}
			exits.push_back({ best, one });
			for (int at = best; corners[std::size_t(at)].back >= 0;) {
				Street &s = streets[std::size_t(corners[std::size_t(at)].back)];
				s.main = true;
				s.kind = std::max(s.kind, one.kind == WayKind::Track ? WayKind::Lane : WayKind::Street);
				at = s.a == at ? s.b : s.a;
			}
		}
		for (Street &s : streets) {
			if (!s.used) {
				continue;
			}
			if (big) {
				s.half = s.main ? 5.5f : 3.6f;
				s.walk = s.main ? 3.0f : 2.0f;
				s.kind = s.main ? WayKind::Main : WayKind::Street;
			} else if (!village) {
				s.half = s.main ? 4.2f : 3.0f;
				s.walk = s.main ? 2.0f : 1.6f;
				const bool paved = s.main || plan.population > 6000.0f || s.middle < plan.radius * 0.45f;
				s.kind = paved ? WayKind::Street : WayKind::Lane;
				s.walk = paved ? s.walk : 0.0f;
			} else {
				s.half = s.main ? 3.0f : 2.2f;
			}
		}
	}

	void set_heights() {
		struct Link {
			int a, b;
			float length;
		};
		std::vector<Link> links;
		heights.assign(corners.size(), 0.0f);
		const auto calm = [&](float x, float z) { // the land, evened out over some metres around
			constexpr float kBy = 13.0f;
			return (d.land.height(x, z) * 2.0f + d.land.height(x + kBy, z) + d.land.height(x - kBy, z) + d.land.height(x, z + kBy) + d.land.height(x, z - kBy)) / 6.0f;
		};
		for (std::size_t k = 0; k < corners.size(); ++k) {
			if (corners[k].away < 1e8f) {
				heights[k] = calm(corners[k].x, corners[k].z);
			}
		}
		for (Street &s : streets) {
			if (!s.used) {
				continue;
			}
			const int pieces = std::max(2, int(s.length / 15.0f + 0.5f));
			s.points.push_back(s.a);
			for (int k = 1; k < pieces; ++k) {
				const float t = s.length * float(k) / float(pieces);
				s.points.push_back(int(heights.size()));
				heights.push_back(calm(corners[std::size_t(s.a)].x + s.x * t, corners[std::size_t(s.a)].z + s.z * t));
			}
			s.points.push_back(s.b);
			for (std::size_t k = 1; k < s.points.size(); ++k) {
				links.push_back({ s.points[k - 1], s.points[k], s.length / float(pieces) });
			}
		}
		std::vector<float> pull(heights.size()), count(heights.size());
		for (int pass = 0; pass < 3; ++pass) {
			std::fill(pull.begin(), pull.end(), 0.0f);
			std::fill(count.begin(), count.end(), 0.0f);
			for (const Link &l : links) {
				pull[std::size_t(l.a)] += heights[std::size_t(l.b)];
				pull[std::size_t(l.b)] += heights[std::size_t(l.a)];
				count[std::size_t(l.a)] += 1.0f;
				count[std::size_t(l.b)] += 1.0f;
			}
			for (std::size_t k = 0; k < heights.size(); ++k) {
				heights[k] = count[k] > 0.0f ? heights[k] * 0.5f + pull[k] / count[k] * 0.5f : heights[k];
			}
		}
		const float grade = village ? 0.15f : 0.12f;
		for (int pass = 0; pass < 40; ++pass) {
			bool good = true;
			for (const Link &l : links) {
				const float rise = heights[std::size_t(l.b)] - heights[std::size_t(l.a)], most = grade * l.length;
				const float over = rise > most ? rise - most : rise < -most ? rise + most : 0.0f;
				heights[std::size_t(l.a)] += over * 0.5f;
				heights[std::size_t(l.b)] -= over * 0.5f;
				good = good && std::fabs(over) < 0.03f;
			}
			if (good) {
				break;
			}
		}
		for (std::size_t k = 0; k < corners.size(); ++k) {
			corners[k].y = heights[k];
		}
	}

	float height_along(const Street &s, float t) const {
		const float at = std::clamp(t / s.length, 0.0f, 1.0f) * float(s.points.size() - 1);
		const std::size_t k = std::min(s.points.size() - 2, std::size_t(at));
		const float a = heights[std::size_t(s.points[k])], b = heights[std::size_t(s.points[k + 1])];
		return a + (b - a) * (at - float(k));
	}

	void lay_streets() {
		for (const Street &s : streets) {
			if (!s.used) {
				continue;
			}
			std::vector<WayPoint> points;
			const Corner &a = corners[std::size_t(s.a)];
			for (std::size_t k = 0; k < s.points.size(); ++k) {
				const float t = s.length * float(k) / float(s.points.size() - 1);
				points.push_back({ a.x + s.x * t, heights[std::size_t(s.points[k])], a.z + s.z * t });
			}
			d.way(s.kind, s.half, s.walk, points);
		}
		for (const Corner &c : corners) {
			if (c.away > 1e8f) {
				continue;
			}
			const Street *widest = nullptr;
			int used = 0;
			for (const int k : c.streets) {
				const Street &s = streets[std::size_t(k)];
				used += s.used ? 1 : 0;
				if (s.used && (widest == nullptr || s.half > widest->half)) {
					widest = &s;
				}
			}
			if (widest != nullptr) {
				d.patch(widest->kind, widest->half, c.x, c.y, c.z);
			}
		}
		for (const Exit &e : exits) {
			const Corner &c = corners[std::size_t(e.corner)];
			d.out.gates.push_back({ e.arrival.road, c.x, c.y, c.z, e.arrival.x, e.arrival.z });
			d.take({ c.x + e.arrival.x * 46.0f, c.z + e.arrival.z * 46.0f, e.arrival.x, e.arrival.z, 11.0f, 44.0f }); // it needs room to come in
			// Its name stands where the road comes in.
			const Street *s = c.back >= 0 ? &streets[std::size_t(c.back)] : nullptr;
			if (s != nullptr) {
				const float sign = s->a == e.corner ? 1.0f : -1.0f; // into the town
				const float ix = s->x * sign, iz = s->z * sign, aside = s->half + s->walk + 2.4f;
				const Drafter::Rect rect{ c.x + ix * 12.0f - iz * aside, c.z + iz * 12.0f + ix * aside, -ix, -iz, 1.6f, 0.4f };
				if (d.is_free(rect) && d.good_ground(rect, height_along(*s, sign > 0.0f ? 12.0f : s->length - 12.0f))) {
					d.take(rect);
					d.set(Kind::TownSign, rect.x, rect.z, rect.sin, rect.cos);
				}
			}
		}
	}

	// ---------------------------------------------------------------- buildings

	static float setback(Kind kind) {
		switch (kind) {
			case Kind::RowHouse: case Kind::ShopHouse: case Kind::DesertShop: case Kind::OfficeLow: case Kind::OfficeHigh: case Kind::OfficeTower:
			case Kind::ApartmentHouse: case Kind::CornerBuilding: case Kind::PublicHall:
				return 0.6f;
			case Kind::House: case Kind::Cottage: case Kind::StiltHouse: case Kind::LongHouse: case Kind::Shack:
				return 4.2f;
			default:
				return 2.0f;
		}
	}
	// Beside a street, `t` metres along it, looking at it. side: 1 = right of its way.
	int try_plot(const Street &s, float side, float t, Kind kind, float gap) {
		const Info &what = info(kind);
		const float nx = -s.z * side, nz = s.x * side; // away from the street
		const float out = s.half + s.walk + setback(kind) + what.depth * 0.5f;
		// Along a steep street one end of its front would hang in the air.
		if (std::fabs(height_along(s, t + what.width * 0.5f) - height_along(s, t - what.width * 0.5f)) > kSkirt * 0.6f) {
			return -1;
		}
		const Corner &a = corners[std::size_t(s.a)];
		return d.put(kind, a.x + s.x * t + nx * out, a.z + s.z * t + nz * out, -nx, -nz, height_along(s, t), gap);
	}
	// The best free plot for one building. `cost(street)`: the lower the better.
	template <typename Cost>
	int place(Kind kind, const Cost &cost, std::size_t most = 260) { // at how many streets it is tried
		std::vector<std::pair<float, int>> order;
		for (std::size_t k = 0; k < streets.size(); ++k) {
			if (streets[k].used) {
				order.push_back({ cost(streets[k]), int(k) });
			}
		}
		std::sort(order.begin(), order.end());
		const float half = info(kind).width * 0.5f;
		for (std::size_t k = 0; k < std::min(order.size(), most); ++k) {
			const Street &s = streets[std::size_t(order[k].second)];
			for (const float share : { 0.5f, 0.3f, 0.7f }) {
				for (const float side : { 1.0f, -1.0f }) {
					const float t = s.length * share;
					if (t > half * 0.6f && t < s.length - half * 0.6f) {
						const int made = try_plot(s, side, t, kind, 1.0f);
						if (made >= 0) {
							return made;
						}
					}
				}
			}
		}
		return -1;
	}
	int place_at(Kind kind, float share) { // so far from the middle, 0..1
		const float want = share * reached, was = d.steepest;
		const auto cost = [want](const Street &s) { return std::fabs(s.middle - want) - (s.main ? 40.0f : 0.0f); };
		d.steepest = 0.9f; // the large ones on level plots, as long as there are any
		int made = place(kind, cost);
		d.steepest = was;
		return made >= 0 ? made : place(kind, cost);
	}
	void place_together(const std::vector<Kind> &kinds, float share, float toward_x = 0.0f, float toward_z = 0.0f) {
		float x = 0.0f, z = 0.0f;
		bool first = true;
		for (const Kind kind : kinds) {
			const float want = share * reached;
			const int made = first ? place(kind, [&](const Street &s) {
				const Corner &a = corners[std::size_t(s.a)];
				return std::fabs(s.middle - want) - 0.6f * (a.x * toward_x + a.z * toward_z);
			})
								   : place(kind, [&](const Street &s) {
				const Corner &a = corners[std::size_t(s.a)];
				const float dx = a.x + s.x * s.length * 0.5f - x, dz = a.z + s.z * s.length * 0.5f - z;
				return std::sqrt(dx * dx + dz * dz);
			});
			if (made >= 0 && first) {
				x = d.out.structures[std::size_t(made)].x, z = d.out.structures[std::size_t(made)].z;
				first = false;
			}
		}
	}

	void place_public() {
		const bool wet = d.region == Region::Rainforest, dry_land = d.region == Region::Desert;
		if (hamlet) {
			return;
		}
		if (village) {
			if (plan.population > 700.0f) {
				place_at(wet ? Kind::LongHouse : Kind::BellTower, 0.0f);
			}
			place_at(dry_land ? Kind::DesertShop : Kind::ShopHouse, 0.1f);
			if (d.rng.uniform() < 0.6f) {
				place_at(Kind::Workshop, 0.5f);
			}
			if (plan.population > 1200.0f && !plan.arrivals.empty() && plan.arrivals.front().kind != WayKind::Track) {
				place_at(Kind::FillingStation, 0.8f);
			}
			if (d.rng.uniform() < 0.4f) {
				place_at(Kind::WaterTower, 0.9f);
			}
			return;
		}
		const Kind hall = wet && !big ? Kind::LongHouse : Kind::TownHall;
		int made = place_at(hall, 0.0f);
		if (made < 0) { // a city has one, wherever there is room for it
			const float was = d.steepest;
			d.steepest *= 2.0f;
			made = place(hall, [](const Street &s) { return s.middle; }, streets.size());
			d.steepest = was;
		}
		if (made >= 0) { // with some open ground around it: what stands higher or lower keeps its distance
			const Placed &p = d.out.structures[std::size_t(made)];
			Drafter::Rect around = Drafter::rect_of(info(hall), p.x, p.z, p.sin, p.cos);
			around.half_x += 5.0f, around.half_z += 5.0f;
			d.take(around);
		}
		place_at(Kind::BellTower, 0.06f);
		place_at(Kind::MarketHall, 0.1f);
		if (big || plan.population > 5000.0f) {
			place_at(Kind::PublicHall, 0.15f);
			place_at(Kind::Hospital, 0.45f);
			place_at(Kind::Exchange, 0.2f);
		}
		const int parts = plan.kind == SettlementKind::Capital ? 4 : big ? 3 : 1;
		for (int i = 0; i < parts; ++i) {
			const float around = parts == 1 ? 0.35f : 0.3f + 0.18f * float(i);
			place_at(Kind::FireStation, around);
			place_at(Kind::WaterTower, 0.85f);
			place_at(Kind::Substation, 0.9f);
			place_at(Kind::FillingStation, 0.5f + 0.12f * float(i));
			if (i > 0) {
				place_at(Kind::MarketHall, around + 0.15f);
				place_at(Kind::BellTower, around + 0.2f);
			}
		}
		if (big || d.rng.uniform() < 0.4f) { // a garrison
			place_together({ Kind::MotorPool, Kind::Barracks, Kind::Barracks, Kind::Barracks }, 0.92f);
		}
	}

	void place_sites() {
		const float n = float(1 + int(big));
		for (const SiteKind site : plan.sites) {
			std::vector<Kind> kinds;
			switch (site) {
				case SiteKind::Dock: kinds = { Kind::Warehouse, Kind::Warehouse }; break;
				case SiteKind::Shipyard: kinds = { Kind::WorksHall, Kind::WorksHall, Kind::Warehouse }; break;
				case SiteKind::Factory: kinds = { Kind::WorksHall, Kind::WorksHall, Kind::Chimney, Kind::Warehouse, Kind::StorageTank }; break;
				case SiteKind::Steelworks: kinds = { Kind::BlastFurnace, Kind::WorksHall, Kind::WorksHall, Kind::Chimney, Kind::Chimney, Kind::Warehouse }; break;
				case SiteKind::Refinery: kinds = { Kind::RefineryColumns, Kind::RefineryColumns, Kind::StorageTank, Kind::StorageTank, Kind::StorageTank, Kind::StorageTank }; break;
				case SiteKind::RailYard: kinds = { Kind::Warehouse, Kind::Warehouse, Kind::Warehouse }; break;
				case SiteKind::PowerStation: kinds = { Kind::PowerStation, Kind::Substation, Kind::StorageTank }; break;
				case SiteKind::Research: kinds = { Kind::Hospital, Kind::OfficeLow, Kind::WorksHall }; break;
				default: continue;
			}
			if (big && site == SiteKind::Factory) {
				kinds.insert(kinds.end(), { Kind::WorksHall, Kind::WorksHall, Kind::Warehouse, Kind::Chimney });
			}
			const float tx = d.rng.range(-1.0f, 1.0f) / n;
			const float tz = d.rng.range(-1.0f, 1.0f) / n;
			place_together(kinds, site == SiteKind::Research ? 0.6f : 1.0f, tx, tz);
		}
	}

	// What stands at a place so far out (0 middle, 1 edge).
	Kind choose(float out) {
		const float luck = d.rng.uniform();
		if (d.region == Region::Desert) {
			if (village) {
				return out < 0.3f && luck < 0.2f ? Kind::DesertShop : Kind::DesertHouse;
			}
			return out < 0.35f ? (luck < 0.35f ? Kind::DesertShop : luck < 0.8f ? Kind::DesertBlock : big && luck > 0.9f ? Kind::OfficeLow : Kind::DesertHouse)
							   : luck < 0.25f * (1.0f - out) * 2.0f ? Kind::DesertBlock : Kind::DesertHouse;
		}
		if (d.region == Region::Rainforest) {
			if (!village && out < 0.25f && luck < 0.5f) {
				return Kind::ShopHouse;
			}
			return luck < 0.12f ? Kind::LongHouse : luck < 0.84f ? Kind::StiltHouse : Kind::Shack;
		}
		if (village) {
			if (out > 0.5f && luck < 0.16f) {
				return luck < 0.12f ? Kind::Barn : Kind::Silo;
			}
			return luck < 0.55f ? Kind::Cottage : luck < 0.94f ? Kind::House : Kind::Shack;
		}
		if (!big) {
			if (out < 0.24f) {
				return luck < 0.5f ? Kind::ShopHouse : luck < 0.95f ? Kind::RowHouse : plan.population > 9000.0f ? Kind::OfficeLow : Kind::ShopHouse;
			}
			if (out < 0.55f) {
				return luck < 0.45f ? Kind::RowHouse : luck < 0.52f ? Kind::ShopHouse : luck < 0.85f ? Kind::House : Kind::Cottage;
			}
			return luck < 0.55f ? Kind::House : luck < 0.95f ? Kind::Cottage : Kind::Workshop;
		}
		const bool capital = plan.kind == SettlementKind::Capital && plan.population > 60000.0f;
		if (out < 0.16f) {
			return luck < 0.18f ? (capital ? Kind::OfficeTower : Kind::OfficeHigh) : luck < 0.5f ? Kind::OfficeHigh : luck < 0.75f ? Kind::OfficeLow : Kind::ShopHouse;
		}
		if (out < 0.36f) {
			return luck < 0.14f ? Kind::OfficeLow : luck < 0.55f ? Kind::ApartmentHouse : luck < 0.78f ? Kind::ShopHouse : Kind::RowHouse;
		}
		if (out < 0.62f) {
			return luck < 0.2f ? Kind::ApartmentHouse : luck < 0.3f ? Kind::ShopHouse : luck < 0.85f ? Kind::RowHouse : Kind::House;
		}
		return luck < 0.22f ? Kind::RowHouse : luck < 0.68f ? Kind::House : luck < 0.98f ? Kind::Cottage : Kind::Workshop;
	}
	static Kind smaller(Kind kind) {
		switch (kind) {
			case Kind::OfficeTower: case Kind::OfficeHigh: return Kind::OfficeLow;
			case Kind::OfficeLow: return Kind::ApartmentHouse;
			case Kind::ApartmentHouse: return Kind::RowHouse;
			case Kind::ShopHouse: return Kind::RowHouse;
			case Kind::House: case Kind::Barn: case Kind::Silo: return Kind::Cottage;
			case Kind::DesertBlock: case Kind::DesertShop: return Kind::DesertHouse;
			case Kind::LongHouse: return Kind::StiltHouse;
			case Kind::StiltHouse: case Kind::Workshop: return Kind::Shack;
			default: return Kind::Count;
		}
	}

	void fill() {
		std::vector<std::pair<float, int>> order;
		for (std::size_t k = 0; k < streets.size(); ++k) {
			if (streets[k].used) {
				order.push_back({ streets[k].middle, int(k) });
			}
		}
		std::sort(order.begin(), order.end());
		const float fullness = hamlet ? 0.62f : village ? 0.74f : 0.95f;
		for (const auto &[middle, k] : order) {
			const Street &s = streets[std::size_t(k)];
			const float out = middle / std::max(reached, plan.radius * 0.5f);
			if (big && out < 0.5f) { // where two streets meet
				for (const float side : { 1.0f, -1.0f }) {
					if (d.rng.uniform() < 0.4f && d.region == Region::Temperate) {
						const Info &what = info(Kind::CornerBuilding);
						// Its round corner looks at the crossing: its front at this street, its right side at the other.
						if (side > 0.0f) {
							try_plot(s, side, s.half + s.walk + 1.2f + what.width * 0.5f, Kind::CornerBuilding, 0.3f);
						} else {
							try_plot(s, side, s.length - s.half - s.walk - 1.2f - what.width * 0.5f, Kind::CornerBuilding, 0.3f);
						}
					}
				}
			}
			for (const float side : { 1.0f, -1.0f }) {
				float t = s.half + s.walk + 1.5f;
				while (t < s.length - 8.0f) {
					const bool empty = d.rng.uniform() > fullness - (out > 0.8f ? 0.15f : 0.0f);
					Kind kind = choose(out);
					const float gap = kind == Kind::RowHouse || (kind == Kind::ShopHouse && big) ? 0.02f : d.rng.range(0.8f, village ? 9.0f : 3.0f);
					if (empty) {
						t += 12.0f;
						continue;
					}
					int made = -1;
					for (; kind != Kind::Count; kind = smaller(kind)) {
						const float wide = info(kind).width;
						if (t + wide > s.length - 3.0f) {
							continue;
						}
						made = try_plot(s, side, t + wide * 0.5f, kind, -0.05f);
						if (made >= 0) {
							if ((kind == Kind::House || kind == Kind::Cottage) && (village || out > 0.6f) && d.rng.uniform() < 0.4f) {
								fence(s, side, t, wide);
							}
							t += wide + gap;
							break;
						}
					}
					if (made < 0) {
						t += 7.0f;
					}
				}
			}
		}
	}

	// Along the front of a plot, with a way in before the door.
	void fence(const Street &s, float side, float t, float wide) {
		const Kind kind = d.land.spot(corners[std::size_t(s.a)].x, corners[std::size_t(s.a)].z).height > 120.0f ? Kind::FieldWall : Kind::Fence;
		const float nx = -s.z * side, nz = s.x * side, out = s.half + s.walk + 1.1f;
		const Corner &a = corners[std::size_t(s.a)];
		for (const float off : { -wide * 0.5f + 1.2f, wide * 0.5f - 1.2f }) {
			const float at = t + wide * 0.5f + off;
			d.set(kind, a.x + s.x * at + nx * out, a.z + s.z * at + nz * out, -nx, -nz);
		}
	}

	void light() {
		for (const Street &s : streets) {
			if (!s.used || (village && !s.main) || (!big && !village && !s.main && s.middle > plan.radius * 0.5f)) {
				continue;
			}
			const float apart = village ? 52.0f : s.main ? 30.0f : 42.0f;
			const int count = int((s.length - 16.0f) / apart) + 1;
			const Corner &a = corners[std::size_t(s.a)];
			for (int k = 0; k < count; ++k) {
				const float t = s.length * (float(k) + 0.5f) / float(count), side = (k + s.a) % 2 == 0 ? 1.0f : -1.0f;
				const float nx = -s.z * side, nz = s.x * side, out = s.half + (s.walk > 0.0f ? 0.5f : 1.0f);
				d.set(Kind::StreetLamp, a.x + s.x * t + nx * out, a.z + s.z * t + nz * out, -nx, -nz);
			}
		}
	}

	// From the beach out to where a boat floats, in as many equal pieces as that takes. The way out is (dx, dz).
	bool jetty(float x, float z, float dx, float dz) {
		constexpr float kDeck = 1.35f, kDeepEnough = -1.2f;
		constexpr int kMostPieces = 5;
		const float length = info(Kind::Jetty).depth;
		float start = 0.0f; // from the waterline back to where its deck meets the sand
		while (d.land.height(x - dx * start, z - dz * start) < kDeck - 0.15f) {
			start += 2.0f;
			if (start > 50.0f) {
				return false;
			}
		}
		if (d.land.height(x - dx * start, z - dz * start) > kDeck + 1.2f) {
			return false; // a cliff
		}
		int pieces = 1;
		while (d.land.height(x + dx * (length * float(pieces) - start), z + dz * (length * float(pieces) - start)) > kDeepEnough) {
			if (++pieces > kMostPieces) {
				return false;
			}
		}
		const float middle = 0.5f * length * float(pieces) - start;
		const Drafter::Rect whole{ x + dx * middle, z + dz * middle, dx, dz, 2.2f, 0.5f * length * float(pieces) };
		if (!d.is_free(whole, 14.0f)) {
			return false;
		}
		d.take(whole);
		for (int k = 0; k < pieces; ++k) {
			const float at = length * (float(k) + 0.5f) - start;
			Placed p;
			p.x = x + dx * at, p.z = z + dz * at, p.y = kDeck, p.sin = dx, p.cos = dz;
			p.kind = Kind::Jetty;
			p.row = std::uint8_t(palette_row(d.builder, d.region, 0));
			p.nation = std::uint8_t(d.nation);
			d.out.structures.push_back(p);
		}
		return true;
	}

	// Jetties and cranes at a port's water, or defenses on the beach before it.
	void shore() {
		if (plan.port) {
			int cranes = 0, jetties = 0;
			const int most_cranes = std::count(plan.sites.begin(), plan.sites.end(), SiteKind::Dock) > 0 ? 3 : 0;
			struct Hit {
				float away, x, z, dx, dz;
			};
			std::vector<Hit> hits;
			for (int k = 0; k < 48; ++k) { // around a square, all ways
				const float u = float(k % 12) / 6.0f - 1.0f;
				float dx = k / 12 == 0 ? u : k / 12 == 1 ? 1.0f : k / 12 == 2 ? -u : -1.0f;
				float dz = k / 12 == 0 ? -1.0f : k / 12 == 1 ? u : k / 12 == 2 ? 1.0f : -u;
				const float length = std::sqrt(dx * dx + dz * dz);
				dx /= length, dz /= length;
				for (float away = 20.0f; away < reached + 420.0f; away += d.land.step()) {
					if (d.land.height(dx * away, dz * away) < 0.0f) {
						// Where the water begins, to the metre.
						float dry_at = away - d.land.step(), wet_at = away;
						for (int pass = 0; pass < 4; ++pass) {
							const float half = 0.5f * (dry_at + wet_at);
							(d.land.height(dx * half, dz * half) < 0.0f ? wet_at : dry_at) = half;
						}
						hits.push_back({ wet_at, dx * wet_at, dz * wet_at, dx, dz });
						break;
					}
				}
			}
			std::sort(hits.begin(), hits.end(), [](const Hit &a, const Hit &b) { return a.away < b.away; });
			for (const Hit &hit : hits) {
				if (jetties < (big ? 6 : 3) && jetty(hit.x, hit.z, hit.dx, hit.dz)) {
					++jetties;
				}
				if (cranes < most_cranes) {
					const float was = d.lowest, steep = d.steepest;
					d.lowest = 1.4f, d.steepest = 3.0f; // on a quay of its own
					for (const float back : { 16.0f, 24.0f, 34.0f, 46.0f }) {
						const float x = hit.x - hit.dx * back, z = hit.z - hit.dz * back;
						if (d.put(Kind::HarborCrane, x, z, hit.dx, hit.dz, d.land.height(x, z), 2.0f) >= 0) {
							++cranes;
							break;
						}
					}
					d.lowest = was, d.steepest = steep;
				}
			}
			if (big) { // a light to find the harbour by
				for (const Hit &hit : hits) {
					const float x = hit.x - hit.dx * 20.0f, z = hit.z - hit.dz * 20.0f;
					if (d.put(Kind::Lighthouse, x, z, -hit.dx, -hit.dz, d.land.height(x, z), 2.0f) >= 0) {
						break;
					}
				}
			}
		}
		if (plan.at_war) {
			lay_beach(d, reached + 500.0f, big ? 700.0f : 420.0f);
		}
	}
};

} // namespace

void lay_town(Drafter &d, const TownPlan &plan) { Town(d, plan).lay(); }

} // namespace unp::structures
