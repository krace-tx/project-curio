# Skill Wiki · 编码合规质量自查清单

> **Wiki 定位**：编码前、编码中与交付前质量核验清单，确保代码与文档通过 **R01 ~ R21** 自动化门禁。

---

## 阶段一：编码前自查

- [ ] **文档检索**：已按 [keyword_matrix.md](keyword_matrix.md) 定位并阅读相关 `_doc_*.md` 与 [module_and_doc_design.md](module_and_doc_design.md)。
- [ ] **目录归属**：框架代码落入 `src/framework/{core,platform,content,media,device,systems,runtime}`，内核限定八子域 `result/logging/lifecycle/async/codec/memory/crypto/math`，严禁新建 `servers/`、`core/utils/`、`core/types/`、`core/object/`、`core/io/`、`impl/`；C++ 源码落入 `native/`。
- [ ] **命名对齐**：服务门面使用 `Base*`，严禁新增 `*Utils`、`*Helper`、`*Ops` 后缀。

---

## 阶段二：编码中自查

- [ ] **六域单向依赖防火墙**：严格遵守 `core <- {platform, device} <- content <- {systems, media} <- runtime` 有向无环矩阵；六域内零 `App.xxx`；外部与跨子模块零穿透 `internal/`。
- [ ] **强类型与日志规范**：100% 显式静态类型，零冗余 `preload` 别名，零原生 `print()`。

---

## 阶段三：提交前验证

- [ ] 运行 `python3 .agents/skills/framework-aware/scripts/check_compliance.py` 确保 **0 errors, 0 warnings**。
- [ ] 运行 Godot Headless 导入与冒烟测试验证运行态正常。
- [ ] 新增模块或子域已补齐 `_doc_<name>.md` 并登记至 [keyword_matrix.md](keyword_matrix.md)。
