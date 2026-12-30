// What moves on vehicles: engines, wheels, motors, gears, hydraulics, pistons, rails, controls, and metal that is
// struck or dragged.
//
// The loops are the sound at full speed; slower is lower (pitch_scale), as a real motor's is. Every
// tone in them makes a whole number of turns in the loop, so there is no seam.

#include "core/audio/sounds.h"

namespace unp::audio {

namespace {

constexpr float kLoop = 3.0f; // seconds; tones are multiples of a third of a hertz

float whole(float hertz) { return std::round(hertz * kLoop) / kLoop; }

// A steady tone with overtones: `steep` how quickly they get quieter.
void add_hum(Samples &out, Random &random, float hertz, int overtones, float steep, float loud, float beat = 0.0f, float depth = 0.0f) {
	const float at = whole(hertz);
	const float pulse = whole(beat);
	std::vector<float> phases;
	for (int k = 0; k < overtones; ++k) {
		phases.push_back(random.share() * kTurn);
	}
	for (std::size_t i = 0; i < out.size(); ++i) {
		const double t = double(i) / double(kRate);
		float s = 0.0f;
		for (int k = 1; k <= overtones; ++k) {
			if (at * float(k) < 15000.0f) {
				s += float(std::sin(std::fmod(t * double(at) * k, 1.0) * 6.283185307179586 + phases[std::size_t(k - 1)])) / std::pow(float(k), steep);
			}
		}
		const float level = 1.0f - depth * (0.5f + 0.5f * float(std::sin(std::fmod(t * double(pulse), 1.0) * 6.283185307179586)));
		out[i] += s * level * loud;
	}
}

// Noise for a loop, closed on its own so that the tones keep their turns.
void add_hiss(Samples &out, Random &random, float hertz, float q, float loud, float flutter = 8.0f, float depth = 0.3f) {
	Samples noise(out.size() + count_of(0.4f));
	Filter band;
	band.set(hertz, q);
	Wander level(random, flutter);
	for (float &s : noise) {
		s = band.band(random.white()) * loud * mix(1.0f - depth, 1.0f, level.next());
	}
	close_loop(noise, 0.4f);
	for (std::size_t i = 0; i < out.size() && i < noise.size(); ++i) {
		out[i] += noise[i];
	}
}

// Teeth that meet: `teeth` a second, one wheel of `round` teeth a little out of true.
void add_teeth(Samples &out, Random &random, float teeth, int round, float hertz, float q, float decay, float loud) {
	const int turns = std::max(1, int(std::round(teeth * kLoop / float(round))));
	const int count = turns * round;
	std::vector<float> own(std::size_t(round), 1.0f);
	for (float &o : own) {
		o = random.between(0.55f, 1.0f);
	}
	const std::size_t length = out.size();
	Samples tooth(count_of(decay * 7.0f));
	add_burst(tooth, random, 0.0f, hertz, hertz * 0.8f, q, 0.0004f, decay, 1.0f);
	add_tone(tooth, 0.0f, hertz * 0.9f, hertz * 0.85f, 0.01f, 0.0004f, decay * 1.2f, 0.6f);
	for (int i = 0; i < count; ++i) {
		const std::size_t at = std::size_t(double(i) / count * double(length));
		const float level = loud * own[std::size_t(i % round)] * random.between(0.85f, 1.0f);
		for (std::size_t k = 0; k < tooth.size(); ++k) {
			out[(at + k) % length] += tooth[k] * level;
		}
	}
}

Samples running(Samples &out, float loudness) {
	set_loudness(out, loudness, 0.5f);
	return std::move(out);
}

// ------------------------------------------------------------------ engines and wheels

// The strokes of an engine: `fires` a second, by six cylinders that are not quite alike. Each is a push
// into the exhaust that rings in it at `hertz`, and a knock of metal.
void add_strokes(Samples &out, Random &random, float fires, float hertz, float decay, float push, float knock) {
	constexpr int kCylinders = 6;
	const int count = std::max(1, int(std::round(fires * kLoop / float(kCylinders)))) * kCylinders;
	std::vector<Samples> own;
	for (int i = 0; i < kCylinders; ++i) {
		Samples stroke(count_of(decay * 8.0f));
		const float at = hertz * random.between(0.96f, 1.04f), loud = random.between(0.8f, 1.0f);
		add_tone(stroke, 0.0f, at * 1.5f, at, decay * 0.4f, decay * 0.12f, decay, push * loud);
		add_tone(stroke, 0.0f, at * 2.7f, at * 2.2f, decay * 0.3f, decay * 0.06f, decay * 0.5f, push * loud * 0.6f);
		add_burst(stroke, random, 0.0f, at * 6.0f, at * 3.0f, 0.7f, decay * 0.05f, decay * 0.45f, push * loud * 0.8f);
		add_burst(stroke, random, decay * 0.15f, 2100.0f, 1600.0f, 1.6f, 0.0004f, 0.0022f, knock * random.between(0.5f, 1.0f));
		own.push_back(std::move(stroke));
	}
	const std::size_t length = out.size();
	for (int i = 0; i < count; ++i) {
		const std::size_t at = std::size_t(double(i) / count * double(length));
		const Samples &stroke = own[std::size_t(i % kCylinders)];
		const float level = random.between(0.88f, 1.0f);
		for (std::size_t k = 0; k < stroke.size(); ++k) {
			out[(at + k) % length] += stroke[k] * level;
		}
	}
}

// Takes away the lows of a loop without a seam: the filter has run through it once before.
void clear_lows_round(Samples &out, float hertz) {
	Filter filter;
	filter.set(hertz, 0.7f);
	for (const float s : out) {
		filter.run(s);
	}
	for (float &s : out) {
		s = filter.high(s);
	}
}

// An engine whose strokes can be told apart: 20 a second.
Samples engine_low(Random &random, int) {
	Samples out(count_of(kLoop));
	add_strokes(out, random, 20.0f, 105.0f, 0.016f, 0.9f, 0.55f);
	add_hiss(out, random, 420.0f, 0.5f, 0.10f, 7.0f, 0.4f);
	clear_lows_round(out, 30.0f);
	return running(out, 0.15f);
}

// One whose strokes run together into a tone: 90 a second.
Samples engine_high(Random &random, int) {
	Samples out(count_of(kLoop));
	add_strokes(out, random, 90.0f, 175.0f, 0.0062f, 0.8f, 0.30f);
	add_hum(out, random, 45.0f, 10, 0.9f, 0.16f, 15.0f, 0.2f);
	add_hiss(out, random, 700.0f, 0.5f, 0.12f, 9.0f, 0.35f);
	clear_lows_round(out, 35.0f);
	return running(out, 0.15f);
}

// The air it draws in and blows out when it works hard, as many beats a second as engine_high.
Samples engine_roar(Random &random, int) {
	Samples out(count_of(kLoop));
	add_hiss(out, random, 520.0f, 0.6f, 0.75f, 12.0f, 0.35f);
	add_hiss(out, random, 1500.0f, 0.5f, 0.30f, 15.0f, 0.4f);
	for (std::size_t i = 0; i < out.size(); ++i) {
		const float beat = float(std::sin(std::fmod(double(i) / double(kRate) * 90.0, 1.0) * 6.283185307179586));
		out[i] *= 0.55f + 0.45f * beat;
	}
	add_hum(out, random, 90.0f, 7, 0.8f, 0.14f);
	return running(out, 0.13f);
}

// The starter turns it over, and it catches.
Samples engine_start(Random &random, int) {
	Samples out(count_of(1.3f));
	for (int i = 0; i < 5; ++i) { // each compression slows the starter
		const float at = 0.03f + 0.105f * float(i);
		add_tone(out, at, 330.0f, 250.0f, 0.05f, 0.012f, 0.045f, 0.32f);
		add_tone(out, at, 665.0f, 500.0f, 0.05f, 0.012f, 0.035f, 0.16f);
		add_burst(out, random, at, 1500.0f, 900.0f, 1.2f, 0.010f, 0.040f, 0.45f);
	}
	add_burst(out, random, 0.0f, 2600.0f, 1500.0f, 2.0f, 0.0006f, 0.006f, 0.8f); // it engages
	float at = 0.50f;
	for (int i = 0; i < 9; ++i) { // the first strokes, quicker and quicker
		const float loud = mix(1.0f, 0.35f, float(i) / 8.0f);
		add_tone(out, at, 160.0f, 95.0f, 0.02f, 0.003f, 0.028f, 0.8f * loud);
		add_burst(out, random, at, 620.0f, 300.0f, 0.7f, 0.003f, 0.022f, 0.9f * loud);
		at += mix(0.085f, 0.040f, float(i) / 8.0f);
	}
	clear_lows(out, 35.0f);
	set_loudness(out, 0.15f, 0.2f);
	fade_out(out, 0.25f);
	return out;
}

// Its last strokes, further and further apart, and it shakes on its mounts.
Samples engine_stop(Random &random, int) {
	Samples out(count_of(1.1f));
	float at = 0.01f, wait = 0.060f;
	for (int i = 0; i < 7; ++i) {
		const float loud = mix(0.8f, 0.3f, float(i) / 6.0f);
		add_tone(out, at, 120.0f, 75.0f, 0.02f, 0.004f, 0.030f, loud);
		add_burst(out, random, at, 420.0f, 260.0f, 0.8f, 0.004f, 0.020f, loud * 0.7f);
		at += wait;
		wait *= 1.22f;
	}
	add_ring(out, random, at, 210.0f, 4, 0.05f, 0.30f, 0.6f);
	clear_lows(out, 35.0f);
	set_loudness(out, 0.11f, 0.2f);
	fade_out(out, 0.25f);
	return out;
}

// Gears and shafts between the engine and the wheels.
Samples driveline(Random &random, int) {
	Samples out(count_of(kLoop));
	add_hum(out, random, 310.0f, 4, 1.4f, 0.30f, 23.0f, 0.35f);
	add_hum(out, random, 412.0f, 3, 1.5f, 0.16f, 17.0f, 0.4f);
	add_hiss(out, random, 900.0f, 0.7f, 0.12f, 12.0f, 0.5f);
	return running(out, 0.09f);
}

// Big tires over open ground: air, tread, and the grit under them.
Samples wheels_roll(Random &random, int) {
	Samples out(count_of(kLoop) + count_of(0.4f));
	Pink pink;
	Filter low, high;
	low.set(210.0f, 0.6f);
	high.set(900.0f, 0.6f);
	Wander bumps(random, 9.0f);
	for (float &s : out) {
		const float in = pink.next(random);
		s = low.band(in) * mix(1.0f, 1.9f, bumps.next()) + high.band(in) * 0.45f;
	}
	add_grains(out, random, 0.0f, kLoop + 0.4f, [](float) { return 150.0f; }, 2300.0f, 0.9f, 0.16f);
	close_loop(out, 0.4f);
	return running(out, 0.12f);
}

// The same tires on rock and ice: their tread hums, and nothing gives under them.
Samples wheels_rock(Random &random, int) {
	Samples out(count_of(kLoop) + count_of(0.4f));
	Pink pink;
	Filter low, high;
	low.set(170.0f, 0.8f);
	high.set(720.0f, 0.8f);
	for (float &s : out) {
		const float in = pink.next(random);
		s = low.band(in) * 1.1f + high.band(in) * 0.5f;
	}
	close_loop(out, 0.4f);
	add_hum(out, random, 118.0f, 5, 1.2f, 0.10f, 9.0f, 0.3f);
	return running(out, 0.11f);
}

// In sand, snow and mud: they sink in and press it together.
Samples wheels_loose(Random &random, int) {
	Samples out(count_of(kLoop) + count_of(0.4f));
	Pink pink;
	Filter low, high;
	low.set(150.0f, 0.6f);
	high.set(1500.0f, 0.5f);
	Wander gives(random, 6.0f);
	for (float &s : out) {
		const float in = pink.next(random);
		s = low.band(in) * 0.7f + high.band(in) * mix(0.25f, 0.8f, gives.next());
	}
	add_grains(out, random, 0.0f, kLoop + 0.4f, [](float) { return 620.0f; }, 1250.0f, 0.8f, 0.14f);
	close_loop(out, 0.4f);
	return running(out, 0.11f);
}

// Tires that slide over it: they tear at the ground and throw it up.
Samples wheels_slip(Random &random, int) {
	Samples out(count_of(kLoop) + count_of(0.4f));
	Filter low, high;
	low.set(480.0f, 0.8f);
	high.set(1900.0f, 0.6f);
	Wander tear(random, 24.0f);
	for (float &s : out) {
		const float in = random.white();
		s = (low.band(in) * 0.9f + high.band(in) * 0.35f) * mix(0.45f, 1.0f, tear.next());
	}
	add_grains(out, random, 0.0f, kLoop + 0.4f, [](float) { return 420.0f; }, 1700.0f, 1.1f, 0.5f);
	close_loop(out, 0.4f);
	return running(out, 0.13f);
}

// On rock they squeal: the rubber sticks and lets go, a little differently each time.
Samples wheels_squeal(Random &random, int) {
	Samples out(count_of(kLoop) + count_of(0.4f));
	Filter low, tone, over;
	low.set(520.0f, 0.8f);
	tone.set(810.0f, 9.0f);
	over.set(1630.0f, 9.0f);
	Wander tear(random, 14.0f);
	for (float &s : out) {
		const float in = random.white();
		s = low.band(in) * 0.35f + (tone.band(in) * 0.9f + over.band(in) * 0.4f) * mix(0.5f, 1.0f, tear.next());
	}
	close_loop(out, 0.4f);
	return running(out, 0.12f);
}

// A gear goes in: the fork slides it over, and its teeth take up the load.
Samples gear_change(Random &random, int) {
	Samples out(count_of(0.45f));
	add_burst(out, random, 0.0f, 1500.0f, 900.0f, 1.2f, 0.002f, 0.014f, 0.35f);
	const float at = random.between(0.045f, 0.065f);
	add_burst(out, random, at, 900.0f, 300.0f, 0.8f, 0.0008f, 0.016f, 0.9f);
	add_ring(out, random, at, random.between(225.0f, 250.0f), 5, 0.045f, 0.35f, 0.6f);
	clear_lows(out, 45.0f);
	set_loudness(out, 0.13f, 0.08f);
	fade_out(out, 0.12f);
	return out;
}

// ------------------------------------------------------------------ motors

// A small servo: a quick electric whirr and its little gears.
Samples servo(Random &random, int) {
	Samples out(count_of(kLoop));
	add_hum(out, random, 236.0f, 9, 1.1f, 0.34f, 29.5f, 0.22f);
	add_hum(out, random, 236.0f * 7.0f, 3, 1.2f, 0.16f, 59.0f, 0.5f);
	add_hum(out, random, 239.0f, 5, 1.3f, 0.14f); // a second winding, a hair off: it lives
	add_teeth(out, random, 118.0f, 14, 2700.0f, 1.4f, 0.0016f, 0.42f);
	add_hiss(out, random, 3400.0f, 0.6f, 0.09f);
	return running(out, 0.11f);
}

// A heavy duty servo: a big motor under load, gears that grind.
Samples servo_heavy(Random &random, int) {
	Samples out(count_of(kLoop));
	add_hum(out, random, 62.0f, 14, 0.85f, 0.42f, 7.7f, 0.25f);
	add_hum(out, random, 62.0f * 6.0f, 4, 1.0f, 0.20f, 15.5f, 0.55f);
	add_teeth(out, random, 41.0f, 11, 760.0f, 1.8f, 0.0060f, 0.85f);
	add_teeth(out, random, 82.0f, 17, 1650.0f, 1.3f, 0.0028f, 0.30f);
	add_hiss(out, random, 620.0f, 0.5f, 0.28f, 11.0f, 0.5f);
	return running(out, 0.14f);
}

// A small hinge: a geared motor, lower than a servo, and the pin turning in its sleeve.
Samples hinge(Random &random, int) {
	Samples out(count_of(kLoop));
	add_hum(out, random, 148.0f, 8, 1.0f, 0.34f, 18.5f, 0.3f);
	add_hum(out, random, 148.0f * 5.0f, 2, 1.0f, 0.12f, 37.0f, 0.5f);
	add_teeth(out, random, 74.0f, 12, 1900.0f, 1.5f, 0.0022f, 0.45f);
	add_hiss(out, random, 1300.0f, 0.6f, 0.13f, 14.0f, 0.6f);
	return running(out, 0.11f);
}

// The pump and the oil that drive a heavy duty hinge's pistons.
Samples hydraulic(Random &random, int) {
	Samples out(count_of(kLoop));
	add_hum(out, random, 92.0f, 10, 0.95f, 0.30f, 11.5f, 0.2f);
	add_hum(out, random, 92.0f * 9.0f, 3, 1.1f, 0.15f, 23.0f, 0.35f); // the pump's nine pistons
	add_hiss(out, random, 2300.0f, 0.55f, 0.30f, 6.0f, 0.35f);
	add_hiss(out, random, 420.0f, 0.7f, 0.25f, 9.0f, 0.4f);
	return running(out, 0.13f);
}

// Big slow gears, for whatever is heavy: played along, its pitch is how quickly they turn.
Samples gears(Random &random, int) {
	Samples out(count_of(kLoop));
	add_teeth(out, random, 16.0f, 12, 520.0f, 2.2f, 0.012f, 1.0f);
	add_teeth(out, random, 32.0f, 9, 1150.0f, 1.8f, 0.0050f, 0.42f);
	add_hiss(out, random, 340.0f, 0.6f, 0.16f, 16.0f, 0.7f);
	return running(out, 0.12f);
}

// A carriage on its track: rollers, with a tick at every joint.
Samples carriage(Random &random, int) {
	Samples out(count_of(kLoop));
	add_hum(out, random, 110.0f, 7, 1.0f, 0.18f, 10.0f, 0.3f);
	add_hiss(out, random, 520.0f, 0.6f, 0.40f, 20.0f, 0.5f);
	add_hiss(out, random, 2500.0f, 0.8f, 0.10f, 20.0f, 0.6f);
	add_teeth(out, random, 10.0f, 2, 980.0f, 1.8f, 0.0075f, 0.75f);
	return running(out, 0.12f);
}

// ------------------------------------------------------------------ starts and stops

// A piston takes up its load: a valve snaps open and air rushes in.
Samples piston(Random &random, int) {
	Samples out(count_of(1.3f));
	add_burst(out, random, 0.0f, 1900.0f, 900.0f, 1.2f, 0.0005f, 0.007f, 1.0f);
	add_tone(out, 0.0f, 150.0f, 70.0f, 0.03f, 0.003f, 0.05f, 0.35f);
	add_burst(out, random, 0.015f, random.around(850.0f, 0.12f), 2900.0f, 0.65f, 0.10f, random.between(0.15f, 0.21f), 1.05f);
	add_burst(out, random, 0.03f, 4800.0f, 6200.0f, 0.6f, 0.06f, 0.16f, 0.20f);
	add_burst(out, random, 0.02f, 210.0f, 330.0f, 0.8f, 0.09f, 0.12f, 0.6f);
	clear_lows(out, 38.0f);
	set_loudness(out, 0.16f, 0.12f);
	fade_out(out, 0.3f);
	return out;
}

// It arrives: the heavy knock of metal, then the pressure let off.
Samples piston_end(Random &random, int) {
	Samples out(count_of(1.5f));
	add_tone(out, 0.0f, 118.0f, 52.0f, 0.03f, 0.002f, 0.075f, 0.6f);
	add_burst(out, random, 0.0f, 900.0f, 380.0f, 0.8f, 0.0008f, 0.016f, 1.0f);
	add_ring(out, random, 0.0f, random.around(205.0f, 0.08f), 7, 0.15f, 0.40f, 0.72f);
	add_burst(out, random, 0.09f, 3600.0f, random.around(1700.0f, 0.15f), 0.6f, 0.03f, 0.17f, 0.62f);
	clear_lows(out, 38.0f);
	set_loudness(out, 0.18f, 0.08f);
	fade_out(out, 0.4f);
	return out;
}

// A small joint: a relay as it starts, a light knock as it comes to rest.
Samples joint_start(Random &random, int) {
	Samples out(count_of(0.25f));
	add_burst(out, random, 0.0f, 3100.0f, 2200.0f, 1.5f, 0.0003f, 0.0022f, 1.0f);
	add_burst(out, random, random.between(0.009f, 0.015f), 2100.0f, 1500.0f, 1.5f, 0.0004f, 0.0035f, 0.7f);
	add_ring(out, random, 0.0f, random.around(620.0f, 0.1f), 4, 0.022f, 0.25f, 0.7f);
	clear_lows(out, 80.0f);
	set_loudness(out, 0.10f, 0.03f);
	fade_out(out, 0.04f);
	return out;
}

Samples joint_stop(Random &random, int) {
	Samples out(count_of(0.40f));
	add_burst(out, random, 0.0f, 1250.0f, 700.0f, 1.1f, 0.0006f, 0.006f, 1.0f);
	add_tone(out, 0.0f, 230.0f, 130.0f, 0.02f, 0.0015f, 0.026f, 0.7f);
	add_ring(out, random, 0.0f, random.around(410.0f, 0.1f), 5, 0.055f, 0.28f, 0.7f);
	clear_lows(out, 60.0f);
	set_loudness(out, 0.11f, 0.04f);
	fade_out(out, 0.08f);
	return out;
}

// ------------------------------------------------------------------ controls

// Something small that snaps over: `hertz` its body, `second` seconds until it settles.
Samples snap(Random &random, float hertz, float second, float loudness) {
	Samples out(count_of(0.22f));
	add_burst(out, random, 0.0f, hertz * 2.4f, hertz * 1.6f, 1.4f, 0.0002f, 0.0016f, 0.8f);
	add_ring(out, random, 0.0f, hertz, 4, 0.014f, 0.4f, 0.6f);
	if (second > 0.0f) {
		add_burst(out, random, second, hertz * 1.7f, hertz, 1.4f, 0.0003f, 0.0030f, 1.0f);
		add_ring(out, random, second, hertz * 0.72f, 4, 0.020f, 0.5f, 0.6f);
	}
	clear_lows(out, 90.0f);
	set_loudness(out, loudness, 0.025f);
	fade_out(out, 0.04f);
	return out;
}
Samples flip(Random &random, int) { return snap(random, random.around(1050.0f, 0.06f), random.between(0.011f, 0.016f), 0.13f); }
Samples button_down(Random &random, int) { return snap(random, random.around(760.0f, 0.05f), random.between(0.007f, 0.010f), 0.11f); }
Samples button_up(Random &random, int) { return snap(random, random.around(1020.0f, 0.05f), 0.0f, 0.075f); }
Samples detent(Random &random, int) { return snap(random, random.around(1550.0f, 0.05f), 0.0f, 0.06f); }

// A slider's knob a little way along its slot.
Samples notch(Random &random, int) {
	Samples out(count_of(0.16f));
	add_burst(out, random, 0.0f, random.around(1900.0f, 0.1f), 2300.0f, 0.9f, 0.012f, 0.014f, 0.7f);
	add_burst(out, random, 0.018f, 1200.0f, 900.0f, 1.5f, 0.0006f, 0.0035f, 0.6f);
	clear_lows(out, 120.0f);
	set_loudness(out, 0.05f, 0.03f);
	fade_out(out, 0.04f);
	return out;
}

// ------------------------------------------------------------------ whole vehicles

// Metal struck. `size` 0..1: a panel, or tonnes.
Samples hit(Random &random, float size) {
	Samples out(count_of(mix(0.8f, 1.9f, size)));
	const float low = random.around(mix(260.0f, 92.0f, size), 0.18f);
	add_burst(out, random, 0.0f, mix(2100.0f, 1000.0f, size), mix(900.0f, 320.0f, size), 0.6f, 0.0006f, mix(0.010f, 0.028f, size), 1.4f);
	add_tone(out, 0.0f, mix(170.0f, 95.0f, size), mix(90.0f, 40.0f, size), 0.03f, 0.0015f, mix(0.04f, 0.13f, size), mix(0.6f, 1.3f, size));
	add_ring(out, random, 0.0f, low, 11, mix(0.12f, 0.30f, size), mix(0.42f, 0.36f, size), 0.83f);
	for (int i = 0; i < 3; ++i) { // it settles
		add_burst(out, random, random.between(0.04f, 0.22f), random.around(1500.0f, 0.5f), 800.0f, 1.2f, 0.0006f, 0.006f, random.between(0.1f, 0.3f));
	}
	clear_lows(out, 36.0f);
	set_loudness(out, mix(0.16f, 0.24f, size), 0.06f);
	fade_out(out, 0.3f);
	return out;
}
Samples hit_small(Random &random, int) { return hit(random, random.between(0.0f, 0.25f)); }
Samples hit_big(Random &random, int) { return hit(random, random.between(0.8f, 1.0f)); }

// Metal dragged over the ground.
Samples scrape(Random &random, int) {
	Samples out(count_of(4.6f));
	add_grains(out, random, 0.0f, 4.6f, [](float) { return 260.0f; }, 1500.0f, 1.0f, 0.75f, 0.0008f, 0.005f);
	Filter one, two, three;
	Wander rough(random, 34.0f), slow(random, 4.0f), pitch(random, 3.0f);
	const float plate = 640.0f;
	for (std::size_t i = 0; i < out.size(); ++i) {
		const float p = pitch.next();
		if (i % 32 == 0) {
			one.set(plate * mix(0.92f, 1.08f, p), 5.0f);
			two.set(plate * 2.31f * mix(1.05f, 0.95f, p), 5.0f);
			three.set(330.0f, 0.6f);
		}
		const float w = random.white() * mix(0.25f, 1.0f, rough.next()) * mix(0.6f, 1.0f, slow.next());
		out[i] += one.band(w) * 0.8f + two.band(w) * 0.5f + three.band(w) * 0.8f;
	}
	clear_lows(out, 70.0f);
	close_loop(out, 0.6f);
	set_loudness(out, 0.14f, 0.5f);
	return out;
}

// A vehicle set down in the world, and one taken away again.
Samples placed(Random &random, int) {
	Samples out(count_of(1.3f));
	add_burst(out, random, 0.0f, 420.0f, 1500.0f, 0.7f, 0.20f, 0.06f, 0.6f);
	const float at = 0.24f;
	add_tone(out, at, 120.0f, 46.0f, 0.04f, 0.002f, 0.12f, 1.2f);
	add_burst(out, random, at, 800.0f, 260.0f, 0.7f, 0.0008f, 0.020f, 0.9f);
	add_ring(out, random, at, 175.0f, 8, 0.16f, 0.30f, 0.78f);
	clear_lows(out, 36.0f);
	set_loudness(out, 0.18f, 0.08f);
	fade_out(out, 0.3f);
	return out;
}
Samples cleared(Random &random, int) {
	Samples out(count_of(1.0f));
	add_burst(out, random, 0.0f, 1100.0f, 700.0f, 1.0f, 0.0008f, 0.012f, 0.6f);
	add_ring(out, random, 0.0f, 260.0f, 6, 0.08f, 0.18f, 0.75f);
	add_burst(out, random, 0.01f, 1900.0f, 300.0f, 0.7f, 0.10f, 0.16f, 0.8f);
	clear_lows(out, 60.0f);
	set_loudness(out, 0.13f, 0.1f);
	fade_out(out, 0.3f);
	return out;
}

} // namespace

void list_machines(std::vector<Sound> &out) {
	const Sound own[] = {
		{ "servo", 1, true, servo }, { "servo_heavy", 1, true, servo_heavy }, { "hinge", 1, true, hinge }, { "hydraulic", 1, true, hydraulic },
		{ "gears", 1, true, gears }, { "carriage", 1, true, carriage },
		{ "piston", 4, false, piston }, { "piston_end", 4, false, piston_end }, { "joint_start", 3, false, joint_start }, { "joint_stop", 4, false, joint_stop },
		{ "switch", 3, false, flip }, { "button_down", 3, false, button_down }, { "button_up", 3, false, button_up },
		{ "knob", 4, false, detent }, { "slider", 4, false, notch },
		{ "hit_small", 5, false, hit_small }, { "hit_big", 4, false, hit_big }, { "scrape", 1, true, scrape },
		{ "engine_low", 1, true, engine_low }, { "engine_high", 1, true, engine_high }, { "engine_roar", 1, true, engine_roar },
		{ "engine_start", 2, false, engine_start }, { "engine_stop", 2, false, engine_stop },
		{ "driveline", 1, true, driveline }, { "wheels_roll", 1, true, wheels_roll }, { "wheels_slip", 1, true, wheels_slip },
		{ "wheels_rock", 1, true, wheels_rock }, { "wheels_loose", 1, true, wheels_loose }, { "wheels_squeal", 1, true, wheels_squeal }, { "gear_change", 3, false, gear_change },
		{ "placed", 1, false, placed }, { "cleared", 1, false, cleared },
	};
	out.insert(out.end(), std::begin(own), std::end(own));
}

} // namespace unp::audio
