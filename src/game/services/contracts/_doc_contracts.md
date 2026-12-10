# Game · Services · Contracts 跨服务共享契约

> 归属 `src/game/services/contracts/`，存放业务服务统一生命周期基类 [`BaseGameService`](base_game_service.gd) 以及跨多个业务服务共享的纯只读值对象与快照结构，严禁放入带外部 I/O 副作用的实现代码。
