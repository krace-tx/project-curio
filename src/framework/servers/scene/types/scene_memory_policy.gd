class_name SceneMemoryPolicy
extends RefCounted

## 场景转场期间的资产缓存与内存水位回收策略枚举。[br]
##
## [b]核心红线：[/b]严禁在转场补间动画播放期（Stage 4）执行任何缓存驱逐或缩池操作，彻底杜绝动画掉帧。
enum Policy {
	KEEP_WARM = 0,             ## 热池常驻（默认）：仅解绑退栈场景的专属 Pin 租约，保留 AssetCache 热缓存保障高频切页 0 I/O
	TRIM_AFTER_TRANSITION = 1, ## 落定后修剪：待转场动画彻底结束并稳定 1 帧后，在可取消后台作用域中执行 TTL 与水位 LRU 修剪
	PURGE_UNDER_SHIELD = 2,    ## 遮蔽期清仓：配合 UNLOAD_FIRST_SNAPSHOT，在旧场已销毁、新场未加载的净底图托底期内清退全部非钉住缓存
}

const KEEP_WARM: int = Policy.KEEP_WARM
const TRIM_AFTER_TRANSITION: int = Policy.TRIM_AFTER_TRANSITION
const PURGE_UNDER_SHIELD: int = Policy.PURGE_UNDER_SHIELD
