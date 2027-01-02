#include "core/structures/structure_plan.h"

#include "core/worldgen/net.h"
#include "core/worldgen/parallel.h"
#include "core/worldgen/world_map.h"

#include <algorithm>
#include <atomic>
#include <cmath>

namespace unp::structures {

using namespace worldgen;

namespace {
constexpr float kRoadPiece = 5000.0f;  // metres: longer roads are laid in pieces, so each is quickly worked out
constexpr float kFrontPiece = 900.0f;
constexpr float kSettleSite = 900.0f; // how far from where the map puts them places may look for good ground
float settle_town(float radius, bool port) { return std::min(160.0f + 0.4f * radius, 1200.0f) + (port ? 1100.0f : 0.0f); }
} // namespace

struct StructurePlan::Source {
	std::uint64_t seed = 0;
	// Roads that end here (Town, Site): their number (place) and which way each leaves, on the map.
	std::vector<Arrival> arrivals;
	std::vector<SiteKind> sites;       // Town: its works
	// Road: what is at its ends. A place, or a point.
	WayKind way = WayKind::Track;
	int from = -1, to = -1;            // places, or -1
	double ends[4] = {};               // x, z of each that is a point
	bool crossing[2] = { false, false };
	std::vector<float> by;             // from the road's middle
	FrontPlan front{};
};

StructurePlan::~StructurePlan() = default;

StructurePlan::StructurePlan(const WorldMap &map, const WorldSurface &surface) :
		m_surface(surface), m_size(map.side()), m_seed(map.settings().seed), m_politics(map.politics()) {
	m_politics.areas.clear();
	if (m_politics.nations.size() > 1) {
		for (std::size_t i = 0; i < m_politics.settlements.size(); ++i) {
			add_town(int(i));
		}
		settle_towns();
		m_site_place.assign(m_politics.sites.size(), 0xffffffffu);
		for (std::size_t i = 0; i < m_politics.sites.size(); ++i) {
			const SiteKind kind = SiteKind(m_politics.sites[i].kind);
			if (kind == SiteKind::Airfield || kind == SiteKind::Mine || kind == SiteKind::OilField) {
				add_site(int(i));
			} else if (m_politics.sites[i].settlement >= 0) {
				m_sources[m_town_place[std::size_t(m_politics.sites[i].settlement)]].sites.push_back(kind);
			}
		}
		add_roads();
		add_fronts();
	}
	m_slots = std::make_unique<Slot[]>(m_places.size());
	for (std::size_t i = 0; i < m_places.size(); ++i) {
		enter(std::uint32_t(i));
	}
}

int StructurePlan::builder(int nation) const { return builder_of(nation, m_politics.nations[std::size_t(nation)].great); }

void StructurePlan::add_town(int settlement) {
	const Settlement &s = m_politics.settlements[std::size_t(settlement)];
	Place p;
	p.kind = PlaceKind::Town;
	p.x = double(s.x_km) * 1000.0, p.z = double(s.y_km) * 1000.0;
	p.settlement = settlement;
	p.radius = s.radius_km * 1000.0f;
	p.town_x = p.x, p.town_z = p.z;
	p.nation = s.nation;
	m_town_place.push_back(std::uint32_t(m_places.size()));
	m_places.push_back(p);
	m_sources.emplace_back();
	m_sources.back().seed = (std::uint64_t(s.seed) << 20) ^ m_seed;
}

// Before the roads and everything else that goes by where the towns are.
void StructurePlan::settle_towns() {
	parallel_rows(int(m_town_place.size()), [this](int begin, int end) {
		for (int i = begin; i < end; ++i) {
			Place &p = m_places[m_town_place[std::size_t(i)]];
			const Settlement &s = m_politics.settlements[std::size_t(p.settlement)];
			const bool port = (s.flags & kPort) != 0;
			const Wants wants = port ? Wants::Sea : s.kind <= std::uint8_t(SettlementKind::Town) ? Wants::Water : Wants::Room;
			constexpr float kPoor = 45.0f; // in a lake, or on a mountainside: worth looking further away
			const float around = settle_town(p.radius, port);
			const float found = settle(p.x, p.z, around, p.radius, wants, p.town_x, p.town_z);
			if (found > kPoor) {
				double x, z;
				if (settle(p.x, p.z, std::max(around * 3.0f, 1200.0f), p.radius, wants, x, z, 3) < found) {
					p.town_x = x, p.town_z = z;
				}
			}
		}
	});
	// Two that looked for the same good ground: the smaller one looks again, where the other leaves room.
	std::vector<std::uint32_t> order = m_town_place;
	std::sort(order.begin(), order.end(), [this](std::uint32_t a, std::uint32_t b) { return m_places[a].radius != m_places[b].radius ? m_places[a].radius > m_places[b].radius : a < b; });
	const auto crowded = [&](std::size_t upto, double x, double z, float radius) {
		float most = 0.0f; // metres one is too close
		for (std::size_t k = 0; k < upto; ++k) {
			const Place &o = m_places[order[k]];
			double ox = o.town_x, oz = o.town_z;
			nearest_copy(ox, oz, x, z, m_size);
			most = std::max(most, 1.5f * (o.radius + radius) - float(std::sqrt((ox - x) * (ox - x) + (oz - z) * (oz - z))));
		}
		return most;
	};
	for (std::size_t k = 0; k < order.size(); ++k) {
		Place &p = m_places[order[k]];
		const float too_close = crowded(k, p.town_x, p.town_z, p.radius);
		if (too_close <= 0.0f) {
			continue;
		}
		const bool port = (m_politics.settlements[std::size_t(p.settlement)].flags & kPort) != 0;
		double best_x = p.town_x, best_z = p.town_z;
		float best = too_close * 0.5f + 60.0f;
		const float around = std::max(1500.0f, settle_town(p.radius, false) * 2.0f);
		struct Try {
			float score = 1e30f;
			double x = 0.0, z = 0.0;
		} tries[49];
		parallel_rows(49, [&](int begin, int end) {
			for (int t = begin; t < end; ++t) {
				const int i = t % 7 - 3, j = t / 7 - 3;
				Try &one = tries[t];
				one.x = p.x + double(around * float(i) / 3.0f), one.z = p.z + double(around * float(j) / 3.0f);
				const float there = crowded(k, one.x, one.z, p.radius);
				if (there < too_close) {
					one.score = settle(one.x, one.z, 0.0f, p.radius, port ? Wants::Sea : Wants::Room, one.x, one.z, 0) + 0.5f * there + 2.0f * std::sqrt(float(i * i + j * j));
				}
			}
		});
		for (const Try &one : tries) {
			if (one.score < best) {
				best = one.score, best_x = one.x, best_z = one.z;
			}
		}
		p.town_x = best_x, p.town_z = best_z;
	}
	for (const std::uint32_t place : m_town_place) {
		Place &p = m_places[place];
		const Settlement &s = m_politics.settlements[std::size_t(p.settlement)];
		const bool port = (s.flags & kPort) != 0;
		const bool defended = m_politics.nations[s.nation].side != 0 && s.kind != std::uint8_t(SettlementKind::Village);
		p.reach = float(std::max(std::fabs(p.town_x - p.x), std::fabs(p.town_z - p.z))) + p.radius * 1.62f + 140.0f + (port || defended ? 1300.0f : 0.0f);
	}
}

void StructurePlan::add_site(int site) {
	const Site &s = m_politics.sites[std::size_t(site)];
	Place p;
	p.kind = PlaceKind::Site;
	p.x = double(s.x_km) * 1000.0, p.z = double(s.y_km) * 1000.0;
	p.reach = kSettleSite + 700.0f;
	p.site = site;
	p.nation = s.nation;
	m_site_place[std::size_t(site)] = std::uint32_t(m_places.size());
	m_places.push_back(p);
	m_sources.emplace_back();
	m_sources.back().seed = m_seed * 31u + std::uint64_t(site) * 7919u;
}

void StructurePlan::add_roads() {
	struct Line {
		WayKind way;
		int from, to;       // places or -1
		std::vector<double> points;
		bool crossing[2];
	};
	std::vector<Line> lines;
	for (const Route &r : m_politics.routes) {
		if (r.from < 0 || r.to < 0) {
			continue;
		}
		Line line;
		line.way = r.kind == std::uint8_t(RouteKind::Road) ? WayKind::Street : WayKind::Track;
		const Crossing &a = m_politics.crossings[std::size_t(r.from)], &b = m_politics.crossings[std::size_t(r.to)];
		line.from = a.settlement >= 0 ? int(m_town_place[std::size_t(a.settlement)]) : -1;
		line.to = b.settlement >= 0 ? int(m_town_place[std::size_t(b.settlement)]) : -1;
		line.crossing[0] = line.from < 0, line.crossing[1] = line.to < 0;
		for (const float v : r.points) {
			line.points.push_back(double(v) * 1000.0);
		}
		lines.push_back(std::move(line));
	}
	// Airfields, mines and oil fields: a road to the nearest settlement of the same nation.
	for (std::size_t i = 0; i < m_politics.sites.size(); ++i) {
		if (m_site_place[i] == 0xffffffffu) {
			continue;
		}
		const Place &site = m_places[m_site_place[i]];
		int nearest = m_politics.sites[i].settlement;
		double best = 30000.0 * 30000.0;
		for (std::size_t k = 0; k < m_politics.settlements.size() && m_politics.sites[i].settlement < 0; ++k) {
			const Place &town = m_places[m_town_place[k]];
			const double away = (town.x - site.x) * (town.x - site.x) + (town.z - site.z) * (town.z - site.z);
			if (town.nation == site.nation && away < best) {
				best = away;
				nearest = int(k);
			}
		}
		if (nearest >= 0) {
			const Place &town = m_places[m_town_place[std::size_t(nearest)]];
			lines.push_back({ SiteKind(m_politics.sites[i].kind) == SiteKind::Airfield ? WayKind::Street : WayKind::Track, int(m_site_place[i]), int(m_town_place[std::size_t(nearest)]), { site.x, site.z, town.x, town.z }, { false, false } });
		}
	}
	for (const Line &line : lines) {
		const std::size_t points = line.points.size() / 2;
		double total = 0.0;
		const auto length = [&](std::size_t k) { // from point k to the next
			const double dx = line.points[k * 2 + 2] - line.points[k * 2], dz = line.points[k * 2 + 3] - line.points[k * 2 + 1];
			return std::sqrt(dx * dx + dz * dz);
		};
		for (std::size_t k = 0; k + 1 < points; ++k) {
			total += length(k);
		}
		if (total < 1.0) {
			continue;
		}
		const auto leaves = [&](int place, bool start, std::uint32_t road) {
			if (place < 0) {
				return;
			}
			const std::size_t a = start ? 0 : points - 1, b = start ? 1 : points - 2;
			const double dx = line.points[b * 2] - line.points[a * 2], dz = line.points[b * 2 + 1] - line.points[a * 2 + 1], far = std::max(1.0, std::sqrt(dx * dx + dz * dz));
			m_sources[std::size_t(place)].arrivals.push_back({ int(road), float(dx / far), float(dz / far), line.way });
		};
		const int pieces = std::max(1, int(total / double(kRoadPiece) + 0.5));
		const auto point_at = [&](double want, double &x, double &z) {
			std::size_t k = 0;
			double gone = 0.0;
			while (k + 2 < points && gone + length(k) < want) {
				gone += length(k);
				++k;
			}
			const double t = std::clamp((want - gone) / std::max(1.0, length(k)), 0.0, 1.0);
			x = line.points[k * 2] + (line.points[k * 2 + 2] - line.points[k * 2]) * t;
			z = line.points[k * 2 + 1] + (line.points[k * 2 + 3] - line.points[k * 2 + 1]) * t;
		};
		for (int i = 0; i < pieces; ++i) {
			const std::uint32_t number = std::uint32_t(m_places.size());
			const double from = total * double(i) / double(pieces), to = total * double(i + 1) / double(pieces);
			Source source;
			source.way = line.way;
			source.from = i == 0 ? line.from : -1;
			source.to = i + 1 == pieces ? line.to : -1;
			source.crossing[0] = i == 0 && line.crossing[0];
			source.crossing[1] = i + 1 == pieces && line.crossing[1];
			point_at(from, source.ends[0], source.ends[1]);
			point_at(to, source.ends[2], source.ends[3]);
			double x0 = std::min(source.ends[0], source.ends[2]), x1 = std::max(source.ends[0], source.ends[2]);
			double z0 = std::min(source.ends[1], source.ends[3]), z1 = std::max(source.ends[1], source.ends[3]);
			std::vector<double> by;
			double gone = 0.0;
			for (std::size_t k = 0; k + 1 < points; ++k) {
				gone += length(k);
				if (gone > from + 1.0 && gone < to - 1.0) {
					const double x = line.points[k * 2 + 2], z = line.points[k * 2 + 3];
					by.insert(by.end(), { x, z });
					x0 = std::min(x0, x), x1 = std::max(x1, x), z0 = std::min(z0, z), z1 = std::max(z1, z);
				}
			}
			Place p;
			p.kind = PlaceKind::Road;
			p.x = (x0 + x1) * 0.5, p.z = (z0 + z1) * 0.5;
			p.nation = line.from >= 0 ? m_places[std::size_t(line.from)].nation : line.to >= 0 ? m_places[std::size_t(line.to)].nation : 0;
			if (p.nation == 0) {
				double nearest = 1e30;
				for (const Settlement &s : m_politics.settlements) {
					const double dx = double(s.x_km) * 1000.0 - p.x, dz = double(s.y_km) * 1000.0 - p.z;
					if (dx * dx + dz * dz < nearest) {
						nearest = dx * dx + dz * dz;
						p.nation = s.nation;
					}
				}
			}
			p.reach = float(std::max(x1 - x0, z1 - z0) * 0.5) + 1400.0f;
			for (const int end : { source.from, source.to }) { // the gate may be on a town's far side
				if (end >= 0) {
					p.reach = std::max(p.reach, float(std::max(std::fabs(m_places[std::size_t(end)].x - p.x), std::fabs(m_places[std::size_t(end)].z - p.z))) + m_places[std::size_t(end)].reach);
				}
			}
			for (std::size_t k = 0; k < by.size(); k += 2) {
				source.by.insert(source.by.end(), { float(by[k] - p.x), float(by[k + 1] - p.z) });
			}
			source.seed = m_seed * 131u + number * 104729u;
			m_places.push_back(p);
			m_sources.push_back(std::move(source));
			if (i == 0) {
				leaves(line.from, true, number);
			}
			if (i + 1 == pieces) {
				leaves(line.to, false, number);
			}
		}
	}
}

void StructurePlan::add_fronts() {
	for (const Front &f : m_politics.fronts) {
		for (std::size_t k = 0; k + 3 < f.lines.size(); k += 4) {
			const double x0 = double(f.lines[k]) * 1000.0, z0 = double(f.lines[k + 1]) * 1000.0, x1 = double(f.lines[k + 2]) * 1000.0, z1 = double(f.lines[k + 3]) * 1000.0;
			const double length = std::sqrt((x1 - x0) * (x1 - x0) + (z1 - z0) * (z1 - z0));
			const int pieces = std::clamp(int(length / double(kFrontPiece) + 0.5), 1, 24);
			for (int i = 0; i < pieces; ++i) {
				const double a = double(i) / pieces, b = double(i + 1) / pieces;
				Place p;
				p.kind = PlaceKind::Front;
				p.x = x0 + (x1 - x0) * (a + b) * 0.5, p.z = z0 + (z1 - z0) * (a + b) * 0.5;
				p.reach = float(length / pieces) * 0.5f + 460.0f;
				p.nation = f.a;
				Source source;
				source.seed = m_seed * 17u + std::uint64_t(m_places.size()) * 15485863u;
				source.front = { float(x0 + (x1 - x0) * a - p.x), float(z0 + (z1 - z0) * a - p.z), float(x0 + (x1 - x0) * b - p.x), float(z0 + (z1 - z0) * b - p.z),
					{ f.a, f.b }, { builder(f.a), builder(f.b) } };
				m_places.push_back(p);
				m_sources.push_back(std::move(source));
			}
		}
	}
}

void StructurePlan::enter(std::uint32_t place) {
	const Place &p = m_places[place];
	const std::int64_t count = std::int64_t(std::ceil(m_size / kSquare)) + 2;
	// Its square, a little larger; past an edge of the map the world goes on from there.
	for (std::int64_t j = std::int64_t(std::floor((p.z - p.reach) / kSquare)); j <= std::int64_t(std::floor((p.z + p.reach) / kSquare)); ++j) {
		for (std::int64_t i = std::int64_t(std::floor((p.x - p.reach) / kSquare)); i <= std::int64_t(std::floor((p.x + p.reach) / kSquare)); ++i) {
			const auto put = [&](std::int64_t x, std::int64_t z) {
				std::vector<std::uint32_t> &list = m_squares[key(x, z)];
				if (list.empty() || list.back() != place) {
					list.push_back(place);
				}
			};
			const double x0 = double(i) * kSquare, z0 = double(j) * kSquare;
			if (std::fabs(x0 + kSquare * 0.5) + kSquare < m_size * 0.5 && std::fabs(z0 + kSquare * 0.5) + kSquare < m_size * 0.5) {
				put(i, j);
				continue;
			}
			if (count > 0) { // its corners come out in up to four squares of the map
				for (const double dx : { 1.0, kSquare * 0.5, kSquare - 1.0 }) {
					for (const double dz : { 1.0, kSquare * 0.5, kSquare - 1.0 }) {
						double x = x0 + dx, z = z0 + dz;
						wrap_place(x, z, m_size);
						put(std::int64_t(std::floor(x / kSquare)), std::int64_t(std::floor(z / kSquare)));
					}
				}
			}
		}
	}
}

Region StructurePlan::region_at(double x, double z) const {
	const SurfacePoint p = m_surface.natural(x, z, 16.0);
	return p.desert * (1.0f - p.oasis) > 0.5f ? Region::Desert : p.rainforest > 0.5f ? Region::Rainforest : Region::Temperate;
}

float StructurePlan::settle(double x, double z, float around, float radius, Wants wants, double &out_x, double &out_z, int tries) const {
	float best = 1e30f;
	out_x = x, out_z = z;
	if (wants == Wants::Sea && tries > 0) { // on a large world the coast may be far away
		const float half = around + 0.84f * radius;
		bool sea = false;
		for (int k = 0; k < 49 && !sea; ++k) {
			sea = m_surface.natural(x + double(half * float(k % 7 - 3) / 3.0f), z + double(half * float(k / 7 - 3) / 3.0f), 16.0).height < 0.0f;
		}
		wants = sea ? wants : Wants::Water;
	}
	tries = wants == Wants::Sea && tries > 0 ? std::max(tries, 5) : tries;
	const float share = tries > 0 ? around / float(tries) : 0.0f;
	const float most_liked = wants == Wants::Water ? 5.0f : wants == Wants::Sea ? 56.0f : 0.0f;
	constexpr float kGood = 12.0f, kGoodPort = -42.0f; // level; level with the sea along a side
	constexpr int kFromMiddle[5] = { 0, -1, 1, -2, 2 }; // what matters most first: a bad place is soon given up
	const int side = 2 * tries + 1;
	// Ring by ring from the middle, until there is good ground.
	for (int ring = 0; ring <= tries; ++ring) {
		if (best < (wants == Wants::Sea ? kGoodPort : kGood)) {
			break;
		}
		for (int at = 0; at < side * side; ++at) {
			const int i = at % side - tries, j = at / side - tries;
			if (std::max(std::abs(i), std::abs(j)) != ring) {
				continue;
			}
			const double cx = x + double(share * float(i)), cz = z + double(share * float(j));
			float low = 1e9f, high = -1e9f, bad = 0.0f, near = 0.0f;
			int sea = 0;
			const auto lost = [&] { return (high - low) / std::max(60.0f, radius) * 60.0f + bad * 6.0f - most_liked >= best; };
			bool given_up = false;
			for (const int v : kFromMiddle) {
				for (const int u : kFromMiddle) {
					const SurfacePoint p = m_surface.natural(cx + double(radius * 0.42f * float(u)), cz + double(radius * 0.42f * float(v)), 16.0);
					const bool wet = p.water > kNoWater * 0.5f || p.height < 2.5f;
					const float middle = u * u + v * v <= 2 ? 3.0f : 1.0f;
					const bool outside = u * u + v * v > 2;
					if (wants == Wants::Sea && outside && p.height < 0.0f) {
						++sea; // the harbour; neither too little nor half the town
						continue;
					}
					bad += wet ? middle : 0.0f;
					bad += middle * 0.7f * std::max({ p.cliff, p.ice, p.volcanic, 0.4f * p.rock });
					near = wet && outside ? 1.0f : near;
					if (wants == Wants::NoHouses) {
						double sx = cx + double(radius * 0.42f * float(u)), sz = cz + double(radius * 0.42f * float(v));
						wrap_place(sx, sz, m_size);
						bad += 3.0f * settled(sx, sz, 0.35f); // its outline reaches further in places
					}
					low = std::min(low, p.height), high = std::max(high, p.height);
					if (lost()) {
						given_up = true;
						break;
					}
				}
				if (given_up) {
					break;
				}
			}
			if (given_up) {
				continue; // it can't become the best any more
			}
			// Level ground first; a little water close by is welcome.
			const float score = (high - low) / std::max(60.0f, radius) * 60.0f + bad * 6.0f - (wants == Wants::Water ? 5.0f * near : 0.0f) - (wants == Wants::Sea ? 14.0f * float(std::min(sea, 4)) - 8.0f * float(std::max(sea - 6, 0)) : 0.0f) + 0.8f * std::sqrt(float(i * i + j * j)) / float(std::max(tries, 1));
			if (score < best) {
				best = score;
				out_x = cx, out_z = cz;
			}
		}
	}
	return best;
}

const Layout &StructurePlan::layout(std::size_t i) const {
	Slot &slot = m_slots[i];
	if (!slot.done.load(std::memory_order_acquire)) {
		std::call_once(slot.once, [&] {
			auto made = std::make_unique<Layout>();
			lay(i, *made);
			slot.layout = std::move(made);
			slot.done.store(true, std::memory_order_release);
		});
	}
	return *slot.layout;
}

bool StructurePlan::is_laid_out(std::size_t i) const { return m_slots[i].done.load(std::memory_order_acquire); }

void StructurePlan::lay(std::size_t i, Layout &out) const {
	const Place &p = m_places[i];
	const Source &source = m_sources[i];
	out.x = p.x, out.z = p.z;
	float step = 12.0f;
	if (p.kind == PlaceKind::Town) {
		const Settlement &s = m_politics.settlements[std::size_t(p.settlement)];
		const float radius = s.radius_km * 1000.0f;
		out.x = p.town_x, out.z = p.town_z;
		step = radius > 900.0f ? 16.0f : 12.0f;
	} else if (p.kind == PlaceKind::Site) {
		settle(p.x, p.z, kSettleSite, SiteKind(m_politics.sites[std::size_t(p.site)].kind) == SiteKind::Airfield ? 380.0f : 120.0f, Wants::NoHouses, out.x, out.z);
	}
	// Small things are set on the corners of the ground's triangles: those must be the same for everyone.
	out.x = std::floor(out.x), out.z = std::floor(out.z);
	Land land(m_surface, out.x, out.z, step);
	Drafter d(out, land, source.seed);
	d.nation = p.nation;
	d.builder = builder(std::max<int>(p.nation, 1));
	d.region = out.region = region_at(out.x, out.z);
	// Towns and sites are laid out first, then the roads between them, then the fronts: each keeps off what was
	// there before it, and never waits for what comes later.
	const auto look_around = [&](PlaceKind last) {
		for (const Near &near : places_in(p.x - double(p.reach), p.z - double(p.reach), double(p.reach) * 2.0)) {
			if (m_places[near.place].kind <= last && near.place != i) {
				const Layout &other = layout(near.place);
				const double turn = near.turned ? -1.0 : 1.0;
				if (!other.structures.empty() || !other.ways.empty()) {
					d.others.push_back({ &other, float(near.x + (other.x - m_places[near.place].x) * turn - out.x), float(near.z + (other.z - m_places[near.place].z) * turn - out.z), float(turn) });
				}
			}
		}
	};
	switch (p.kind) {
		case PlaceKind::Town: {
			const Settlement &s = m_politics.settlements[std::size_t(p.settlement)];
			TownPlan plan;
			plan.kind = SettlementKind(s.kind);
			plan.population = s.population;
			plan.radius = s.radius_km * 1000.0f;
			plan.port = (s.flags & kPort) != 0;
			plan.at_war = m_politics.nations[s.nation].side != 0 && plan.kind != SettlementKind::Village;
			plan.arrivals = source.arrivals;
			plan.sites = source.sites;
			lay_town(d, plan);
			break;
		}
		case PlaceKind::Site: {
			SitePlan plan;
			plan.kind = SiteKind(m_politics.sites[std::size_t(p.site)].kind);
			plan.large = m_politics.nations[p.nation].great >= 0;
			plan.arrival.road = -1;
			if (!source.arrivals.empty()) {
				plan.arrival = source.arrivals.front();
			}
			look_around(PlaceKind::Town);
			lay_site(d, plan);
			break;
		}
		case PlaceKind::Road: {
			RoadPlan plan;
			plan.kind = source.way;
			const auto end = [&](int place, int k) {
				RoadEnd e;
				if (place >= 0) {
					const Layout &there = layout(std::size_t(place));
					e.x = float(there.x - out.x), e.z = float(there.z - out.z);
					for (const Layout::Gate &gate : there.gates) {
						if (gate.road == int(i)) {
							e.x = float(there.x + double(gate.x) - out.x), e.z = float(there.z + double(gate.z) - out.z);
							e.y = gate.y;
							e.fixed = true;
						}
					}
				} else {
					double x, z; // the same for each road that ends there
					x = source.ends[k * 2], z = source.ends[k * 2 + 1];
					wrap_place(x, z, m_size);
					const float around = settled(x, z) > 0.0f ? 800.0f : 260.0f; // never among houses
					settle(source.ends[k * 2], source.ends[k * 2 + 1], around, 60.0f, Wants::NoHouses, x, z);
					e.x = float(x - out.x), e.z = float(z - out.z);
					e.crossing = source.crossing[k];
				}
				return e;
			};
			plan.from = end(source.from, 0);
			plan.to = end(source.to, 1);
			if ((source.from >= 0 && !plan.from.fixed) || (source.to >= 0 && !plan.to.fixed)) {
				break; // nothing was built there: no road either
			}
			plan.by = source.by;
			for (const Near &near : places_in(p.x - double(p.reach), p.z - double(p.reach), double(p.reach) * 2.0)) {
				const Place &town = m_places[near.place];
				if (town.kind == PlaceKind::Road && near.place != i) {
					const Source &road = m_sources[near.place];
					const double turn = near.turned ? -1.0 : 1.0;
					std::vector<float> &line = plan.roads.emplace_back();
					const auto add = [&](double x, double z) { line.insert(line.end(), { float(near.x + x * turn - out.x), float(near.z + z * turn - out.z) }); };
					add(road.ends[0] - town.x, road.ends[1] - town.z);
					for (std::size_t k = 0; k + 1 < road.by.size(); k += 2) {
						add(double(road.by[k]), double(road.by[k + 1]));
					}
					add(road.ends[2] - town.x, road.ends[3] - town.z);
				}
				if (town.kind == PlaceKind::Town) {
					const double turn = near.turned ? -1.0 : 1.0;
					plan.around.push_back({ float(near.x + (town.town_x - town.x) * turn - out.x), float(near.z + (town.town_z - town.z) * turn - out.z), m_politics.settlements[std::size_t(town.settlement)].radius_km * 1000.0f });
				}
			}
			look_around(PlaceKind::Site);
			lay_road(d, plan);
			break;
		}
		case PlaceKind::Front:
			look_around(PlaceKind::Road);
			lay_front(d, source.front);
			break;
	}
	d.finish();
}

void StructurePlan::shape(double x, double z, SurfacePoint &point, bool trenches) const {
	const auto found = m_squares.find(key(std::int64_t(std::floor(x / kSquare)), std::int64_t(std::floor(z / kSquare))));
	if (found == m_squares.end()) {
		return;
	}
	Layout::Change change;
	for (const std::uint32_t i : found->second) {
		const Place &p = m_places[i];
		double px = x, pz = z;
		if (std::fabs(x - p.x) > double(p.reach) || std::fabs(z - p.z) > double(p.reach)) {
			nearest_copy(px, pz, p.x, p.z, m_size);
			if (std::fabs(px - p.x) > double(p.reach) || std::fabs(pz - p.z) > double(p.reach)) {
				continue;
			}
		}
		const Layout &l = layout(i);
		l.shape(float(px - l.x), float(pz - l.z), point.height, change);
	}
	change.dig = trenches ? change.dig : 0.0f;
	if (change.weight <= 0.0f && change.dig <= 0.0f && change.built <= 0.0f) {
		return;
	}
	// Water keeps its bed and banks.
	const bool under = point.water > kNoWater * 0.5f;
	const float firm = under ? 0.0f : 1.0f - smoothstep(0.1f, 0.6f, point.wet);
	point.height += (change.apply(point.height) - point.height) * firm;
	point.built = change.built * firm;
	point.rock *= 1.0f - point.built;
	point.cliff *= 1.0f - point.built;
}

float StructurePlan::settled(double x, double z, float beyond) const {
	const auto found = m_squares.find(key(std::int64_t(std::floor(x / kSquare)), std::int64_t(std::floor(z / kSquare))));
	float most = 0.0f;
	for (std::size_t k = 0; found != m_squares.end() && k < found->second.size(); ++k) {
		const std::uint32_t i = found->second[k];
		const Place &p = m_places[i];
		if (p.kind != PlaceKind::Town) {
			continue;
		}
		double px = x, pz = z;
		nearest_copy(px, pz, p.x, p.z, m_size);
		// Where it settled is known without laying it out.
		const float dx = float(px - p.town_x), dz = float(pz - p.town_z);
		const float away = std::sqrt(dx * dx + dz * dz) / p.radius;
		most = std::max(most, 1.0f - smoothstep(0.6f + beyond, 1.15f + beyond, away));
	}
	return most;
}

std::vector<StructurePlan::Near> StructurePlan::places_in(double x0, double z0, double side) const {
	std::vector<Near> out;
	std::vector<std::uint32_t> seen;
	const double mx = x0 + side * 0.5, mz = z0 + side * 0.5;
	for (double z = z0; z < z0 + side + kSquare; z += kSquare) {
		for (double x = x0; x < x0 + side + kSquare; x += kSquare) {
			double px = std::min(x, x0 + side), pz = std::min(z, z0 + side);
			wrap_place(px, pz, m_size);
			const auto found = m_squares.find(key(std::int64_t(std::floor(px / kSquare)), std::int64_t(std::floor(pz / kSquare))));
			if (found != m_squares.end()) {
				seen.insert(seen.end(), found->second.begin(), found->second.end());
			}
		}
	}
	std::sort(seen.begin(), seen.end());
	seen.erase(std::unique(seen.begin(), seen.end()), seen.end());
	for (const std::uint32_t i : seen) {
		const Place &p = m_places[i];
		Near near{ i, p.x, p.z, false };
		near.turned = nearest_copy(near.x, near.z, mx, mz, m_size);
		const double reach = double(p.reach) + side * 0.5;
		if (std::fabs(near.x - mx) < reach && std::fabs(near.z - mz) < reach) {
			out.push_back(near);
		}
	}
	return out;
}

void StructurePlan::in_square(double x0, double z0, double side, std::vector<Standing> &out, bool wait) const {
	for (const Near &near : places_in(x0, z0, side)) {
		if (!wait && !is_laid_out(near.place)) {
			continue;
		}
		const Layout &l = layout(near.place);
		// Where its middle settled, on the plane.
		const double turn = near.turned ? -1.0 : 1.0;
		const double mx = near.x + (l.x - m_places[near.place].x) * turn, mz = near.z + (l.z - m_places[near.place].z) * turn;
		float a0 = float((x0 - mx) * turn), b0 = float((z0 - mz) * turn);
		float a1 = float((x0 + side - mx) * turn), b1 = float((z0 + side - mz) * turn);
		if (near.turned) {
			std::swap(a0, a1);
			std::swap(b0, b1);
		}
		l.within(l.structure_grid, a0, b0, a1, b1, [&](std::uint32_t k) {
			const Placed &p = l.structures[k];
			const double x = mx + double(p.x) * turn, z = mz + double(p.z) * turn;
			if (x >= x0 && z >= z0 && x < x0 + side && z < z0 + side) {
				out.push_back({ structure_id(near.place, k), x, z, near.turned ? -p.sin : p.sin, near.turned ? -p.cos : p.cos, &p });
			}
		});
	}
}

bool StructurePlan::find(StructureId id, double near_x, double near_z, Standing &out) const {
	const std::uint32_t i = place_of(id), k = number_of(id);
	if (i >= m_places.size()) {
		return false;
	}
	const Layout &l = layout(i);
	if (k >= l.structures.size()) {
		return false;
	}
	const Placed &p = l.structures[k];
	double x = l.x + double(p.x), z = l.z + double(p.z);
	const bool turned = nearest_copy(x, z, near_x, near_z, m_size);
	out = { id, x, z, turned ? -p.sin : p.sin, turned ? -p.cos : p.cos, &p };
	return true;
}

} // namespace unp::structures
