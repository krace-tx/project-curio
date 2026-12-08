# 编码合规自查清单

- [ ] **编码前**：按 [keyword_matrix.md](keyword_matrix.md) 查阅目标 `_doc_*.md`；确认无 `utils / impl / pack.json` 违规目录或文件；按需选择 `@abstract Base*` 或叶节点根主类。
- [ ] **编码中**：遵守六域单向 DAG 与 `addressables/slice_plan.json` 跨包边界；六域内零 `App.xxx`；跨模块零穿透 `internal/`；100% 静态类型，零 `preload` 全局类，零 `print()`，注释零括号赘述。
- [ ] **提交前**：运行 `python3 .agents/skills/framework-aware/scripts/check_compliance.py` 确保 `0 errors, 0 warnings`；新增模块同步补齐 `_doc_<name>.md` 与 [keyword_matrix.md](keyword_matrix.md)。
