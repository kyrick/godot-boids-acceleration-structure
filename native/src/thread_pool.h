#pragma once

#include <atomic>
#include <condition_variable>
#include <functional>
#include <memory>
#include <mutex>
#include <thread>
#include <vector>

// A small persistent pool: run(n, f) calls f(0..n-1) spread over the workers and the
// calling thread, and returns when every call has finished.
class ThreadPool {
	struct Job {
		std::function<void(int)> fn;
		int total = 0;
		std::atomic<int> next{ 0 };
		std::atomic<int> finished{ 0 };
	};

	std::vector<std::thread> workers;
	std::mutex m;
	std::condition_variable wake, done;
	std::shared_ptr<Job> current;
	uint64_t generation = 0;
	bool stopping = false;

	void work(const std::shared_ptr<Job> &job) {
		int c;
		while ((c = job->next.fetch_add(1)) < job->total) {
			job->fn(c);
			if (job->finished.fetch_add(1) + 1 == job->total) {
				std::lock_guard<std::mutex> lock(m);
				done.notify_all();
			}
		}
	}

public:
	ThreadPool() {
		unsigned n = std::thread::hardware_concurrency();
		n = n > 1 ? n - 1 : 0; // the calling thread works too
		for (unsigned t = 0; t < n; t++) {
			workers.emplace_back([this] {
				uint64_t seen = 0;
				for (;;) {
					std::shared_ptr<Job> job;
					{
						std::unique_lock<std::mutex> lock(m);
						wake.wait(lock, [&] { return stopping || generation != seen; });
						if (stopping) {
							return;
						}
						seen = generation;
						job = current;
					}
					work(job);
				}
			});
		}
	}

	~ThreadPool() {
		{
			std::lock_guard<std::mutex> lock(m);
			stopping = true;
		}
		wake.notify_all();
		for (auto &w : workers) {
			w.join();
		}
	}

	void run(int chunks, const std::function<void(int)> &fn) {
		if (chunks <= 0) {
			return;
		}
		auto job = std::make_shared<Job>();
		job->fn = fn;
		job->total = chunks;
		{
			std::lock_guard<std::mutex> lock(m);
			current = job;
			generation++;
		}
		wake.notify_all();
		work(job);
		std::unique_lock<std::mutex> lock(m);
		done.wait(lock, [&] { return job->finished.load() >= job->total; });
	}
};
