// 引擎线程池多核并行与硬件缓存行防伪共享辅助头文件。
// 定位：为模块 ext/ 中的高频仿真与批量计算类提供自适应粒度 parallel_for、缓存行对齐包装器及非法浮点数清洗。
// 核心流程：校验任务规模与最小分片门槛 -> 低于门槛原地内联运行 -> 达标时切分连续区间交由引擎 WorkerThreadPool 并发执行并同步等待回收。
// 依赖边界：归属 addons/godot_cpp_ext/cpp 通用底座，仅依赖官方 godot-cpp 与 C++20 标准库。
#pragma once

#include <godot_cpp/classes/os.hpp>
#include <godot_cpp/classes/worker_thread_pool.hpp>
#include <algorithm>
#include <cmath>
#include <cstddef>
#include <cstdint>

namespace ext {

// 目标架构 L1 硬件缓存行字节宽度，Apple Silicon 为 128 字节，其余主流平台为 64 字节。
#if defined(__APPLE__) && defined(__aarch64__)
inline constexpr size_t CACHE_LINE_BYTES = 128;
#else
inline constexpr size_t CACHE_LINE_BYTES = 64;
#endif

// 独占整条硬件缓存行的通用包装结构，用于在多线程分片写各自局部累加器时阻断跨核 MESI 伪共享。
template <typename T>
struct alignas(CACHE_LINE_BYTES) CacheAligned {
	T value{};
};

// 清洗非法浮点数，防止 NaN 或 Inf 流入仿真状态并污染引擎渲染包围盒。
// 参数 p_val：待校验单精度浮点数。
// 参数 p_fallback：遇到非有限值时的回退默认值。
// 返回：有限值返回原值，否则返回 p_fallback。
inline float sanitize_finite(float p_val, float p_fallback = 0.0f) noexcept {
	return std::isfinite(p_val) ? p_val : p_fallback;
}

// 查询当前主机可用于并行分片的工作线程上限，并钳制在 1 至 16 之间防止过度切分。
// 返回：受控硬件工作线程数量。
inline int32_t hardware_worker_count() noexcept {
	auto *os = godot::OS::get_singleton();
	int32_t cores = os != nullptr ? static_cast<int32_t>(os->get_processor_count()) : 4;
	return std::clamp<int32_t>(cores, 1, 16);
}

// 自适应粒度并行区间循环：将半开区间 [0, p_total) 均分为连续块并分发给 Godot 引擎原生 WorkerThreadPool。
// 参数 p_total：待处理元素总数，小于等于 0 时立即返回。
// 参数 p_min_grain：单个线程至少处理的最小元素数，低于该门槛直接留在当前线程热缓存内联执行以省去线程唤醒开销。
// 参数 p_fn：可调用分片回调，签名须兼容 void(int32_t begin, int32_t end, int32_t worker_index)。
template <typename RangeFn>
inline void parallel_for(int32_t p_total, int32_t p_min_grain, RangeFn &&p_fn) {
	if (p_total <= 0) {
		return;
	}
	if (p_total < p_min_grain || p_min_grain <= 0) {
		p_fn(0, p_total, 0);
		return;
	}
	auto *pool = godot::WorkerThreadPool::get_singleton();
	if (pool == nullptr) {
		p_fn(0, p_total, 0);
		return;
	}
	const int32_t hw = hardware_worker_count();
	const int32_t needed = (p_total + p_min_grain - 1) / p_min_grain;
	const int32_t workers = std::min(needed, hw);
	// 仅需单分片时直接内联，避免向引擎线程池投递组任务的同步开销
	if (workers < 2) {
		p_fn(0, p_total, 0);
		return;
	}
	// 无状态 C 函数指针适配上下文，免去构造 Godot Callable 的堆分配与 Variant 装箱开销
	struct SliceCtx {
		int32_t total;
		int32_t stride;
		RangeFn *fn;

		// 工作线程入口，将分片编号映射为半开区间 [b, e) 后转调业务 lambda。
		static void run(void *p_ud, uint32_t p_idx) {
			auto *ctx = static_cast<SliceCtx *>(p_ud);
			const int32_t b = static_cast<int32_t>(p_idx) * ctx->stride;
			const int32_t e = std::min(b + ctx->stride, ctx->total);
			if (b < e) {
				(*ctx->fn)(b, e, static_cast<int32_t>(p_idx));
			}
		}
	};
	SliceCtx ctx{ p_total, (p_total + workers - 1) / workers, &p_fn };
	const int64_t gid = pool->add_native_group_task(&SliceCtx::run, &ctx, workers, -1, true, "GodotCppExt");
	if (gid >= 0) {
		pool->wait_for_group_task_completion(gid);
	} else {
		p_fn(0, p_total, 0);
	}
}

} // namespace ext
