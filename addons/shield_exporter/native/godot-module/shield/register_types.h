// ==============================================================================
// 文件职责：Shield Godot 原生模块公开生命周期与引擎挂载入口声明
//
// 核心接口：
// 1. initialize_shield_module / uninitialize_shield_module：供 Godot 模块管理器
//    按初始化层级完成多态桥接单例注册与安全销毁。
// 2. shield::install_exclusive_pack_source：在引擎 PackedData 初始化阶段注入
//    独占加密归档读取源。
// 3. shield::has_shield_path / get_shield_size / try_open_shield_path：供引擎
//    文件子系统直接按带盐哈希路由判定存在性、查询明文长度并打开单页解密流，
//    无需在内存中构造明文目录树，阻断 DirAccess 目录枚举。
// ==============================================================================
#pragma once

#include "modules/register_module_types.h"

void initialize_shield_module(ModuleInitializationLevel p_level);
void uninitialize_shield_module(ModuleInitializationLevel p_level);

#if (defined(GODOT_MODULE) || defined(MODULE_SHIELD_ENABLED)) && __has_include("core/io/file_access.h")
#include "core/io/file_access.h"

namespace shield {
/// 在引擎启动初始化阶段向 PackedData 单例注入加密归档读取源
void install_exclusive_pack_source();
/// 直接通过带盐哈希路由表判定虚拟路径是否存在，无需在内存中构建明文目录树
bool has_shield_path(const String &p_path);
/// 查询虚拟路径对应的明文字节长度，未命中返回 -1
int64_t get_shield_size(const String &p_path);
/// 直接通过带盐哈希路由表打开单页解密文件流，阻断 DirAccess 目录遍历枚举
Ref<FileAccess> try_open_shield_path(const String &p_path);
} // namespace shield
#endif
