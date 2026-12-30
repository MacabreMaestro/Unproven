#pragma once
// What the game's sounds are made of (sounds.h): noise, filters, tones that ring out, bubbles.
// Everything is computed; there are no recordings. The same seed gives the same sound everywhere.

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <vector>

namespace unp::audio {

inline constexpr int kRate = 44100; // samples per second
inline constexpr float kTurn = 6.2831853f;

using Samples = std::vector<float>;

inline std::size_t count_of(float seconds) { return std::size_t(std::max(seconds, 0.0f) * float(kRate)); }
inline float mix(float a, float b, float t) { return a + (b - a) * t; }
inline float smooth(float a, float b, float x) {
	const float t = std::clamp((x - a) / (b - a), 0.0f, 1.0f);
	return t * t * (3.0f - 2.0f * t);
}

class Random {
public:
	explicit Random(std::uint64_t seed) : m_state(seed * 0x9E3779B97F4A7C15ull + 0x632BE59BD9B4E019ull) {}
	std::uint32_t next() { // splitmix64
		std::uint64_t z = (m_state += 0x9E3779B97F4A7C15ull);
		z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ull;
		z = (z ^ (z >> 27)) * 0x94D049BB133111EBull;
		return std::uint32_t((z ^ (z >> 31)) >> 32);
	}
	float share() { return float(next() >> 8) * (1.0f / 16777216.0f); } // 0..1
	float between(float a, float b) { return a + (b - a) * share(); }
	float around(float middle, float spread) { return middle * std::exp2(between(-spread, spread)); } // spread in octaves
	float white() { return share() * 2.0f - 1.0f; }
	// Seconds to the next of events that come `rate` times a second, without a pattern.
	float wait(float rate) { return -std::log(1.0f - share() * 0.99999f) / std::max(rate, 1e-4f); }

private:
	std::uint64_t m_state;
};

// Noise with as much in every octave (Paul Kellet's filter): how wind, water and fire sound.
class Pink {
public:
	float next(Random &random) {
		const float w = random.white();
		m_a = 0.99765f * m_a + w * 0.0990460f;
		m_b = 0.96300f * m_b + w * 0.2965164f;
		m_c = 0.57000f * m_c + w * 1.0526913f;
		return (m_a + m_b + m_c + w * 0.1848f) * 0.25f;
	}

private:
	float m_a = 0, m_b = 0, m_c = 0;
};

// A filter whose pitch may change with every sample (state variable, trapezoidal: stable at any).
class Filter {
public:
	// `q`: 0.7 plain, more rings.
	void set(float hertz, float q) {
		const float g = std::tan(kTurn * 0.5f * std::clamp(hertz, 5.0f, float(kRate) * 0.45f) / float(kRate));
		m_k = 1.0f / std::max(q, 0.1f);
		m_a1 = 1.0f / (1.0f + g * (g + m_k));
		m_a2 = g * m_a1;
		m_a3 = g * m_a2;
	}
	void run(float in) {
		const float v3 = in - m_s2;
		m_band = m_a1 * m_s1 + m_a2 * v3;
		m_low = m_s2 + m_a2 * m_s1 + m_a3 * v3;
		m_s1 = 2.0f * m_band - m_s1;
		m_s2 = 2.0f * m_low - m_s2;
		m_high = in - m_k * m_band - m_low;
	}
	float low(float in) { return run(in), m_low; }
	float high(float in) { return run(in), m_high; }
	float band(float in) { return run(in), m_band * m_k; } // as loud at its pitch as what goes in

private:
	float m_k = 1, m_a1 = 0, m_a2 = 0, m_a3 = 0, m_s1 = 0, m_s2 = 0;
	float m_low = 0, m_band = 0, m_high = 0;
};

// A value that wanders between 0 and 1, about `rate` turns a second.
class Wander {
public:
	Wander(Random &random, float rate) : m_random(random), m_step(rate / float(kRate)), m_from(random.share()), m_to(random.share()) {}
	float next() {
		m_at += m_step;
		if (m_at >= 1.0f) {
			m_at -= 1.0f;
			m_from = m_to;
			m_to = m_random.share();
		}
		return mix(m_from, m_to, m_at * m_at * (3.0f - 2.0f * m_at));
	}

private:
	Random &m_random;
	float m_step, m_from, m_to, m_at = 0;
};

// Rises over `attack` seconds, then falls to a third every `decay` seconds.
inline float strike(float t, float attack, float decay) {
	if (t < 0.0f) {
		return 0.0f;
	}
	return t < attack ? smooth(0.0f, attack, t) : std::exp(-(t - attack) / decay);
}

// A tone from `from` seconds on that begins at `hertz`, moves to `to_hertz` (over about `slide`
// seconds) and dies away (`decay`).
inline void add_tone(Samples &out, float from, float hertz, float to_hertz, float slide, float attack, float decay, float loud) {
	const std::size_t first = count_of(from);
	const std::size_t length = count_of(attack + decay * 8.0f);
	float phase = 0.0f;
	for (std::size_t i = 0; i < length && first + i < out.size(); ++i) {
		const float t = float(i) / float(kRate);
		out[first + i] += std::sin(phase) * strike(t, attack, decay) * loud;
		phase += kTurn * mix(to_hertz, hertz, std::exp(-t / std::max(slide, 1e-4f))) / float(kRate);
		phase = phase > kTurn ? phase - kTurn : phase;
	}
}

// Noise around `hertz` (moving to `to_hertz` by the end) that rises and dies away.
inline void add_burst(Samples &out, Random &random, float from, float hertz, float to_hertz, float q, float attack, float decay, float loud) {
	const std::size_t first = count_of(from);
	const std::size_t length = count_of(attack + decay * 7.0f);
	Filter filter;
	for (std::size_t i = 0; i < length && first + i < out.size(); ++i) {
		const float t = float(i) / float(kRate);
		if (i % 16 == 0) {
			filter.set(mix(to_hertz, hertz, std::exp(-t / (attack + decay))), q);
		}
		out[first + i] += filter.band(random.white()) * strike(t, attack, decay) * loud;
	}
}

// An air bubble in water, `radius` in millimetres: it rings at a pitch of its own, which rises as
// the bubble nears the surface (van den Doel, "Physically based models for liquid sounds").
inline void add_bubble(Samples &out, float from, float radius, float loud, float rise = 0.1f) {
	const float r = radius * 0.001f;
	const float hertz = 3.0f / r;
	const float damping = 0.13f / r + 0.0072f * std::pow(r, -1.5f);
	const std::size_t first = count_of(from);
	const std::size_t length = count_of(7.0f / damping);
	float phase = 0.0f;
	for (std::size_t i = 0; i < length && first + i < out.size(); ++i) {
		const float t = float(i) / float(kRate);
		out[first + i] += std::sin(phase) * std::exp(-damping * t) * loud * std::min(t * 2000.0f, 1.0f);
		phase += kTurn * hertz * (1.0f + rise * damping * t) / float(kRate);
	}
}

// What rings when something stiff is struck: `count` tones, spread unevenly from `hertz` up, the
// higher the shorter. `decay`: of the lowest, in seconds.
inline void add_ring(Samples &out, Random &random, float from, float hertz, int count, float decay, float loud, float bright = 0.7f) {
	float at = hertz;
	float level = loud;
	for (int i = 0; i < count; ++i) {
		add_tone(out, from, at, at, 1.0f, 0.0004f, decay * std::pow(hertz / at, 0.6f), level * random.between(0.6f, 1.0f));
		at *= random.between(1.22f, 1.62f);
		level *= bright;
	}
}

// Many tiny knocks: grit, crusts of snow, dry leaves. `rate` a second at time t (0..1 of the
// length); each a few thousandths of a second around `hertz`.
template <typename Rate>
void add_grains(Samples &out, Random &random, float from, float seconds, const Rate &rate, float hertz, float spread, float loud, float shortest = 0.0006f, float longest = 0.003f) {
	float t = 0.0f;
	while (t < seconds) {
		const float now = rate(t / seconds);
		t += random.wait(std::max(now, 5.0f));
		if (t < seconds && now > 5.0f) {
			const float size = std::pow(random.share(), 2.0f);
			add_burst(out, random, from + t, random.around(hertz, spread), hertz, random.between(1.0f, 3.0f), 0.0003f, mix(shortest, longest, size), loud * mix(0.25f, 1.0f, size));
		}
	}
}

// ------------------------------------------------------------------ finishing

// Takes away what is too low to hear and only eats loudness.
inline void clear_lows(Samples &out, float hertz = 25.0f) {
	Filter filter;
	filter.set(hertz, 0.7f);
	for (float &s : out) {
		s = filter.high(s);
	}
}

inline float peak_of(const Samples &in) {
	float most = 0.0f;
	for (const float s : in) {
		most = std::max(most, std::fabs(s));
	}
	return most;
}

// Loudness (root mean square) of the loudest `window` seconds.
inline float loudness_of(const Samples &in, float window) {
	const std::size_t wide = std::min(std::max<std::size_t>(count_of(window), 1), std::max<std::size_t>(in.size(), 1));
	double sum = 0.0, most = 0.0;
	for (std::size_t i = 0; i < in.size(); ++i) {
		sum += double(in[i]) * in[i];
		if (i >= wide) {
			sum -= double(in[i - wide]) * in[i - wide];
		}
		most = std::max(most, sum);
	}
	return float(std::sqrt(most / double(wide)));
}

// Makes it as loud as `loudness` (over its loudest `window` seconds). Peaks bend instead of being cut.
inline void set_loudness(Samples &out, float loudness, float window) {
	const float now = loudness_of(out, window);
	if (now <= 1e-9f) {
		return;
	}
	const float by = loudness / now;
	for (float &s : out) {
		const float v = s * by;
		const float a = std::fabs(v);
		s = a <= 0.6f ? v : std::copysign(0.6f + 0.35f * std::tanh((a - 0.6f) / 0.35f), v);
	}
}

// The last `seconds` fade to silence, so that it never ends in a click.
inline void fade_out(Samples &out, float seconds) {
	const std::size_t n = std::min(count_of(seconds), out.size());
	for (std::size_t i = 0; i < n; ++i) {
		out[out.size() - 1 - i] *= smooth(0.0f, 1.0f, float(i) / float(std::max<std::size_t>(n, 1)));
	}
}

// Cuts `overlap` seconds off the end and blends them into the beginning: it goes round without a
// seam. For noise; tones need a whole number of turns instead.
inline void close_loop(Samples &out, float overlap) {
	const std::size_t n = std::min(count_of(overlap), out.size() / 2);
	const std::size_t length = out.size() - n;
	for (std::size_t i = 0; i < n; ++i) {
		const float t = (float(i) + 0.5f) / float(n) * kTurn * 0.25f;
		out[i] = out[i] * std::sin(t) + out[length + i] * std::cos(t);
	}
	out.resize(length);
}

} // namespace unp::audio
