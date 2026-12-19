#pragma once
// Builds things on worker threads, most urgent first. The owner replaces the whole list of
// requests whenever it likes (what nobody wants any more is never built) and collects finished
// results at its own pace. Result needs a member `key`. Call everything from one thread.

#include <algorithm>
#include <condition_variable>
#include <deque>
#include <functional>
#include <mutex>
#include <thread>
#include <unordered_set>
#include <vector>

namespace unp {

template <typename Key, typename Hash, typename Result>
class BuildQueue {
public:
	BuildQueue(int threads, std::function<Result(const Key &)> build) : m_build(std::move(build)) {
		for (int i = 0; i < std::max(1, threads); ++i) {
			m_threads.emplace_back([this] { work(); });
		}
	}
	~BuildQueue() {
		{
			const std::lock_guard<std::mutex> lock(m_mutex);
			m_stop = true;
		}
		m_wake.notify_all();
		for (std::thread &thread : m_threads) {
			thread.join();
		}
	}
	BuildQueue(const BuildQueue &) = delete;
	BuildQueue &operator=(const BuildQueue &) = delete;

	// Everything that is wanted now, most urgent last. What is being built already, or waiting to
	// be taken, is skipped.
	void request(std::vector<Key> wanted) {
		{
			const std::lock_guard<std::mutex> lock(m_mutex);
			wanted.erase(std::remove_if(wanted.begin(), wanted.end(), [this](const Key &key) { return m_started.count(key) > 0; }), wanted.end());
			m_wanted = std::move(wanted);
		}
		m_wake.notify_all();
	}

	// Next finished result, if any: the one that was wanted most comes first.
	bool take(Result &out) {
		const std::lock_guard<std::mutex> lock(m_mutex);
		if (m_done.empty()) {
			return false;
		}
		out = std::move(m_done.front());
		m_done.pop_front();
		m_started.erase(out.key);
		return true;
	}

private:
	void work() {
		for (;;) {
			Key key;
			{
				std::unique_lock<std::mutex> lock(m_mutex);
				m_wake.wait(lock, [this] { return m_stop || !m_wanted.empty(); });
				if (m_stop) {
					return;
				}
				key = m_wanted.back();
				m_wanted.pop_back();
				m_started.insert(key);
			}
			Result result = m_build(key);
			const std::lock_guard<std::mutex> lock(m_mutex);
			m_done.push_back(std::move(result));
		}
	}

	std::function<Result(const Key &)> m_build;
	std::mutex m_mutex; // guards what follows, up to m_threads
	std::condition_variable m_wake;
	std::vector<Key> m_wanted;
	std::unordered_set<Key, Hash> m_started;
	std::deque<Result> m_done;
	bool m_stop = false;
	std::vector<std::thread> m_threads;
};

} // namespace unp
