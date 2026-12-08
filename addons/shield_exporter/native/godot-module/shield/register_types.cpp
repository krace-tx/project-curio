// ==============================================================================
// 文件职责：Shield Godot 原生模块注册实现与多态桥接单例绑定中心
//
// 核心机制：
// 1. 多态桥接类绑定：通过 SHIELD_BRIDGE_CLASS_IDENT 间接宏展开生成当次构建唯一
//    的 Godot 单例类，并在栈上按字节解码方法名后完成 ClassDB 动态绑定，消除固定
//    类名与方法名等静态逆向靶点。
// 2. 运行时桥接能力：向脚本层暴露加密字节码虚拟机执行、数字槽位高敏 API 调度、
//    状态链提交以及热更补丁包动态挂载入口。
// 3. 独占虚拟文件系统挂载：实现 install_exclusive_pack_source 及路径存在性、
//    明文字节长度查询与单页解密流打开函数，串联引擎 PackedData 与 ShieldPackSource。
// ==============================================================================
#include "register_types.h"
#include "crypto/obf_str.h"
#include "runtime/shield_gateway.h"
#include "runtime/shield_vm.h"
#include "vfs/shield_pack_source.h"

#if __has_include("generated/shield_bridge_names.gen.h")
#include "generated/shield_bridge_names.gen.h"
#define SHIELD_HAS_GENERATED_BRIDGE_NAMES 1
#endif

#ifndef SHIELD_BRIDGE_CLASS_IDENT
#define SHIELD_BRIDGE_CLASS_IDENT NodeCacheHub_dev
#endif

#ifndef SHIELD_HAS_GENERATED_BRIDGE_NAMES
namespace shield::generated {
inline void decode_bridge_class(char r_out[48]) {
	static constexpr auto S = SHIELD_OBF_STR("NodeCacheHub_dev", 0x91E1DA58C770B7A1ULL);
	S.decode(r_out);
}
inline void decode_bridge_vm_exec(char r_out[48]) {
	static constexpr auto S = SHIELD_OBF_STR("eval_node_dev", 0x5A17C203B1D4E893ULL);
	S.decode(r_out);
}
inline void decode_bridge_call_slot(char r_out[48]) {
	static constexpr auto S = SHIELD_OBF_STR("dispatch_op_dev", 0x3C829F4712E6B505ULL);
	S.decode(r_out);
}
inline void decode_bridge_commit_state(char r_out[48]) {
	static constexpr auto S = SHIELD_OBF_STR("step_tick_dev", 0x77D1A4E8209C3F17ULL);
	S.decode(r_out);
}
inline void decode_bridge_mount_patch(char r_out[48]) {
	static constexpr auto S = SHIELD_OBF_STR("attach_vol_dev", 0x62B8E194D3075A29ULL);
	S.decode(r_out);
}
inline void decode_bridge_verify_sig(char r_out[48]) {
	static constexpr auto S = SHIELD_OBF_STR("check_blob_dev", 0x4D1E93A7B80C2561ULL);
	S.decode(r_out);
}
} // namespace shield::generated
#endif

#if defined(GODOT_MODULE) && __has_include("core/io/file_access_pack.h")
#include "core/config/engine.h"
#include "core/config/project_settings.h"
#include "core/io/file_access_pack.h"
#include "core/object/class_db.h"

#define SHIELD_DEFINE_GDCLASS(m_cls, m_base) GDCLASS(m_cls, m_base)
#define SHIELD_REGISTER_CLASS(m_cls) GDREGISTER_CLASS(m_cls)

namespace shield {

static vfs::ShieldPackSource *s_pack_source = nullptr;

class SHIELD_BRIDGE_CLASS_IDENT : public Object {
	SHIELD_DEFINE_GDCLASS(SHIELD_BRIDGE_CLASS_IDENT, Object);

	static SHIELD_BRIDGE_CLASS_IDENT *singleton;
	runtime::ShieldVirtualMachine vm;
	HashMap<uint64_t, StringName> gateway_method_cache;

protected:
	static void _bind_methods() {
		char cls_buf[48];
		char m_commit[48];
		char m_vm[48];
		char m_slot[48];
		char m_mount[48];
		char m_verify_sig[48];
		generated::decode_bridge_class(cls_buf);
		generated::decode_bridge_commit_state(m_commit);
		generated::decode_bridge_vm_exec(m_vm);
		generated::decode_bridge_call_slot(m_slot);
		generated::decode_bridge_mount_patch(m_mount);
		generated::decode_bridge_verify_sig(m_verify_sig);

		StringName cls_name(cls_buf);
		ClassDB::bind_static_method(cls_name, D_METHOD(m_commit, "token"), &SHIELD_BRIDGE_CLASS_IDENT::commit_state);
		ClassDB::bind_static_method(cls_name, D_METHOD(m_vm, "func_id", "args"), &SHIELD_BRIDGE_CLASS_IDENT::vm_exec_int);
		ClassDB::bind_static_method(cls_name, D_METHOD(m_slot, "target", "slot_token", "args"), &SHIELD_BRIDGE_CLASS_IDENT::call_slot);
		ClassDB::bind_static_method(cls_name, D_METHOD(m_mount, "patch_path"), &SHIELD_BRIDGE_CLASS_IDENT::mount_patch);
		ClassDB::bind_static_method(cls_name, D_METHOD(m_verify_sig, "payload", "signature"), &SHIELD_BRIDGE_CLASS_IDENT::verify_manifest_sig);

		crypto::secure_zero(cls_buf, sizeof(cls_buf));
		crypto::secure_zero(m_commit, sizeof(m_commit));
		crypto::secure_zero(m_vm, sizeof(m_vm));
		crypto::secure_zero(m_slot, sizeof(m_slot));
		crypto::secure_zero(m_mount, sizeof(m_mount));
		crypto::secure_zero(m_verify_sig, sizeof(m_verify_sig));
	}

public:
	static SHIELD_BRIDGE_CLASS_IDENT *get_singleton() { return singleton; }

	SHIELD_BRIDGE_CLASS_IDENT() { singleton = this; }
	~SHIELD_BRIDGE_CLASS_IDENT() {
		if (singleton == this) singleton = nullptr;
	}

	/// 推进运行态状态链，用于解锁绑定了前置流程约束的虚拟化函数
	static void commit_state(uint64_t p_token) {
		if (singleton) {
			singleton->vm.commit_transition(p_token);
		}
	}

	/// 按函数标识从加密文件源加载字节码并在微型寄存器虚拟机中执行
	static int64_t vm_exec_int(uint32_t p_func_id, const Array &p_args) {
		if (!singleton) {
			return 0;
		}
		static constexpr auto VBC_FMT = SHIELD_OBF_STR("res://.shield/vm/%08x.vbc", 0xB492A16C3E7F501BULL);
		char fmt_buf[sizeof("res://.shield/vm/%08x.vbc")];
		VBC_FMT.decode(fmt_buf);
		char vpath[64];
		snprintf(vpath, sizeof(vpath), fmt_buf, p_func_id);
		crypto::secure_zero(fmt_buf, sizeof(fmt_buf));

		Ref<FileAccess> fa = FileAccess::open(String::utf8(vpath), FileAccess::READ);
		crypto::secure_zero(vpath, sizeof(vpath));
		if (fa.is_null()) {
			return 0;
		}
		uint64_t len = fa->get_length();
		Vector<uint8_t> blob;
		blob.resize(int64_t(len));
		fa->get_buffer(blob.ptrw(), len);

		std::vector<int64_t> unpacked(size_t(p_args.size()));
		for (int i = 0; i < p_args.size(); ++i) {
			unpacked[size_t(i)] = int64_t(p_args[i]);
		}
		return singleton->vm.execute_program(blob.ptr(), size_t(len), unpacked.data(), unpacked.size());
	}

	/// 校验网关混淆令牌并通过运行时方法散列匹配转发实例调用
	static Variant call_slot(Object *p_target, uint32_t p_slot_token, const Array &p_args) {
		if (!p_target) {
			return Variant();
		}
#ifdef SHIELD_HAS_GENERATED_GATEWAY
		int32_t slot = generated::resolve_gateway_slot(p_slot_token);
		if (slot < 0 || size_t(slot) >= generated::GATEWAY_SLOT_COUNT) {
			return Variant();
		}
		uint64_t want_hash = generated::GATEWAY_METHOD_HASHES[slot];
		StringName cls_name = p_target->get_class_name();
		uint64_t cache_key = want_hash ^ (uint64_t(cls_name.hash()) << 32);

		if (singleton) {
			if (const StringName *cached = singleton->gateway_method_cache.getptr(cache_key)) {
				return p_target->callv(*cached, p_args);
			}
		}

		auto mat = crypto::BuildPolymorphicMaterial::load_embedded();
		List<MethodInfo> methods;
		p_target->get_method_list(&methods);
		for (const MethodInfo &mi : methods) {
			CharString utf8 = mi.name.utf8();
			uint64_t mh = crypto::siphash24(
					reinterpret_cast<const uint8_t *>(utf8.get_data()),
					size_t(utf8.length()),
					mat.sip_k0,
					mat.sip_k1);
			if (mh == want_hash) {
				if (singleton) {
					// 首次命中后按类与槽位缓存 StringName，消除高频调用重复遍历方法列表开销
					singleton->gateway_method_cache.insert(cache_key, mi.name);
				}
				return p_target->callv(mi.name, p_args);
			}
		}
#else
		(void)p_slot_token;
		(void)p_args;
#endif
		return Variant();
	}

	/// 受控挂载或解挂外部归档，支持 @pack:: 独立分包水位挂载与 @unmount:: 纯资源包运行期解挂
	static bool mount_patch(const String &p_patch_path) {
		if (!s_pack_source) {
			return false;
		}
		if (p_patch_path.begins_with("@unmount::")) {
			String target = p_patch_path.trim_prefix("@unmount::");
			if (target.begins_with("res://") || target.begins_with("user://")) {
				target = ProjectSettings::get_singleton()->globalize_path(target);
			}
			CharString utf8 = target.utf8();
			return s_pack_source->get_registry().unmount_archive(utf8.get_data());
		}
		if (p_patch_path.begins_with("@pack::")) {
			String rest = p_patch_path.trim_prefix("@pack::");
			int sep = rest.find("::");
			if (sep > 0) {
				String pack_id = rest.substr(0, sep);
				String raw_path = rest.substr(sep + 2);
				String global_path = ProjectSettings::get_singleton()->globalize_path(raw_path);
				CharString id_utf8 = pack_id.utf8();
				CharString path_utf8 = global_path.utf8();
				return s_pack_source->get_registry().mount_pack_archive(
							   id_utf8.get_data(), path_utf8.get_data(), false) == vfs::ShieldMountStatus::OK;
			}
		}
		String global_path = ProjectSettings::get_singleton()->globalize_path(p_patch_path);
		CharString utf8 = global_path.utf8();
		return s_pack_source->get_registry().mount_archive(utf8.get_data(), false, false) == vfs::ShieldMountStatus::OK;
	}

	/// 使用定制模板内嵌公钥核验远端或本地热更清单的 64 字节 Ed25519 签名
	static bool verify_manifest_sig(const PackedByteArray &p_payload, const PackedByteArray &p_signature) {
		if (!s_pack_source || p_payload.is_empty() || p_signature.size() != 64) {
			return false;
		}
		return s_pack_source->get_registry().verify_detached_signature(
				p_payload.ptr(),
				size_t(p_payload.size()),
				p_signature.ptr());
	}
};

SHIELD_BRIDGE_CLASS_IDENT *SHIELD_BRIDGE_CLASS_IDENT::singleton = nullptr;
static SHIELD_BRIDGE_CLASS_IDENT *s_bridge_instance = nullptr;

void install_exclusive_pack_source() {
	// 须在 ProjectSettings 读取主包配置前挂载以接管引擎启动全链路文件访问
	if (PackedData *pd = PackedData::get_singleton()) {
		s_pack_source = memnew(vfs::ShieldPackSource);
		pd->add_pack_source(s_pack_source);
	}
}

bool has_shield_path(const String &p_path) {
	if (!s_pack_source) {
		return false;
	}
	CharString utf8 = p_path.utf8();
	return s_pack_source->get_registry().has_virtual_path(utf8.get_data());
}

int64_t get_shield_size(const String &p_path) {
	if (!s_pack_source) {
		return -1;
	}
	CharString utf8 = p_path.utf8();
	return s_pack_source->get_registry().get_virtual_size(utf8.get_data());
}

Ref<FileAccess> try_open_shield_path(const String &p_path) {
	if (!s_pack_source) {
		return Ref<FileAccess>();
	}
	return s_pack_source->get_file(p_path, nullptr);
}

} // namespace shield
#endif

void initialize_shield_module(ModuleInitializationLevel p_level) {
#if defined(GODOT_MODULE) && __has_include("core/object/class_db.h")
	if (p_level == MODULE_INITIALIZATION_LEVEL_SCENE) {
		SHIELD_REGISTER_CLASS(shield::SHIELD_BRIDGE_CLASS_IDENT);
		shield::s_bridge_instance = memnew(shield::SHIELD_BRIDGE_CLASS_IDENT);
		char cls_buf[48];
		shield::generated::decode_bridge_class(cls_buf);
		Engine::get_singleton()->add_singleton(Engine::Singleton(StringName(cls_buf), shield::SHIELD_BRIDGE_CLASS_IDENT::get_singleton()));
		shield::crypto::secure_zero(cls_buf, sizeof(cls_buf));
	}
#else
	(void)p_level;
#endif
}

void uninitialize_shield_module(ModuleInitializationLevel p_level) {
#if defined(GODOT_MODULE) && __has_include("core/object/class_db.h")
	if (p_level == MODULE_INITIALIZATION_LEVEL_SCENE && shield::s_bridge_instance) {
		memdelete(shield::s_bridge_instance);
		shield::s_bridge_instance = nullptr;
	}
#else
	(void)p_level;
#endif
}
