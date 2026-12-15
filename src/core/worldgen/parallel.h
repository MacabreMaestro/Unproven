#pragma once
// Splits per-row image work over threads. Rows must be independent, so results never depend on
// the thread count.

#include <algorithm>
#include <thread>
#include <vector>

namespace unp::worldgen {

// Calls fn(first_row, end_row) for bands covering [0, rows).
template <typename Fn>
void parallel_rows(int rows, const Fn &fn) {
	const int threads = rows < 128 ? 1 : int(std::clamp(std::thread::hardware_concurrency(), 1u, 16u));
	if (threads == 1) {
		fn(0, rows);
		return;
	}
	const int band = (rows + threads - 1) / threads;
	std::vector<std::thread> pool;
	for (int begin = 0; begin < rows; begin += band) {
		const int end = std::min(rows, begin + band);
		pool.emplace_back([&fn, begin, end] { fn(begin, end); });
	}
	for (std::thread &thread : pool) {
		thread.join();
	}
}

} // namespace unp::worldgen
