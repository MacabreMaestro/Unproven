// What a body does: bare feet on every kind of ground, landing, wading, swimming, climbing.
//
// A bare step is three things: the heel's thud (low, felt more than heard), the skin's slap as the
// ball and the toes come down (short, 600 to 2500 Hz), and what the ground does (rustles, grinds,
// crunches). Walking rolls the foot down: hardly a slap. Running slaps it.

#include "core/audio/sounds.h"

namespace unp::audio {

namespace {

struct Ground {
	float thud;     // how much of the heel is heard
	float slap;     // of the skin
	float skin;     // Hz, the slap's pitch: high on hard ground
};

// The foot itself. `hard`: 0 walking softly, 1 running.
void add_foot(Samples &out, Random &random, const Ground &ground, float hard) {
	const float roll = mix(0.055f, 0.018f, hard) * random.between(0.85f, 1.15f); // s from the heel to the ball
	const float low = random.around(mix(78.0f, 92.0f, hard), 0.12f);
	add_tone(out, 0.002f, low * 1.7f, low * 0.8f, 0.018f, mix(0.006f, 0.002f, hard), mix(0.030f, 0.042f, hard), ground.thud * mix(0.13f, 0.30f, hard));
	add_burst(out, random, 0.0f, 260.0f, 150.0f, 0.8f, mix(0.006f, 0.002f, hard), 0.024f, ground.thud * mix(0.30f, 0.65f, hard));
	// The ball, then the toes: skin meets the ground and pushes the air out from under it.
	const float loud = ground.slap * mix(0.30f, 2.1f, hard);
	float at = roll;
	for (int i = 0; i < 3; ++i) {
		const float pitch = random.around(ground.skin * (i == 0 ? 0.8f : 1.1f), 0.18f);
		add_burst(out, random, at, pitch, pitch * 0.7f, 1.1f, mix(0.004f, 0.0008f, hard), mix(0.012f, 0.0085f, hard), loud * (i == 0 ? 1.0f : 0.45f));
		at += random.between(0.004f, 0.012f);
	}
	add_tone(out, roll, random.around(430.0f, 0.15f), 260.0f, 0.012f, 0.0015f, 0.011f, loud * 0.13f); // the hollow under the arch
}

// The swish of blades or grains the foot goes through.
void add_swish(Samples &out, Random &random, float from, float hertz, float to_hertz, float attack, float decay, float loud, float rough) {
	const std::size_t first = count_of(from);
	const std::size_t length = count_of(attack + decay * 6.0f);
	Filter band, top;
	top.set(9000.0f, 0.7f);
	Wander flutter(random, 70.0f);
	for (std::size_t i = 0; i < length && first + i < out.size(); ++i) {
		const float t = float(i) / float(kRate);
		if (i % 16 == 0) {
			band.set(mix(to_hertz, hertz, std::exp(-t / (attack + decay))), 0.75f);
		}
		const float grain = mix(1.0f, std::pow(flutter.next(), 2.0f) * 2.2f, rough);
		out[first + i] += top.low(band.band(random.white())) * strike(t, attack, decay) * grain * loud;
	}
}

void finish(Samples &out, float loudness) {
	clear_lows(out, 38.0f);
	set_loudness(out, loudness, 0.05f);
	fade_out(out, 0.03f);
}

// Loudness of a soft and a hard step. Low on purpose: a slap is short, and louder its peak would be bent flat.
constexpr float kSoft = 0.05f, kHard = 0.10f;

Samples step_grass(Random &random, float hard) {
	Samples out(count_of(0.42f));
	add_foot(out, random, { 1.0f, 0.42f, 900.0f }, hard);
	add_swish(out, random, 0.0f, 3600.0f, 5200.0f, 0.02f, mix(0.055f, 0.045f, hard), mix(0.27f, 0.62f, hard), 0.7f);
	add_swish(out, random, mix(0.07f, 0.03f, hard), 4600.0f, 3000.0f, 0.018f, 0.04f, mix(0.20f, 0.45f, hard), 0.8f);
	add_grains(out, random, 0.01f, 0.16f, [](float t) { return 170.0f * (1.0f - t); }, 3800.0f, 0.6f, 0.30f);
	finish(out, mix(kSoft, kHard, hard));
	return out;
}

Samples step_soil(Random &random, float hard) {
	Samples out(count_of(0.36f));
	add_foot(out, random, { 1.0f, 0.62f, 1050.0f }, hard);
	add_grains(out, random, 0.004f, 0.13f, [hard](float t) { return mix(220.0f, 420.0f, hard) * (1.0f - t); }, 2300.0f, 0.8f, 0.55f);
	add_swish(out, random, 0.006f, 1700.0f, 2600.0f, 0.012f, 0.035f, 0.30f, 0.8f);
	finish(out, mix(kSoft, kHard, hard));
	return out;
}

// Bare stone: a soft pad that gives, then the skin that rolls over it and lets go, and a grain of grit.
Samples step_rock(Random &random, float hard) {
	Samples out(count_of(0.40f));
	const float at = 0.004f;
	const float low = random.around(mix(96.0f, 112.0f, hard), 0.1f);
	add_tone(out, at, low * 1.5f, low, 0.02f, 0.005f, mix(0.030f, 0.040f, hard), mix(0.16f, 0.26f, hard));
	add_burst(out, random, at, 420.0f, 300.0f, 0.7f, 0.004f, 0.026f, mix(0.45f, 0.8f, hard));
	const float roll = at + mix(0.050f, 0.016f, hard) * random.between(0.85f, 1.15f);
	const float skin = random.around(980.0f, 0.15f);
	add_burst(out, random, roll, skin, skin * 0.7f, 0.7f, mix(0.007f, 0.003f, hard), mix(0.018f, 0.022f, hard), mix(0.35f, 0.95f, hard));
	add_burst(out, random, roll + random.between(0.012f, 0.022f), skin * 1.5f, skin, 0.7f, 0.006f, 0.016f, mix(0.16f, 0.32f, hard));
	add_swish(out, random, roll, 1500.0f, 2300.0f, 0.020f, 0.040f, mix(0.10f, 0.16f, hard), 0.4f);
	add_grains(out, random, roll, 0.12f, [](float t) { return 45.0f * (1.0f - t); }, 2600.0f, 0.5f, 0.10f, 0.001f, 0.004f);
	finish(out, mix(kSoft, kHard, hard));
	return out;
}

Samples step_sand(Random &random, float hard) {
	Samples out(count_of(0.46f));
	add_foot(out, random, { 0.85f, 0.10f, 700.0f }, hard);
	add_swish(out, random, 0.0f, 1500.0f, 3300.0f, mix(0.035f, 0.016f, hard), mix(0.06f, 0.05f, hard), 0.9f, 0.45f);
	add_swish(out, random, mix(0.10f, 0.05f, hard), 3400.0f, 5200.0f, 0.02f, 0.05f, mix(0.28f, 0.6f, hard), 0.6f); // grains that fall back
	add_grains(out, random, 0.0f, 0.2f, [](float t) { return 600.0f * (1.0f - t); }, 3600.0f, 0.7f, 0.2f, 0.0004f, 0.0012f);
	finish(out, mix(kSoft, kHard, hard) * 0.9f);
	return out;
}

// Snow: crystals break by the hundred as it is pressed together. Most as the heel goes in, a second
// time under the toes; the denser it gets the higher and tighter, with a creak underneath.
Samples step_snow(Random &random, float hard) {
	Samples out(count_of(0.55f));
	add_foot(out, random, { 0.55f, 0.05f, 700.0f }, hard);
	const float first = mix(0.17f, 0.10f, hard);
	const float second = mix(0.15f, 0.09f, hard);
	const auto press = [](float t) { return 1500.0f * std::sin(t * 3.1416f) * (0.35f + 0.65f * t); };
	add_grains(out, random, 0.0f, first, press, 1500.0f, 0.65f, 1.0f, 0.0008f, 0.0045f);
	add_grains(out, random, first * 0.85f, second, press, 2150.0f, 0.6f, 0.85f, 0.0007f, 0.0035f);
	add_grains(out, random, 0.01f, first + second, [](float t) { return 900.0f * (1.0f - t * 0.6f); }, 4300.0f, 0.5f, 0.25f, 0.0004f, 0.0012f);
	add_swish(out, random, 0.0f, 700.0f, 1300.0f, 0.03f, 0.055f, 0.40f, 0.9f);
	// The creak: crystals that slip past each other in little jerks, quicker and quicker.
	float t = random.between(0.02f, 0.05f);
	const float pitch = random.around(1150.0f, 0.2f);
	for (float gap = 0.0085f; t < first * 1.3f; t += gap, gap *= 0.965f) {
		add_burst(out, random, t, pitch, pitch * 1.3f, 5.0f, 0.0006f, 0.0022f, 0.36f * std::sin(std::min(t / (first * 1.3f), 1.0f) * 3.1416f));
	}
	finish(out, mix(kSoft * 1.1f, kHard, hard));
	return out;
}

// A vehicle's deck: a plate that sounds a little under the skin.
Samples step_metal(Random &random, float hard) {
	Samples out(count_of(0.50f));
	add_foot(out, random, { 0.8f, 0.85f, 1250.0f }, hard);
	add_ring(out, random, 0.003f, random.around(165.0f, 0.12f), 7, mix(0.06f, 0.10f, hard), mix(0.07f, 0.16f, hard), 0.74f);
	finish(out, mix(kSoft, kHard, hard));
	return out;
}

// Boards: a hollow knock.
Samples step_wood(Random &random, float hard) {
	Samples out(count_of(0.34f));
	add_foot(out, random, { 0.9f, 0.8f, 1100.0f }, hard);
	const float low = random.around(128.0f, 0.12f);
	add_ring(out, random, 0.003f, low, 5, 0.032f, mix(0.16f, 0.36f, hard), 0.7f);
	finish(out, mix(kSoft, kHard, hard));
	return out;
}

// Ground wet from the rain, or a film of water: it sticks to the skin and lets go of it.
Samples step_wet(Random &random, float hard) {
	Samples out(count_of(0.42f));
	add_foot(out, random, { 0.8f, 0.9f, 950.0f }, hard);
	add_burst(out, random, 0.02f, 1500.0f, 2900.0f, 0.8f, 0.006f, mix(0.018f, 0.028f, hard), mix(0.5f, 1.1f, hard));
	for (int i = 0; i < 9; ++i) {
		add_bubble(out, random.between(0.03f, 0.20f), random.between(1.0f, 3.2f), random.between(0.03f, 0.13f), 0.12f);
	}
	add_burst(out, random, 0.12f, 700.0f, 1500.0f, 3.0f, 0.014f, 0.012f, 0.4f); // lets go
	finish(out, mix(kSoft, kHard, hard));
	return out;
}

template <Samples (*Step)(Random &, float)>
Samples soft(Random &random, int) { return Step(random, random.between(0.0f, 0.18f)); }
template <Samples (*Step)(Random &, float)>
Samples hard(Random &random, int) { return Step(random, random.between(0.85f, 1.0f)); }

// Both feet and the body's weight at once; a hard step on the same ground goes with it.
Samples land(Random &random, int) {
	Samples out(count_of(0.6f));
	const float low = random.around(58.0f, 0.08f);
	add_tone(out, 0.0f, low * 1.9f, low * 0.75f, 0.03f, 0.003f, 0.070f, 0.55f);
	add_burst(out, random, 0.0f, 230.0f, 110.0f, 0.8f, 0.003f, 0.045f, 1.1f);
	add_burst(out, random, 0.012f, 700.0f, 420.0f, 0.9f, 0.002f, 0.016f, 1.0f);
	add_swish(out, random, 0.03f, 900.0f, 500.0f, 0.03f, 0.05f, 0.3f, 0.5f);
	finish(out, 0.12f);
	return out;
}

// Pushing off.
Samples jump(Random &random, int) {
	Samples out(count_of(0.3f));
	add_swish(out, random, 0.0f, 900.0f, 2100.0f, 0.03f, 0.03f, 0.4f, 0.5f);
	add_burst(out, random, 0.03f, 1100.0f, 1500.0f, 1.0f, 0.002f, 0.010f, 0.35f);
	add_tone(out, 0.01f, 90.0f, 120.0f, 0.03f, 0.012f, 0.025f, 0.12f);
	finish(out, 0.05f);
	return out;
}

// Feet that slide down a slope: grit rolling along under them.
Samples slide(Random &random, int) {
	Samples out(count_of(3.6f));
	add_grains(out, random, 0.0f, 3.6f, [](float) { return 420.0f; }, 2300.0f, 1.0f, 0.4f);
	Filter band;
	band.set(1300.0f, 0.6f);
	Wander rough(random, 26.0f), slow(random, 3.0f);
	for (float &s : out) {
		s += band.band(random.white()) * mix(0.10f, 0.42f, rough.next()) * mix(0.6f, 1.0f, slow.next());
	}
	clear_lows(out, 60.0f);
	close_loop(out, 0.6f);
	set_loudness(out, 0.12f, 0.4f);
	return out;
}

// ------------------------------------------------------------------ in water

// Water thrown up and falling back. `size`: 0 a foot, 1 a whole body.
Samples splash(Random &random, float size) {
	Samples out(count_of(mix(0.8f, 2.4f, size)));
	add_burst(out, random, 0.0f, mix(620.0f, 260.0f, size), mix(1500.0f, 700.0f, size), 0.6f, mix(0.012f, 0.008f, size), mix(0.05f, 0.16f, size), 0.9f);
	add_burst(out, random, mix(0.02f, 0.05f, size), mix(2600.0f, 1900.0f, size), 4200.0f, 0.6f, mix(0.02f, 0.05f, size), mix(0.09f, 0.32f, size), 0.42f);
	if (size > 0.5f) {
		add_tone(out, 0.0f, 120.0f, 48.0f, 0.05f, 0.006f, 0.09f, 0.30f);
	}
	const int bubbles = int(mix(26.0f, 150.0f, size));
	for (int i = 0; i < bubbles; ++i) {
		const float t = mix(0.03f, 0.1f, size) + std::pow(random.share(), 1.5f) * mix(0.42f, 1.7f, size);
		const float r = mix(0.8f, mix(4.0f, 9.0f, size), std::pow(random.share(), 2.2f));
		add_bubble(out, t, r, random.between(0.05f, 0.20f) * std::exp(-t * mix(2.2f, 0.9f, size)), random.between(0.05f, 0.2f));
	}
	clear_lows(out, 45.0f);
	set_loudness(out, mix(0.13f, 0.24f, size), 0.08f);
	fade_out(out, mix(0.2f, 0.6f, size));
	return out;
}
Samples splash_small(Random &random, int) { return splash(random, random.between(0.0f, 0.12f)); }
Samples splash_big(Random &random, int) { return splash(random, random.between(0.9f, 1.0f)); }

// Legs that push through water that comes up to the shins or higher: it is shoved along, swells
// round them and runs together behind. Nothing strikes anything.
Samples wade(Random &random, int) {
	Samples out(count_of(1.25f));
	add_swish(out, random, 0.0f, 480.0f, 900.0f, random.between(0.13f, 0.18f), 0.15f, 0.9f, 0.5f);
	add_swish(out, random, 0.07f, 1300.0f, 2300.0f, 0.15f, 0.13f, 0.34f, 0.7f);
	add_swish(out, random, 0.32f, 1000.0f, 620.0f, 0.12f, 0.14f, 0.30f, 0.6f);
	for (int i = 0; i < 38; ++i) {
		const float t = 0.08f + std::pow(random.share(), 1.2f) * 0.85f;
		add_bubble(out, t, mix(1.0f, 5.0f, std::pow(random.share(), 2.0f)), random.between(0.02f, 0.10f) * std::exp(-t * 1.3f), 0.12f);
	}
	clear_lows(out, 140.0f);
	set_loudness(out, 0.11f, 0.15f);
	fade_out(out, 0.3f);
	return out;
}

// An arm that pulls through the water: a long, soft rush, then drops and bubbles in its wake.
Samples swim(Random &random, int) {
	Samples out(count_of(1.6f));
	add_swish(out, random, 0.0f, 620.0f, 1050.0f, 0.34f, 0.22f, 0.7f, 0.45f);
	add_swish(out, random, 0.14f, 1700.0f, 2600.0f, 0.26f, 0.20f, 0.24f, 0.7f);
	for (int i = 0; i < 34; ++i) {
		const float t = 0.12f + std::pow(random.share(), 1.3f) * 0.8f;
		add_bubble(out, t, mix(1.0f, 6.0f, std::pow(random.share(), 2.0f)), random.between(0.02f, 0.09f) * std::exp(-t * 1.2f), 0.12f);
	}
	clear_lows(out, 180.0f);
	set_loudness(out, 0.08f, 0.25f);
	fade_out(out, 0.3f);
	return out;
}

// The same under water: only the push and the bubbles, dull.
Samples swim_under(Random &random, int) {
	Samples out(count_of(1.7f));
	add_swish(out, random, 0.0f, 330.0f, 460.0f, 0.42f, 0.26f, 1.0f, 0.35f);
	float t = 0.15f;
	while (t < 1.1f) {
		add_bubble(out, t, random.between(2.5f, 7.0f), random.between(0.02f, 0.07f), 0.2f);
		t += random.between(0.03f, 0.12f);
	}
	Filter dull;
	dull.set(1100.0f, 0.7f);
	for (float &s : out) {
		s = dull.low(s);
	}
	clear_lows(out, 150.0f);
	set_loudness(out, 0.07f, 0.3f);
	fade_out(out, 0.3f);
	return out;
}

// ------------------------------------------------------------------ climbing

// A hand closes round a rung, or a foot is set on it.
Samples rung(Random &random, int) {
	Samples out(count_of(0.5f));
	const float at = 0.004f;
	add_burst(out, random, at, random.around(820.0f, 0.2f), 600.0f, 1.2f, 0.0015f, 0.010f, 0.55f);
	add_tone(out, at, 190.0f, 130.0f, 0.02f, 0.002f, 0.020f, 0.16f);
	add_ring(out, random, at, random.around(390.0f, 0.12f), 5, 0.11f, 0.13f, 0.66f);
	finish(out, 0.11f);
	return out;
}

// Up over an edge: the hands, the body dragged after them, a foot.
Samples mantle(Random &random, int) {
	Samples out(count_of(0.9f));
	for (const float t : { 0.0f, random.between(0.05f, 0.09f) }) {
		add_burst(out, random, t, 950.0f, 700.0f, 1.0f, 0.0015f, 0.010f, 0.6f);
		add_tone(out, t, 170.0f, 110.0f, 0.02f, 0.002f, 0.024f, 0.14f);
	}
	add_swish(out, random, 0.14f, 800.0f, 1300.0f, 0.13f, 0.07f, 0.5f, 0.75f);
	add_swish(out, random, 0.36f, 1100.0f, 700.0f, 0.08f, 0.06f, 0.4f, 0.8f);
	finish(out, 0.12f);
	return out;
}

} // namespace

void list_steps(std::vector<Sound> &out) {
	const Sound own[] = {
		{ "step_grass_soft", 6, false, soft<step_grass> }, { "step_grass_hard", 6, false, hard<step_grass> },
		{ "step_soil_soft", 6, false, soft<step_soil> }, { "step_soil_hard", 6, false, hard<step_soil> },
		{ "step_rock_soft", 6, false, soft<step_rock> }, { "step_rock_hard", 6, false, hard<step_rock> },
		{ "step_sand_soft", 6, false, soft<step_sand> }, { "step_sand_hard", 6, false, hard<step_sand> },
		{ "step_snow_soft", 6, false, soft<step_snow> }, { "step_snow_hard", 6, false, hard<step_snow> },
		{ "step_metal_soft", 6, false, soft<step_metal> }, { "step_metal_hard", 6, false, hard<step_metal> },
		{ "step_wood_soft", 6, false, soft<step_wood> }, { "step_wood_hard", 6, false, hard<step_wood> },
		{ "step_wet_soft", 6, false, soft<step_wet> }, { "step_wet_hard", 6, false, hard<step_wet> },
		{ "land", 3, false, land }, { "jump", 3, false, jump }, { "slide", 1, true, slide },
		{ "splash_small", 6, false, splash_small }, { "splash_big", 3, false, splash_big },
		{ "wade", 6, false, wade }, { "swim", 5, false, swim }, { "swim_under", 4, false, swim_under },
		{ "rung", 6, false, rung }, { "mantle", 3, false, mantle },
	};
	out.insert(out.end(), std::begin(own), std::end(own));
}

} // namespace unp::audio
