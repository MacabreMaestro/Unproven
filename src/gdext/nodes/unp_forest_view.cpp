#include "gdext/nodes/unp_forest_view.h"

#include "core/common/planet.h"
#include "gdext/nodes/fade_in.h"

#include <godot_cpp/classes/rendering_server.hpp>
#include <godot_cpp/classes/time.hpp>
#include <godot_cpp/classes/world3d.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>

#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>

namespace unp::gdext {

using unp::worldgen::ForestCell;
using unp::worldgen::kTreeModels;
using unp::worldgen::ScatterKey;
using unp::worldgen::TreeItem;

namespace {
constexpr int kFloats = 16; // per tree: 3 x 4 transform, then arctic, model, chance, damp and when it begins to fade in (fade_in.h)
// Beyond this fewer of them are drawn, down to kFewest: there each is a few pixels high.
constexpr double kAllWithin = 1400.0;
constexpr double kFewest = 0.45;
constexpr float kUndergrowth = 0.5f; // the thick undergrowth of rainforest is drawn this share as far as bushes: trees hide it
constexpr double kComeUp = 1.0; // seconds until all trees of a new cell stand there
constexpr double kSteps = 12.0; // in so many steps

void write(const TreeItem &tree, double x, double z, double from, float *out) {
	const float across = tree.height * tree.width;
	const float cos = std::cos(tree.yaw), sin = std::sin(tree.yaw);
	const float level = std::cos(tree.tilt), rise = std::sin(tree.tilt); // of its own x
	const float row[kFloats] = { cos * across * level, -cos * tree.height * rise, sin * across, float(x),
		across * rise, tree.height * level, 0.0f, tree.y,
		-sin * across * level, sin * tree.height * rise, cos * across, float(z),
		tree.arctic, float(tree.model()), tree.chance, with_start(tree.damp, from) };
	std::copy(row, row + kFloats, out);
}

// How wide a model is at each of these many heights from its foot to its top.
constexpr int kRows = 32;
using Widths = std::array<float, kRows>;

// The smallest shape of two pieces, one on the other, that holds all of it: half its width at the
// foot, at the height between, at the top, and that height (0..1).
std::array<float, 4> fit_outline(const Widths &widths) {
	const float widest = *std::max_element(widths.begin(), widths.end());
	const auto at = [](int row) { return float(row) / float(kRows - 1); };
	std::array<float, 4> best = { widest, widest, widest, 0.5f };
	float least = widest;
	for (int split = 2; split < kRows - 2; ++split) {
		for (int step = 0; step <= 24; ++step) {
			const float middle = std::max(widths[std::size_t(split)], widest * float(step) / 16.0f); // may stand out a little
			float foot = 0.0f, top = 0.0f;
			for (int row = 0; row < kRows; ++row) {
				// Along the line from the split to the end: what the end must be to hold this row.
				const float share = row < split ? at(split - row) / at(split) : row > split ? at(row - split) / (1.0f - at(split)) : 0.0f;
				if (share > 0.0f) {
					float &end = row < split ? foot : top;
					end = std::max(end, middle + (widths[std::size_t(row)] - middle) / share);
				}
			}
			const float area = at(split) * (foot + middle) * 0.5f + (1.0f - at(split)) * (middle + top) * 0.5f;
			if (area < least) {
				least = area;
				best = { foot, middle, top, at(split) };
			}
		}
	}
	return best;
}
} // namespace

void UnpForestView::_bind_methods() {
	ClassDB::bind_method(D_METHOD("set_surface", "surface"), &UnpForestView::set_surface);
	ClassDB::bind_method(D_METHOD("refresh_clearings"), &UnpForestView::refresh_clearings);
	ClassDB::bind_method(D_METHOD("find_tops", "places", "bare"), &UnpForestView::find_tops);
	ClassDB::bind_method(D_METHOD("set_model", "model", "mesh"), &UnpForestView::set_model);
	ClassDB::bind_method(D_METHOD("get_outlines"), &UnpForestView::get_outlines);
	ClassDB::bind_static_method("UnpForestView", D_METHOD("finish_picture", "drawn"), &UnpForestView::finish_picture);
	ClassDB::bind_method(D_METHOD("set_far_mesh", "mesh"), &UnpForestView::set_far_mesh);
	ClassDB::bind_method(D_METHOD("update_view", "camera", "origin_x", "origin_z", "above_ground", "reach", "near_reach", "bushes", "budget_ms"), &UnpForestView::update_view);
	ClassDB::bind_method(D_METHOD("get_missing_count", "distance"), &UnpForestView::get_missing_count);
	ClassDB::bind_method(D_METHOD("get_near_count"), &UnpForestView::get_near_count);
	ClassDB::bind_method(D_METHOD("get_far_count"), &UnpForestView::get_far_count);
	ClassDB::bind_method(D_METHOD("set_shadow_distance", "distance"), &UnpForestView::set_shadow_distance);
}

UnpForestView::~UnpForestView() { clear(); }

void UnpForestView::_notification(int what) {
	if (what == NOTIFICATION_EXIT_WORLD) {
		clear();
	} else if (what == NOTIFICATION_VISIBILITY_CHANGED && is_inside_tree()) {
		RenderingServer *rs = RenderingServer::get_singleton();
		const bool visible = is_visible_in_tree();
		for (const auto &entry : m_cells) {
			if (entry.second.instance.is_valid()) {
				rs->instance_set_visible(entry.second.instance, visible);
			}
		}
		for (const auto &slices : m_near) {
			for (const Near &near : slices) {
				if (near.instance.is_valid()) {
					rs->instance_set_visible(near.instance, visible);
				}
			}
		}
	}
}

void UnpForestView::free_near() {
	RenderingServer *rs = RenderingServer::get_singleton();
	for (auto &slices : m_near) {
		for (Near &near : slices) {
			if (rs && near.instance.is_valid()) {
				rs->free_rid(near.instance);
			}
			near = Near{};
		}
	}
	m_stale = true;
}

void UnpForestView::clear() {
	RenderingServer *rs = RenderingServer::get_singleton();
	for (const auto &entry : m_cells) {
		if (rs && entry.second.instance.is_valid()) {
			rs->free_rid(entry.second.instance);
		}
	}
	free_near();
	for (const Cell &cell : m_old) {
		if (rs) {
			rs->free_rid(cell.instance);
		}
	}
	m_old.clear();
	m_cells.clear();
	m_streamer.reset();
	m_near_count = m_far_count = 0;
	m_stale = true;
}

void UnpForestView::set_surface(const Ref<UnpWorldSurface> &surface) {
	ERR_FAIL_COND_MSG(surface.is_null() || !surface->is_created(), "set_surface: the surface isn't created.");
	ERR_FAIL_COND_MSG(!is_inside_tree(), "set_surface: add the node to the scene first.");
	clear();
	m_surface = surface;
	m_streamer = std::make_unique<unp::worldgen::ForestStreamer>(surface->surface(), 2);
}

void UnpForestView::set_model(int model, const Ref<Mesh> &mesh) {
	ERR_FAIL_INDEX(model, kTreeModels);
	ERR_FAIL_COND(mesh.is_null());
	free_near();
	m_model[model] = mesh;

	// What it shows from above.
	Tops &tops = m_tops[model];
	tops = Tops{};
	const AABB box = mesh->get_aabb();
	tops.half = std::max({ -box.position.x, -box.position.z, box.get_end().x, box.get_end().z, 0.01f });
	tops.cells.assign(std::size_t(kTops) * kTops, Vector4(0.0f, 1.0f, 0.0f, -1.0f));
	const float per = kTops / (tops.half * 2.0f);
	const float highest = std::max(float(box.get_end().y), 0.01f);
	Widths widths{};
	for (int surface = 0; surface < mesh->get_surface_count(); ++surface) {
		const Array arrays = mesh->surface_get_arrays(surface);
		const PackedVector3Array corners = arrays[Mesh::ARRAY_VERTEX];
		const PackedInt32Array order = arrays[Mesh::ARRAY_INDEX];
		const int64_t count = order.is_empty() ? corners.size() : order.size();
		for (int64_t t = 0; t + 2 < count; t += 3) {
			const Vector3 a = corners[order.is_empty() ? t : order[t]];
			const Vector3 b = corners[order.is_empty() ? t + 1 : order[t + 1]];
			const Vector3 c = corners[order.is_empty() ? t + 2 : order[t + 2]];
			// Its edges are the widest of it. A row counts for all heights nearer to it than to the next.
			for (const auto &[from, to] : { std::pair(a, b), std::pair(b, c), std::pair(c, a) }) {
				const float first = std::clamp(float(from.y) / highest, 0.0f, 1.0f) * (kRows - 1);
				const float last = std::clamp(float(to.y) / highest, 0.0f, 1.0f) * (kRows - 1);
				const int steps = int(std::ceil(std::fabs(last - first) * 2.0f)) + 1;
				for (int step = 0; step <= steps; ++step) {
					const float share = float(step) / float(steps);
					const Vector3 on = from.lerp(to, share);
					const float width = float(std::max(std::fabs(on.x), std::fabs(on.z)));
					const float row = first + (last - first) * share;
					for (const int near : { int(std::floor(row)), int(std::ceil(row)) }) {
						widths[std::size_t(near)] = std::max(widths[std::size_t(near)], width);
					}
				}
			}
			Vector3 way = (b - a).cross(c - a);
			if (std::fabs(way.y) < 1e-9f) {
				continue; // upright: nothing of it is seen from above
			}
			way = way.normalized() * (way.y < 0.0f ? -1.0f : 1.0f);
			const auto put = [&](int i, int j, float height) {
				if (i >= 0 && j >= 0 && i < kTops && j < kTops) {
					Vector4 &cell = tops.cells[std::size_t(j) * kTops + i];
					if (height > cell.w) {
						cell = Vector4(way.x, way.y, way.z, height);
					}
				}
			};
			const auto cell_of = [&](float v) { return int(std::floor((v + tops.half) * per)); };
			const float area = (b.x - a.x) * (c.z - a.z) - (c.x - a.x) * (b.z - a.z);
			for (int j = cell_of(std::min({ a.z, b.z, c.z })); j <= cell_of(std::max({ a.z, b.z, c.z })); ++j) {
				for (int i = cell_of(std::min({ a.x, b.x, c.x })); i <= cell_of(std::max({ a.x, b.x, c.x })); ++i) {
					const float x = (float(i) + 0.5f) / per - tops.half;
					const float z = (float(j) + 0.5f) / per - tops.half;
					const float u = ((x - a.x) * (c.z - a.z) - (c.x - a.x) * (z - a.z)) / area;
					const float v = ((b.x - a.x) * (z - a.z) - (x - a.x) * (b.z - a.z)) / area;
					if (u >= 0.0f && v >= 0.0f && u + v <= 1.0f) {
						put(i, j, a.y + u * (b.y - a.y) + v * (c.y - a.y));
					}
				}
			}
		}
	}
	const std::array<float, 4> fit = fit_outline(widths);
	std::copy(fit.begin(), fit.end(), tops.outline);
	tops.outline[3] *= highest;
	tops.outline[4] = highest;
	tops.outline[5] = tops.half;
}

Ref<Image> UnpForestView::finish_picture(const Ref<Image> &drawn) {
	ERR_FAIL_COND_V(drawn.is_null() || drawn->get_format() != Image::FORMAT_RGBA8 || drawn->has_mipmaps(), drawn);
	// Brightness as it is stored (sRGB) and as it adds up.
	std::array<float, 256> bright;
	for (int i = 0; i < 256; ++i) {
		const float c = float(i) / 255.0f;
		bright[i] = c <= 0.04045f ? c / 12.92f : std::pow((c + 0.055f) / 1.055f, 2.4f);
	}
	std::array<std::uint8_t, 4097> stored;
	for (int i = 0; i <= 4096; ++i) {
		const float c = float(i) / 4096.0f;
		stored[i] = std::uint8_t(std::lround(255.0f * (c <= 0.0031308f ? c * 12.92f : 1.055f * std::pow(c, 1.0f / 2.4f) - 0.055f)));
	}
	const auto store = [&](float c) { return stored[std::size_t(std::clamp(c, 0.0f, 1.0f) * 4096.0f + 0.5f)]; };
	struct Level {
		int wide, high;
		std::size_t first; // of its pixels
	};
	std::vector<Level> levels;
	std::size_t pixels = 0;
	for (int w = drawn->get_width(), h = drawn->get_height();; w = std::max(1, w / 2), h = std::max(1, h / 2)) {
		levels.push_back({ w, h, pixels });
		pixels += std::size_t(w) * h;
		if (w == 1 && h == 1) {
			break;
		}
	}
	PackedByteArray data = drawn->get_data();
	data.resize(int64_t(pixels * 4));
	std::uint8_t *all = data.ptrw();
	const std::size_t whole = std::size_t(levels[0].wide) * levels[0].high;
	for (std::size_t i = 0; i < whole; ++i) {
		std::uint8_t *p = all + i * 4;
		if (p[3] > 0 && p[3] < 255) {
			for (int c = 0; c < 3; ++c) {
				p[c] = store(bright[p[c]] * 255.0f / float(p[3]));
			}
		}
	}
	for (std::size_t k = 1; k < levels.size(); ++k) {
		const Level &to = levels[k];
		const Level &from = levels[k - 1];
		for (int y = 0; y < to.high; ++y) {
			for (int x = 0; x < to.wide; ++x) {
				float sum[4] = {};
				for (int s = 0; s < 4; ++s) {
					const int fx = std::min(x * 2 + (s & 1), from.wide - 1);
					const int fy = std::min(y * 2 + (s >> 1), from.high - 1);
					const std::uint8_t *p = all + (from.first + std::size_t(fy) * from.wide + fx) * 4;
					const float a = float(p[3]);
					for (int c = 0; c < 3; ++c) {
						sum[c] += bright[p[c]] * a;
					}
					sum[3] += a;
				}
				std::uint8_t *p = all + (to.first + std::size_t(y) * to.wide + x) * 4;
				for (int c = 0; c < 3; ++c) {
					p[c] = sum[3] > 0.0f ? store(sum[c] / sum[3]) : 0;
				}
				p[3] = std::uint8_t(sum[3] * 0.25f + 0.5f);
			}
		}
	}
	for (std::size_t k = levels.size() - 1; k-- > 0;) {
		const Level &to = levels[k];
		const Level &from = levels[k + 1];
		for (int y = 0; y < to.high; ++y) {
			for (int x = 0; x < to.wide; ++x) {
				std::uint8_t *p = all + (to.first + std::size_t(y) * to.wide + x) * 4;
				if (p[3] == 0) {
					const std::uint8_t *q = all + (from.first + std::size_t(std::min(y / 2, from.high - 1)) * from.wide + std::min(x / 2, from.wide - 1)) * 4;
					p[0] = q[0];
					p[1] = q[1];
					p[2] = q[2];
				}
			}
		}
	}
	return Image::create_from_data(levels[0].wide, levels[0].high, true, Image::FORMAT_RGBA8, data);
}

PackedFloat32Array UnpForestView::get_outlines() const {
	PackedFloat32Array out;
	for (const Tops &tops : m_tops) {
		for (const float value : tops.outline) {
			out.push_back(value);
		}
	}
	return out;
}

PackedVector4Array UnpForestView::find_tops(const PackedVector3Array &places, float bare) const {
	PackedVector4Array out;
	out.resize(places.size());
	out.fill(Vector4(0.0f, 1.0f, 0.0f, -1.0f));
	if (places.is_empty() || !is_visible_in_tree()) {
		return out;
	}
	constexpr double kSide = ForestCell::kSide;
	const unp::Chart chart{ double(m_origin_x), double(m_origin_z) };
	std::vector<unp::Place> flat;
	double low_x = 1e18, low_z = 1e18, high_x = -1e18, high_z = -1e18;
	for (int64_t i = 0; i < places.size(); ++i) {
		const Vector3 &p = places[i];
		flat.push_back(chart.place({ double(p.x), double(p.y), double(p.z) }));
		low_x = std::min(low_x, flat.back().x);
		low_z = std::min(low_z, flat.back().z);
		high_x = std::max(high_x, flat.back().x);
		high_z = std::max(high_z, flat.back().z);
	}
	constexpr double kWidest = 14.0; // metres: no crown reaches further from its trunk
	for (int cz = int(std::floor((low_z - kWidest) / kSide)); cz <= int(std::floor((high_z + kWidest) / kSide)); ++cz) {
		for (int cx = int(std::floor((low_x - kWidest) / kSide)); cx <= int(std::floor((high_x + kWidest) / kSide)); ++cx) {
			const auto found = m_cells.find({ cx, cz });
			if (found == m_cells.end()) {
				continue;
			}
			for (const TreeItem &tree : found->second.data.items) {
				const double tx = cx * kSide + tree.x;
				const double tz = cz * kSide + tree.z;
				const Tops &tops = m_tops[tree.model()];
				const float across = tree.height * tree.width;
				const float reach = tops.half * 1.4143f * across;
				if (tops.half <= 0.0f || tx + reach < low_x || tx - reach > high_x || tz + reach < low_z || tz - reach > high_z) {
					continue;
				}
				using unp::worldgen::TreeKind;
				if (bare > 0.5f && (tree.kind == TreeKind::Oak || tree.kind == TreeKind::Birch || tree.kind == TreeKind::Maple || tree.kind == TreeKind::Bush)) {
					continue;
				}
				const float c = std::cos(tree.yaw);
				const float s = std::sin(tree.yaw);
				for (std::size_t n = 0; n < flat.size(); ++n) {
					const float dx = float(flat[n].x - tx);
					const float dz = float(flat[n].z - tz);
					// Back into the model (write() above turns it the other way).
					const float x = (c * dx - s * dz) / across;
					const float z = (s * dx + c * dz) / across;
					const int i = int(std::floor((x / tops.half + 1.0f) * 0.5f * kTops));
					const int j = int(std::floor((z / tops.half + 1.0f) * 0.5f * kTops));
					if (i < 0 || j < 0 || i >= kTops || j >= kTops) {
						continue;
					}
					const Vector4 &cell = tops.cells[std::size_t(j) * kTops + i];
					const float below = float(flat[n].altitude) - (tree.y + cell.w * tree.height);
					Vector4 &best = out.ptrw()[int64_t(n)];
					if (cell.w >= 0.0f && below >= 0.0f && (best.w < 0.0f || below < best.w)) {
						const Vector3 way = Vector3((c * cell.x + s * cell.z) / tree.width, cell.y, (-s * cell.x + c * cell.z) / tree.width).normalized();
						best = Vector4(way.x, way.y, way.z, below);
					}
				}
			}
		}
	}
	return out;
}

void UnpForestView::refresh_clearings() {
	if (m_surface.is_null()) {
		return;
	}
	std::vector<ForestCell> changed;
	for (auto &entry : m_cells) {
		bool less = false;
		for (const unp::worldgen::Clearing &area : m_surface->clearings()) {
			less = entry.second.data.clear(area) || less;
		}
		if (less) {
			changed.push_back(entry.second.data);
		}
	}
	for (ForestCell &data : changed) {
		const ScatterKey key = data.key;
		upload(std::move(data), true);
		m_cells[key].since = {}; // it stands already
		m_stale = true;
	}
}

double UnpForestView::starts(const Cell &cell, std::size_t item) {
	return cell.made > 0.0 ? cell.made + kComeUp * double(item) / double(cell.data.items.size()) : 0.0;
}

void UnpForestView::upload(ForestCell &&data, bool again) {
	const ScatterKey key = data.key;
	Cell &cell = m_cells[key];
	RenderingServer *rs = RenderingServer::get_singleton();
	if (cell.instance.is_valid()) {
		rs->free_rid(cell.instance);
	}
	cell = Cell{};
	cell.data = std::move(data);
	cell.since = std::chrono::steady_clock::now();
	cell.made = again ? 0.0 : double(Time::get_singleton()->get_ticks_usec()) * 1e-6;
	if (cell.data.items.empty()) {
		return;
	}
	PackedFloat32Array buffer;
	buffer.resize(int64_t(cell.data.items.size()) * kFloats);
	float *out = buffer.ptrw();
	for (std::size_t i = 0; i < cell.data.items.size(); ++i) {
		const TreeItem &tree = cell.data.items[i];
		write(tree, tree.x, tree.z, starts(cell, i), out);
		out += kFloats;
	}
	cell.multimesh.instantiate();
	cell.multimesh->set_transform_format(MultiMesh::TRANSFORM_3D);
	cell.multimesh->set_use_custom_data(true);
	cell.multimesh->set_mesh(m_far_mesh);
	cell.multimesh->set_instance_count(int32_t(cell.data.items.size()));
	cell.multimesh->set_visible_instance_count(0);
	cell.multimesh->set_buffer(buffer);
	cell.instance = rs->instance_create2(cell.multimesh->get_rid(), get_world_3d()->get_scenario());
	rs->instance_geometry_set_cast_shadows_setting(cell.instance, RenderingServer::SHADOW_CASTING_SETTING_OFF);
	rs->instance_geometry_set_flag(cell.instance, RenderingServer::INSTANCE_FLAG_USE_BAKED_LIGHT, false);
	rs->instance_set_visible(cell.instance, is_visible_in_tree());
	place(cell);
}

void UnpForestView::place(const Cell &cell) const {
	if (!cell.instance.is_valid()) {
		return;
	}
	constexpr int64_t kSide = ForestCell::kSide;
	const double x0 = double(cell.data.key.x * kSide - m_origin_x);
	const double z0 = double(cell.data.key.z * kSide - m_origin_z);
	RenderingServer *rs = RenderingServer::get_singleton();
	rs->instance_set_transform(cell.instance, Transform3D(Basis(), Vector3(float(x0), 0.0f, float(z0))));
	// The shader bends them around the planet: the box goes where they end up.
	const unp::Vec3d middle = unp::Chart{}.position({ x0 + kSide * 0.5, 0.0, z0 + kSide * 0.5 });
	const float half = kSide * 0.5f + 12.0f;
	rs->instance_set_custom_aabb(cell.instance, AABB(Vector3(kSide * 0.5f - half, float(middle.y) + cell.data.lowest - 8.0f, kSide * 0.5f - half),
			Vector3(half * 2.0f, cell.data.highest - cell.data.lowest + 16.0f, half * 2.0f)));
}

void UnpForestView::gather(double x, double z, double reach) {
	struct List {
		std::vector<float> trees;
		float low_x = 1e9f, low_z = 1e9f, lowest = 1e9f;
		float high_x = -1e9f, high_z = -1e9f, highest = -1e9f;
	};
	std::vector<List> lists(std::size_t(kTreeModels) * kSlices);
	constexpr double kSide = ForestCell::kSide;
	constexpr double kTurn = 6.283185307179586;
	for (int cz = int(std::floor((z - reach) / kSide)); cz <= int(std::floor((z + reach) / kSide)); ++cz) {
		for (int cx = int(std::floor((x - reach) / kSide)); cx <= int(std::floor((x + reach) / kSide)); ++cx) {
			const auto found = m_cells.find({ cx, cz });
			if (found == m_cells.end()) {
				continue;
			}
			const std::vector<TreeItem> &items = found->second.data.items;
			const std::size_t standing = std::size_t(std::ceil(double(items.size()) * found->second.grown));
			for (std::size_t i = 0; i < standing; ++i) {
				const TreeItem &tree = items[i];
				const double tx = cx * kSide + tree.x;
				const double tz = cz * kSide + tree.z;
				const double away = std::hypot(tx - x, tz - z);
				if (away > reach) {
					continue;
				}
				// How far any of it can be from its foot, leaning in the wind and pushed aside too.
				const float around = m_tops[tree.model()].half * 1.4143f * tree.height * tree.width + tree.height * 0.15f + 1.0f;
				const int slice = away < around + kRegather * 0.5 ? kSlices - 1
																   : std::min(kSlices - 2, int((std::atan2(tz - z, tx - x) / kTurn + 0.5) * (kSlices - 1)));
				List &list = lists[std::size_t(tree.model()) * kSlices + slice];
				list.trees.resize(list.trees.size() + kFloats);
				const float at_x = float(tx - double(m_origin_x));
				const float at_z = float(tz - double(m_origin_z));
				write(tree, at_x, at_z, starts(found->second, i), list.trees.data() + list.trees.size() - kFloats);
				list.low_x = std::min(list.low_x, at_x - around);
				list.high_x = std::max(list.high_x, at_x + around);
				list.low_z = std::min(list.low_z, at_z - around);
				list.high_z = std::max(list.high_z, at_z + around);
				list.lowest = std::min(list.lowest, tree.y);
				list.highest = std::max(list.highest, tree.y + tree.height);
			}
		}
	}
	RenderingServer *rs = RenderingServer::get_singleton();
	const unp::Vec3d middle = unp::Chart{}.position({ x - double(m_origin_x), 0.0, z - double(m_origin_z) });
	m_near_count = 0;
	for (int i = 0; i < kTreeModels; ++i) {
		for (int slice = 0; slice < kSlices && m_model[i].is_valid(); ++slice) {
			const List &list = lists[std::size_t(i) * kSlices + slice];
			Near &near = m_near[i][slice];
			const int count = int(list.trees.size()) / kFloats;
			m_near_count += count;
			if (near.multimesh.is_null()) {
				if (count == 0) {
					continue;
				}
				near.multimesh.instantiate();
				near.multimesh->set_transform_format(MultiMesh::TRANSFORM_3D);
				near.multimesh->set_use_custom_data(true);
				near.multimesh->set_mesh(m_model[i]);
				near.instance = rs->instance_create2(near.multimesh->get_rid(), get_world_3d()->get_scenario());
				rs->instance_geometry_set_cast_shadows_setting(near.instance, RenderingServer::SHADOW_CASTING_SETTING_OFF);
				rs->instance_geometry_set_flag(near.instance, RenderingServer::INSTANCE_FLAG_USE_BAKED_LIGHT, false);
				rs->instance_set_visible(near.instance, is_visible_in_tree());
			}
			// The buffer only ever grows: making a new one each time would be slower.
			if (near.multimesh->get_instance_count() < count) {
				near.multimesh->set_instance_count(count + count / 2 + 4);
			}
			if (count > 0) {
				PackedFloat32Array buffer;
				buffer.resize(int64_t(near.multimesh->get_instance_count()) * kFloats);
				buffer.fill(0.0f);
				std::copy(list.trees.begin(), list.trees.end(), buffer.ptrw());
				near.multimesh->set_buffer(buffer);
				rs->instance_set_custom_aabb(near.instance, AABB(Vector3(list.low_x, float(middle.y) + list.lowest - 8.0f, list.low_z),
						Vector3(list.high_x - list.low_x, list.highest - list.lowest + 20.0f, list.high_z - list.low_z)));
			}
			near.multimesh->set_visible_instance_count(count);
		}
	}
	m_gathered_x = x;
	m_gathered_z = z;
	m_gathered_reach = reach;
	m_stale = false;
}

void UnpForestView::update_view(const Vector3 &camera, int64_t origin_x, int64_t origin_z, float above_ground, float reach, float near_reach,
		float bushes, float budget_ms) {
	if (!m_streamer || !is_inside_tree()) {
		return;
	}
	const unp::Place place_below = unp::Chart{ double(origin_x), double(origin_z) }.place({ double(camera.x), double(camera.y), double(camera.z) });
	const double x = place_below.x;
	const double z = place_below.z;
	const double up = std::max(0.0f, above_ground);
	// High up less of the ground is in reach, at last nothing.
	const double ground_reach = up < reach ? std::sqrt(double(reach) * reach - up * up) : 0.0;
	m_streamer->update(x, z, ground_reach);
	const auto start = std::chrono::steady_clock::now();
	ForestCell data;
	const auto in_time = [&] { return std::chrono::duration<float, std::milli>(std::chrono::steady_clock::now() - start).count() < budget_ms; };
	while (m_streamer->take(data)) {
		for (const unp::worldgen::Clearing &area : m_surface->clearings()) {
			data.clear(area);
		}
		upload(std::move(data));
		if (!in_time()) {
			break;
		}
	}
	RenderingServer *rs = RenderingServer::get_singleton();
	// At least a share of what waits goes every frame, in time or not: flying fast they would pile up.
	std::size_t least = std::max<std::size_t>(4, m_old.size() / 16);
	while (!m_old.empty() && (least > 0 || in_time())) {
		rs->free_rid(m_old.back().instance);
		m_old.pop_back();
		least -= least > 0 ? 1 : 0;
	}
	for (const ScatterKey &key : m_streamer->expired()) {
		const auto found = m_cells.find(key);
		if (found != m_cells.end()) {
			if (found->second.instance.is_valid()) {
				if (found->second.casts) {
					rs->instance_set_visible(found->second.instance, false);
				}
				rs->instance_set_layer_mask(found->second.instance, 0); // far quicker than hiding it
				m_old.push_back(std::move(found->second));
			}
			m_cells.erase(found);
		}
	}
	if (origin_x != m_origin_x || origin_z != m_origin_z) {
		m_origin_x = origin_x;
		m_origin_z = origin_z;
		m_stale = true;
		for (const auto &entry : m_cells) {
			place(entry.second);
		}
	}
	m_far_count = 0;
	for (auto &entry : m_cells) {
		Cell &cell = entry.second;
		if (!cell.instance.is_valid()) {
			continue;
		}
		const double dx = std::max({ entry.first.x * double(ForestCell::kSide) - x, x - (entry.first.x + 1) * double(ForestCell::kSide), 0.0 });
		const double dz = std::max({ entry.first.z * double(ForestCell::kSide) - z, z - (entry.first.z + 1) * double(ForestCell::kSide), 0.0 });
		const double away = std::sqrt(dx * dx + dz * dz + up * up);
		if (cell.grown < 1.0) {
			const double grown = std::min(1.0, std::ceil(std::chrono::duration<double>(start - cell.since).count() / kComeUp * kSteps) / kSteps);
			m_stale = m_stale || (grown != cell.grown && away < near_reach + kRegather);
			cell.grown = grown;
		}
		int shown = cell.data.trees;
		if (away < bushes) {
			shown = away < bushes * kUndergrowth ? int(cell.data.items.size()) : cell.data.sparse;
		} else if (away > kAllWithin) {
			shown = int(std::ceil(shown * std::max(kFewest, kAllWithin / away)));
		}
		shown = std::min(shown, int(std::ceil(double(cell.data.items.size()) * cell.grown)));
		m_far_count += shown;
		const bool casts = away < m_shadow_distance;
		if (casts != cell.casts) {
			cell.casts = casts;
			rs->instance_geometry_set_cast_shadows_setting(cell.instance, casts ? RenderingServer::SHADOW_CASTING_SETTING_ON : RenderingServer::SHADOW_CASTING_SETTING_OFF);
		}
		if (shown != cell.shown) {
			cell.shown = shown;
			cell.multimesh->set_visible_instance_count(shown);
		}
	}
	const double gathered = near_reach > up ? double(near_reach) + kRegather + 2.0 : 0.0;
	if (m_stale || gathered != m_gathered_reach || std::fabs(x - m_gathered_x) + std::fabs(z - m_gathered_z) > kRegather) {
		gather(x, z, gathered);
	}
}

} // namespace unp::gdext
