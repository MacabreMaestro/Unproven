// The sounds made from tones and noise (core/audio).

#include "core/audio/sounds.h"

#include <doctest/doctest.h>

#include <set>
#include <string>

using namespace unp::audio;

TEST_CASE("sounds: every one is clean") {
	std::set<std::string> names;
	double seconds = 0.0;
	for (const Sound &sound : sounds()) {
		CAPTURE(std::string(sound.name));
		CHECK(names.insert(sound.name).second);
		CHECK(find_sound(sound.name) == &sound);
		for (int variant = 0; variant < sound.variants; ++variant) {
			CAPTURE(variant);
			const Samples s = make_sound(sound, variant);
			REQUIRE(s.size() > count_of(0.03f));
			seconds += double(s.size()) / kRate;
			double sum = 0.0;
			bool finite = true;
			for (const float v : s) {
				finite = finite && std::isfinite(v);
				sum += v;
			}
			REQUIRE(finite);
			CHECK(peak_of(s) <= 0.96f);                       // nothing is cut off
			CHECK(peak_of(s) > 0.05f);                        // and nothing is silent
			CHECK(std::fabs(sum / double(s.size())) < 0.01);  // it rests in the middle
			if (sound.loop) {
				// The step from its end to its beginning is no bigger than those inside it.
				float most = 0.0f;
				for (std::size_t i = 1; i < s.size(); ++i) {
					most = std::max(most, std::fabs(s[i] - s[i - 1]));
				}
				CHECK(std::fabs(s.front() - s.back()) <= most);
				// Nor does its loudness jump there.
				const std::size_t n = count_of(1.0f);
				const float head = loudness_of(Samples(s.begin(), s.begin() + n), 1.0f);
				const float tail = loudness_of(Samples(s.end() - n, s.end()), 1.0f);
				CHECK(head < tail * 3.0f + 0.02f);
				CHECK(tail < head * 3.0f + 0.02f);
			} else {
				CHECK(std::fabs(s.front()) < 0.12f); // no click at either end
				CHECK(std::fabs(s.back()) < 0.002f);
			}
		}
	}
	CHECK(seconds < 600.0); // memory: 88 kB a second, so under 53 MB
}

TEST_CASE("sounds: the same every time, and every variant its own") {
	const Sound *step = find_sound("step_snow_hard");
	REQUIRE(step != nullptr);
	const Samples a = make_sound(*step, 0);
	CHECK(a == make_sound(*step, 0));
	CHECK(a != make_sound(*step, 1));
	CHECK(find_sound("no such sound") == nullptr);
}

TEST_CASE("sounds: running is louder than walking, near thunder sharper than far") {
	for (const char *ground : { "grass", "soil", "rock", "sand", "snow", "metal", "wood", "wet" }) {
		CAPTURE(ground);
		const std::string name = std::string("step_") + ground;
		const float soft = loudness_of(make_sound(*find_sound(name + "_soft"), 0), 0.05f);
		const float hard = loudness_of(make_sound(*find_sound(name + "_hard"), 0), 0.05f);
		CHECK(hard > soft * 1.5f);
	}
	const auto brightness = [](const Samples &s) { // how quickly it changes, for its loudness
		double change = 0.0, level = 0.0;
		for (std::size_t i = 1; i < s.size(); ++i) {
			change += double(s[i] - s[i - 1]) * (s[i] - s[i - 1]);
			level += double(s[i]) * s[i];
		}
		return change / level;
	};
	CHECK(brightness(make_sound(*find_sound("thunder_near"), 0)) > 4.0 * brightness(make_sound(*find_sound("thunder_far"), 0)));
}
