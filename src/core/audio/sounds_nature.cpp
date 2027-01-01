// Wind, rain, thunder, the sea, running water, volcanoes and ice.

#include "core/audio/sounds.h"

namespace unp::audio {

namespace {

// Noise around a pitch that wanders between `low` and `high` (Hz) and swells: what wind is made of.
void add_gale(Samples &out, Random &random, float low, float high, float q, float pitch_rate, float swell_rate, float quiet, float loud) {
	Pink pink;
	Filter band;
	Wander pitch(random, pitch_rate), swell(random, swell_rate), quick(random, swell_rate * 5.0f);
	for (std::size_t i = 0; i < out.size(); ++i) {
		const float at = pitch.next();
		if (i % 32 == 0) {
			band.set(low * std::pow(high / low, at), q);
		}
		const float level = mix(quiet, 1.0f, swell.next() * 0.75f + quick.next() * 0.25f);
		out[i] += band.band(pink.next(random)) * level * loud;
	}
}

Samples loop_of(Samples &out, float overlap, float loudness, float lows = 25.0f) {
	clear_lows(out, lows);
	close_loop(out, overlap);
	set_loudness(out, loudness, 1.0f);
	return std::move(out);
}

// ------------------------------------------------------------------ wind

// The body of the wind: air rolling over the land.
Samples wind_low(Random &random, int) {
	Samples out(count_of(15.0f));
	add_gale(out, random, 110.0f, 330.0f, 0.55f, 0.5f, 0.45f, 0.45f, 1.0f);
	add_gale(out, random, 300.0f, 620.0f, 0.8f, 0.6f, 0.7f, 0.15f, 0.42f);
	return loop_of(out, 2.0f, 0.14f, 45.0f);
}

// The thin part that rises with a gale: it whistles past edges, never on one note.
Samples wind_high(Random &random, int) {
	Samples out(count_of(14.0f));
	add_gale(out, random, 480.0f, 1150.0f, 3.2f, 0.55f, 0.8f, 0.05f, 1.0f);
	add_gale(out, random, 800.0f, 1700.0f, 2.6f, 0.45f, 0.6f, 0.0f, 0.5f);
	add_gale(out, random, 1500.0f, 4200.0f, 0.6f, 0.5f, 0.9f, 0.2f, 0.45f);
	return loop_of(out, 2.0f, 0.12f, 120.0f);
}

// Air rushing past the ears: falling, riding fast, standing in a storm. It buffets.
Samples wind_rush(Random &random, int) {
	Samples out(count_of(10.0f));
	add_gale(out, random, 160.0f, 420.0f, 0.5f, 2.2f, 6.0f, 0.35f, 1.0f);
	add_gale(out, random, 900.0f, 2400.0f, 0.5f, 1.2f, 3.0f, 0.45f, 0.75f);
	return loop_of(out, 1.2f, 0.14f, 45.0f);
}

// Leaves that brush against each other, thousands at once.
Samples leaves(Random &random, int) {
	Samples out(count_of(11.0f));
	Filter low, high;
	low.set(7200.0f, 0.7f);
	high.set(1900.0f, 0.7f);
	Wander swell(random, 0.7f), shiver(random, 9.0f), quick(random, 38.0f);
	for (float &s : out) {
		const float level = mix(0.22f, 1.0f, swell.next()) * mix(0.55f, 1.0f, shiver.next()) * mix(0.5f, 1.0f, quick.next());
		s = low.low(high.high(random.white())) * level;
	}
	add_grains(out, random, 0.0f, 11.0f, [](float) { return 210.0f; }, 3600.0f, 0.8f, 0.7f, 0.0008f, 0.004f);
	return loop_of(out, 1.6f, 0.10f, 300.0f);
}

// Something goes through a bush: leaves brush along it and crackle, branches bend and swing back.
// Only noise, no pitch and no knocks: anything that rings or clicks one by one sounds like bones.
Samples bush(Random &random, int) {
	Samples out(count_of(6.5f));
	Filter low, high;
	low.set(6400.0f, 0.7f);
	high.set(1500.0f, 0.7f);
	Wander push(random, 2.6f), shiver(random, 13.0f), quick(random, 45.0f);
	for (float &s : out) {
		s = low.low(high.high(random.white())) * mix(0.25f, 1.0f, push.next()) * mix(0.45f, 1.0f, shiver.next()) * mix(0.55f, 1.0f, quick.next());
	}
	add_grains(out, random, 0.0f, 6.5f, [](float) { return 900.0f; }, 5200.0f, 0.5f, 0.55f, 0.0005f, 0.002f); // dry leaves
	for (float t = 0.1f; t < 6.2f; t += random.between(0.16f, 0.5f)) { // a branch gives way
		const float hertz = random.around(620.0f, 0.4f);
		add_burst(out, random, t, hertz, hertz * 1.5f, 0.6f, random.between(0.06f, 0.14f), random.between(0.05f, 0.10f), random.between(0.15f, 0.42f));
	}
	return loop_of(out, 1.0f, 0.10f, 220.0f);
}

// A thin green branch gives with a dull crackle in the leaves.
Samples twig(Random &random, int) {
	Samples out(count_of(0.42f));
	const float hertz = random.around(1050.0f, 0.3f);
	add_burst(out, random, 0.03f, hertz, hertz * 0.6f, 0.6f, 0.004f, 0.016f, 0.8f);
	add_burst(out, random, 0.0f, 2400.0f, 3400.0f, 0.6f, 0.04f, 0.06f, 0.55f);
	add_grains(out, random, 0.0f, 0.3f, [](float t) { return 900.0f * (1.0f - t); }, 4600.0f, 0.5f, 0.4f, 0.0005f, 0.002f);
	set_loudness(out, 0.08f, 0.08f);
	fade_out(out, 0.05f);
	return out;
}

// Dry snow or sand driven along the ground.
Samples drift(Random &random, int) {
	Samples out(count_of(9.0f));
	add_gale(out, random, 3400.0f, 7200.0f, 0.8f, 0.9f, 1.6f, 0.12f, 1.0f);
	add_grains(out, random, 0.0f, 9.0f, [](float) { return 320.0f; }, 6000.0f, 0.5f, 0.05f, 0.0003f, 0.0009f);
	return loop_of(out, 1.4f, 0.09f, 700.0f);
}

// ------------------------------------------------------------------ rain

// Drops on something. `rate` a second; `hertz`: what they fall on; `hiss`: the many too far to tell apart.
void add_rain(Samples &out, Random &random, float rate, float hertz, float spread, float drop, float hiss, float hiss_hertz) {
	add_grains(out, random, 0.0f, float(out.size()) / kRate, [rate](float) { return rate; }, hertz, spread, drop, 0.0005f, 0.0028f);
	Filter band;
	band.set(hiss_hertz, 0.45f);
	Wander uneven(random, 6.0f);
	for (float &s : out) {
		s += band.band(random.white()) * hiss * mix(0.75f, 1.0f, uneven.next());
	}
}

Samples rain_ground(Random &random, int) {
	Samples out(count_of(8.0f));
	add_rain(out, random, 900.0f, 2700.0f, 1.0f, 0.55f, 0.17f, 2700.0f);
	return loop_of(out, 1.0f, 0.10f, 250.0f);
}

// A downpour: one roar, with body in it.
Samples rain_heavy(Random &random, int) {
	Samples out(count_of(9.0f));
	add_rain(out, random, 1300.0f, 1500.0f, 1.2f, 0.40f, 0.30f, 2300.0f);
	add_gale(out, random, 500.0f, 900.0f, 0.5f, 0.5f, 0.8f, 0.6f, 0.9f);
	return loop_of(out, 1.2f, 0.13f, 120.0f);
}

// On water every drop leaves a small bubble that rings.
Samples rain_water(Random &random, int) {
	Samples out(count_of(8.0f));
	add_rain(out, random, 500.0f, 3300.0f, 0.8f, 0.25f, 0.11f, 4200.0f);
	for (float t = 0.0f; t < 8.0f; t += random.wait(330.0f)) {
		add_bubble(out, t, mix(0.45f, 1.9f, std::pow(random.share(), 2.0f)), random.between(0.04f, 0.32f), 0.05f);
	}
	return loop_of(out, 1.0f, 0.10f, 300.0f);
}

// On a roof of plates, heard from beneath it.
Samples rain_roof(Random &random, int) {
	Samples out(count_of(8.0f));
	add_rain(out, random, 420.0f, 900.0f, 1.0f, 0.5f, 0.10f, 900.0f);
	const float plate[] = { 212.0f, 331.0f, 498.0f, 742.0f, 1130.0f, 1610.0f };
	for (float t = 0.0f; t < 8.0f; t += random.wait(170.0f)) {
		const float loud = 0.30f * std::pow(random.share(), 2.0f);
		const int tone = int(random.share() * 5.99f);
		add_tone(out, t, plate[tone] * random.between(1.0f, 1.2f), plate[tone] * random.around(1.0f, 0.22f), 0.006f, 0.0006f, 0.030f * std::sqrt(plate[0] / plate[tone]) + 0.008f, loud);
	}
	return loop_of(out, 1.0f, 0.11f, 110.0f);
}

// On leaves overhead: softer, with bigger drops that fall from them.
Samples rain_leaves(Random &random, int) {
	Samples out(count_of(8.0f));
	add_rain(out, random, 620.0f, 1700.0f, 0.9f, 0.45f, 0.11f, 2600.0f);
	for (float t = 0.0f; t < 8.0f; t += random.wait(14.0f)) {
		add_burst(out, random, t, random.around(620.0f, 0.5f), 420.0f, 1.4f, 0.0008f, 0.006f, random.between(0.3f, 0.9f));
	}
	return loop_of(out, 1.0f, 0.10f, 200.0f);
}

// ------------------------------------------------------------------ thunder

// The roll: the sound of the channel's far ends keeps coming in, each push duller than the last.
void add_roll(Samples &out, Random &random, float from, float seconds, float hertz, int pushes, float loud) {
	const std::size_t first = count_of(from);
	std::vector<std::pair<float, float>> at; // when, how loud
	for (int i = 0; i < pushes; ++i) {
		const float t = std::pow(random.share(), 1.25f) * seconds * 0.72f;
		at.push_back({ t, random.between(0.35f, 1.0f) * std::exp(-t / (seconds * 0.5f)) });
	}
	at.push_back({ 0.0f, 1.0f });
	Filter one, two;
	Pink pink;
	for (std::size_t i = first; i < out.size(); ++i) {
		const float t = float(i - first) / float(kRate);
		if (i % 32 == 0) {
			const float now = hertz * mix(0.38f, 1.0f, std::exp(-t / (seconds * 0.28f)));
			one.set(now, 0.6f);
			two.set(now * 1.4f, 0.6f);
		}
		float level = 0.0f;
		for (const auto &[when, how] : at) {
			if (t > when) {
				level += how * smooth(0.0f, 0.09f + seconds * 0.012f, t - when) * std::exp(-(t - when) / (seconds * 0.10f));
			}
		}
		out[i] += two.low(one.low(pink.next(random))) * level * loud;
	}
}

// Within a few hundred metres: the air tears, then the crack itself, then the roll.
Samples thunder_near(Random &random, int) {
	Samples out(count_of(7.5f));
	// The branches first: a tearing made of ever denser cracks.
	const float strike_at = random.between(0.05f, 0.11f);
	for (float t = 0.0f; t < strike_at; t += random.between(0.002f, 0.009f)) {
		add_burst(out, random, t, random.around(3200.0f, 0.6f), 2000.0f, 0.7f, 0.0002f, 0.0018f, 0.25f + 1.2f * t / strike_at);
	}
	const int cracks = 5 + int(random.share() * 4.0f);
	float t = strike_at;
	for (int i = 0; i < cracks; ++i) {
		const float loud = i == 0 ? 3.4f : random.between(0.7f, 2.0f) * std::exp(-float(i) * 0.16f);
		add_burst(out, random, t, random.around(1500.0f, 0.5f), 500.0f, 0.45f, 0.0003f, random.between(0.012f, 0.045f), loud);
		add_burst(out, random, t, 320.0f, 110.0f, 0.5f, 0.0015f, random.between(0.06f, 0.14f), loud * 0.9f);
		add_tone(out, t, 95.0f, 38.0f, 0.06f, 0.002f, 0.12f, loud * 0.30f);
		t += random.between(0.015f, 0.13f);
	}
	add_roll(out, random, strike_at + 0.02f, 2.6f, 2600.0f, 7, 0.85f); // the near end of the channel, still sharp
	add_roll(out, random, strike_at + 0.03f, 6.2f, 520.0f, 9, 3.0f);
	clear_lows(out, 28.0f);
	set_loudness(out, 0.34f, 0.15f);
	fade_out(out, 1.6f);
	return out;
}

// Further off: no crack left, only the roll, from one end of the sky to the other.
Samples thunder_far(Random &random, int) {
	Samples out(count_of(11.0f));
	add_roll(out, random, 0.0f, 9.5f, 270.0f, 13, 1.0f);
	add_roll(out, random, 0.4f, 7.0f, 520.0f, 6, 0.30f);
	for (std::size_t i = 0; i < count_of(0.35f); ++i) {
		out[i] *= smooth(0.0f, 0.35f, float(i) / kRate);
	}
	clear_lows(out, 28.0f);
	set_loudness(out, 0.25f, 0.4f);
	fade_out(out, 2.5f);
	return out;
}

// ------------------------------------------------------------------ the sea

// A wave that comes in and breaks: a low swell, the crash as it topples along the beach, the rush
// up the sand, and the hiss of foam and pebbles as it draws back. `size` 0..1.
Samples wave(Random &random, float size) {
	const float whole = mix(4.4f, 7.5f, size);
	Samples out(count_of(whole));
	const float crest = mix(0.75f, 1.35f, size); // s until it topples
	const float back = crest + mix(1.3f, 2.0f, size);
	Filter low, body, foam, fizz;
	Pink pink;
	Wander churn(random, 14.0f), roll(random, 5.0f), slow(random, 2.0f);
	for (std::size_t i = 0; i < out.size(); ++i) {
		const float t = float(i) / float(kRate);
		const float broken = t - crest;
		if (i % 32 == 0) {
			low.set(mix(110.0f, 190.0f, smooth(0.0f, crest, t)), 0.6f);
			body.set(broken < 0.0f ? mix(260.0f, 480.0f, smooth(0.0f, crest, t)) : mix(mix(900.0f, 620.0f, size), 1500.0f, smooth(0.0f, 1.8f, broken)), 0.5f);
			foam.set(mix(2200.0f, 4600.0f, smooth(0.0f, whole * 0.55f, broken)), 0.5f);
			fizz.set(6200.0f, 0.7f);
		}
		const float swell = std::pow(smooth(0.0f, crest * 1.05f, t), 2.0f);
		const float fall = broken < 0.0f ? 0.0f : smooth(0.0f, 0.16f, broken) * std::exp(-broken / mix(0.42f, 0.75f, size));
		const float wash = broken < 0.0f ? 0.0f : smooth(0.0f, 0.55f, broken) * std::exp(-broken / mix(0.95f, 1.5f, size));
		const float drawn = smooth(back - 0.6f, back + 0.5f, t) * std::exp(-std::max(t - back, 0.0f) / 0.9f); // drawing back
		const float p = pink.next(random);
		const float w = random.white();
		const float rough = mix(0.7f, 1.0f, churn.next()) * mix(0.75f, 1.0f, roll.next());
		out[i] = low.low(p) * (swell * std::exp(-std::max(broken, 0.0f) / 0.7f)) * mix(0.7f, 1.7f, size) +
				body.band(p) * (0.35f * swell * std::exp(-std::max(broken, 0.0f) / 0.2f) + 2.3f * fall + 0.9f * wash) * rough +
				foam.band(w) * (0.34f * fall + 0.30f * wash + 0.12f * drawn) * mix(0.7f, 1.0f, slow.next()) +
				fizz.high(w) * (0.035f * wash + 0.030f * drawn);
	}
	const int bubbles = int(mix(60.0f, 150.0f, size));
	for (int i = 0; i < bubbles; ++i) {
		const float t = crest + 0.2f + std::pow(random.share(), 1.4f) * (whole - crest - 0.9f);
		add_bubble(out, t, mix(0.8f, 4.5f, std::pow(random.share(), 2.4f)), random.between(0.02f, 0.10f) * std::exp(-(t - crest) * 0.5f), 0.1f);
	}
	clear_lows(out, 32.0f);
	set_loudness(out, 0.17f, 0.4f);
	fade_out(out, 1.4f);
	return out;
}
Samples wave_small(Random &random, int) { return wave(random, random.between(0.0f, 0.25f)); }
Samples wave_big(Random &random, int) { return wave(random, random.between(0.75f, 1.0f)); }

// Water lapping: against a beach in a calm, a hull, a lake's shore, a swimmer.
Samples lap(Random &random, int) {
	Samples out(count_of(2.6f));
	const int laps = 1 + int(random.share() * 2.0f);
	float at = 0.05f;
	for (int i = 0; i < laps; ++i) {
		const float loud = random.between(0.6f, 1.0f);
		add_burst(out, random, at, random.around(430.0f, 0.3f), 820.0f, 0.8f, 0.14f, 0.13f, 0.9f * loud);
		add_burst(out, random, at + 0.12f, 1500.0f, 2700.0f, 0.6f, 0.16f, 0.16f, 0.20f * loud);
		for (int b = 0; b < 16; ++b) {
			const float t = at + 0.08f + std::pow(random.share(), 1.2f) * 0.75f;
			add_bubble(out, t, mix(1.3f, 6.5f, std::pow(random.share(), 1.8f)), random.between(0.05f, 0.24f) * loud, random.between(0.05f, 0.25f));
		}
		at += random.between(0.55f, 0.95f);
	}
	clear_lows(out, 60.0f);
	set_loudness(out, 0.10f, 0.25f);
	fade_out(out, 0.7f);
	return out;
}

// All the breakers of a long shore at once, from far off: a dull roar that never quite stops.
Samples surf(Random &random, int) {
	Samples out(count_of(17.0f));
	add_gale(out, random, 150.0f, 340.0f, 0.5f, 0.35f, 0.32f, 0.35f, 1.0f);
	add_gale(out, random, 420.0f, 950.0f, 0.5f, 0.3f, 0.38f, 0.12f, 0.8f);
	add_gale(out, random, 1500.0f, 2600.0f, 0.5f, 0.3f, 0.42f, 0.05f, 0.25f);
	return loop_of(out, 2.5f, 0.13f, 45.0f);
}

// Out at sea: water sliding over water, with crests that spill now and then.
Samples open_water(Random &random, int) {
	Samples out(count_of(15.0f));
	add_gale(out, random, 190.0f, 480.0f, 0.6f, 0.5f, 0.55f, 0.15f, 1.0f);
	add_gale(out, random, 1100.0f, 2600.0f, 0.5f, 0.5f, 0.75f, 0.0f, 0.5f);
	for (float t = 0.0f; t < 15.0f; t += random.wait(16.0f)) {
		add_bubble(out, t, mix(1.0f, 6.0f, std::pow(random.share(), 2.0f)), random.between(0.01f, 0.05f), 0.1f);
	}
	return loop_of(out, 2.0f, 0.12f, 45.0f);
}

// ------------------------------------------------------------------ rivers

// A brook: hundreds of bubbles a second, each with a pitch of its own, over a soft rush.
Samples stream(Random &random, int) {
	Samples out(count_of(10.0f));
	Wander busy(random, 1.6f);
	float when = 0.0f;
	std::vector<float> level(count_of(10.0f) / 64 + 2);
	for (float &l : level) {
		for (int i = 0; i < 64; ++i) {
			l = busy.next();
		}
	}
	while (when < 10.0f) {
		const float l = level[std::size_t(when * kRate) / 64];
		const float r = mix(0.9f, 8.5f, std::pow(random.share(), 2.6f));
		add_bubble(out, when, r, random.between(0.02f, 0.20f) * mix(0.35f, 1.0f, l), random.between(0.0f, 0.22f));
		when += random.wait(mix(120.0f, 300.0f, l));
	}
	add_gale(out, random, 420.0f, 900.0f, 0.6f, 1.2f, 2.0f, 0.4f, 0.30f);
	add_gale(out, random, 2000.0f, 3400.0f, 0.5f, 1.0f, 2.4f, 0.5f, 0.12f);
	return loop_of(out, 1.2f, 0.11f, 110.0f);
}

// White water: a steep river between rocks.
Samples rapids(Random &random, int) {
	Samples out(count_of(10.0f));
	add_gale(out, random, 220.0f, 420.0f, 0.5f, 1.4f, 2.2f, 0.6f, 0.9f);
	add_gale(out, random, 700.0f, 1500.0f, 0.5f, 1.6f, 3.0f, 0.55f, 1.0f);
	add_gale(out, random, 2400.0f, 4600.0f, 0.5f, 1.2f, 4.0f, 0.6f, 0.55f);
	for (float t = 0.0f; t < 10.0f; t += random.wait(120.0f)) {
		add_bubble(out, t, mix(1.0f, 7.0f, std::pow(random.share(), 2.2f)), random.between(0.01f, 0.07f), 0.1f);
	}
	return loop_of(out, 1.2f, 0.13f, 70.0f);
}

// ------------------------------------------------------------------ under water

Samples underwater(Random &random, int) {
	Samples out(count_of(16.0f));
	add_gale(out, random, 60.0f, 150.0f, 0.7f, 0.35f, 0.4f, 0.5f, 1.0f);
	add_gale(out, random, 180.0f, 420.0f, 1.6f, 0.4f, 0.6f, 0.1f, 0.35f);
	for (float t = 0.5f; t < 15.0f; t += random.between(0.9f, 3.0f)) { // bubbles that rise somewhere
		const int chain = 2 + int(random.share() * 6.0f);
		float at = t;
		for (int i = 0; i < chain; ++i) {
			add_bubble(out, at, random.between(5.0f, 12.0f), random.between(0.010f, 0.035f), 0.25f);
			at += random.between(0.04f, 0.13f);
		}
	}
	return loop_of(out, 2.0f, 0.12f, 35.0f);
}

// ------------------------------------------------------------------ fire under the ground, ice

Samples volcano(Random &random, int) {
	Samples out(count_of(16.0f));
	add_gale(out, random, 32.0f, 75.0f, 0.8f, 0.6f, 0.9f, 0.25f, 0.8f);
	add_gale(out, random, 80.0f, 190.0f, 0.7f, 0.8f, 1.6f, 0.1f, 0.8f);
	add_gale(out, random, 700.0f, 1800.0f, 0.5f, 0.5f, 0.5f, 0.1f, 0.12f); // gas
	for (float t = 1.0f; t < 14.0f; t += random.between(1.6f, 4.0f)) {
		add_tone(out, t, 62.0f, 34.0f, 0.1f, 0.05f, 0.22f, random.between(0.10f, 0.30f));
	}
	return loop_of(out, 2.0f, 0.16f, 28.0f);
}

// Molten rock that swells and bursts.
Samples lava(Random &random, int) {
	Samples out(count_of(1.6f));
	const float at = 0.12f;
	add_tone(out, 0.0f, 62.0f, 96.0f, 0.10f, 0.09f, 0.08f, 0.8f);
	add_tone(out, at, 175.0f, 74.0f, 0.03f, 0.004f, 0.06f, 0.9f);
	add_burst(out, random, at, 520.0f, 240.0f, 0.8f, 0.005f, 0.06f, 0.8f);
	add_burst(out, random, at + 0.03f, 2600.0f, 1500.0f, 0.5f, 0.05f, 0.22f, 0.14f);
	for (int i = 0; i < 9; ++i) {
		add_burst(out, random, at + random.between(0.1f, 0.8f), random.around(420.0f, 0.5f), 240.0f, 1.6f, 0.002f, 0.018f, random.between(0.1f, 0.35f));
	}
	clear_lows(out, 35.0f);
	set_loudness(out, 0.18f, 0.1f);
	fade_out(out, 0.4f);
	return out;
}

// A great piece of ice under strain: a crack that runs through it (high tones run ahead of low
// ones in ice), then a groan.
Samples ice(Random &random, int variant) {
	Samples out(count_of(3.4f));
	const int cracks = 1 + variant % 3;
	float at = 0.02f;
	for (int i = 0; i < cracks; ++i) {
		const float loud = random.between(0.6f, 1.0f);
		add_burst(out, random, at, 2400.0f, 900.0f, 0.6f, 0.0004f, 0.012f, 1.1f * loud);
		add_tone(out, at, 2600.0f, 240.0f, 0.022f, 0.001f, 0.055f, 0.5f * loud);
		add_burst(out, random, at, 260.0f, 120.0f, 0.7f, 0.002f, 0.09f, 1.2f * loud);
		at += random.between(0.08f, 0.5f);
	}
	const float groan = random.around(88.0f, 0.3f);
	for (int k = 1; k <= 5; ++k) {
		add_tone(out, at + 0.1f, groan * k, groan * k * 0.72f, 0.6f, 0.25f, 0.30f, 0.30f / float(k));
	}
	clear_lows(out, 35.0f);
	set_loudness(out, 0.20f, 0.1f);
	fade_out(out, 0.8f);
	return out;
}

} // namespace

void list_nature(std::vector<Sound> &out) {
	const Sound own[] = {
		{ "wind_low", 2, true, wind_low }, { "wind_high", 1, true, wind_high }, { "wind_rush", 1, true, wind_rush },
		{ "leaves", 1, true, leaves }, { "drift", 1, true, drift }, { "bush", 1, true, bush }, { "twig", 5, false, twig },
		{ "rain_ground", 1, true, rain_ground }, { "rain_heavy", 1, true, rain_heavy }, { "rain_water", 1, true, rain_water },
		{ "rain_roof", 1, true, rain_roof }, { "rain_leaves", 1, true, rain_leaves },
		{ "thunder_near", 3, false, thunder_near }, { "thunder_far", 4, false, thunder_far },
		{ "wave_small", 5, false, wave_small }, { "wave_big", 4, false, wave_big }, { "lap", 6, false, lap },
		{ "surf", 1, true, surf }, { "open_water", 1, true, open_water },
		{ "stream", 1, true, stream }, { "rapids", 1, true, rapids }, { "underwater", 1, true, underwater },
		{ "volcano", 1, true, volcano }, { "lava", 4, false, lava }, { "ice", 5, false, ice },
	};
	out.insert(out.end(), std::begin(own), std::end(own));
}

} // namespace unp::audio
