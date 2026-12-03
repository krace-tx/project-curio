#pragma once

#include "../../../godot-module/shield/vfs/shield_format.h"
#include "../../../godot-module/shield/vfs/shield_patch_guard.h"
#include <array>
#include <cstdint>
#include <cstring>
#include <vector>

namespace shield::cli {

/// 按一维完全二叉堆序构建并导出归档完整性哈希树
class MerkleTreeBuilder {
	uint32_t leaf_cap = 1;
	std::vector<std::array<uint8_t, 32>> nodes;

public:
	/// 由全量密文叶子摘要自底向上归约构造完整二叉哈希树
	void build_from_leaf_hashes(const std::vector<std::array<uint8_t, 32>> &p_leaves) {
		uint32_t count = uint32_t(p_leaves.size());
		leaf_cap = vfs::ShieldPatchGuard::next_pow2_leaves(count == 0 ? 1u : count);
		nodes.assign(size_t(2u * leaf_cap), std::array<uint8_t, 32>{});

		for (uint32_t i = 0; i < leaf_cap; ++i) {
			if (i < count) {
				nodes[leaf_cap + i] = p_leaves[i];
			} else {
				// 非二次幂空槽填充带槽位编号的域分离摘要以防尾部叶子伪造延伸
				vfs::ShieldPatchGuard::hash_empty_merkle_leaf(i, nodes[leaf_cap + i].data());
			}
		}

		for (uint32_t idx = leaf_cap - 1u; idx >= 1u; --idx) {
			vfs::hash_merkle_parent(
					nodes[2u * idx].data(),
					nodes[2u * idx + 1u].data(),
					nodes[idx].data());
		}
	}

	/// 返回位于堆顶下标 1 的 32 字节根哈希指针供包头签名锁定
	const uint8_t *get_root() const {
		return nodes[1].data();
	}

	/// 按堆序连续序列化全部树节点以便运行时直接用位异或计算兄弟节点磁盘偏移
	std::vector<uint8_t> serialize_flat_tree() const {
		uint32_t total_nodes = 2u * leaf_cap - 1u;
		std::vector<uint8_t> out(size_t(total_nodes) * 32u);
		for (uint32_t idx = 1u; idx <= total_nodes; ++idx) {
			memcpy(out.data() + size_t(idx - 1u) * 32u, nodes[idx].data(), 32u);
		}
		return out;
	}
};

} // namespace shield::cli
