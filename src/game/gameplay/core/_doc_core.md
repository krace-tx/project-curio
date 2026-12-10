# Game · Gameplay · Core 局内通用共享基座

> 归属 `base.spck` 常驻层，承载 [`BaseGameplayStage`](base_gameplay_stage.gd) 局内舞台生命周期基类、跨玩法共享控制骨架与可选 C++ `native/` 内核，严禁反向引用具体 `<mode_id>` 玩法目录或局外 `services / scenes / widgets`。
