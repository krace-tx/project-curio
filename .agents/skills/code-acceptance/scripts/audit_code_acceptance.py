#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Static code acceptance pre-auditor for naming, comments, and module responsibilities."""

from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
from dataclasses import asdict, dataclass, field
from pathlib import Path
from typing import Iterable

LIFECYCLE_HOOKS = {
    "_init",
    "_ready",
    "_enter_tree",
    "_exit_tree",
    "_process",
    "_physics_process",
    "_input",
    "_unhandled_input",
    "_unhandled_key_input",
    "_notification",
    "_on_enter",
    "_on_exit",
    "_on_reveal",
    "_on_pause",
    "_on_resume",
    "_draw",
    "_gui_input",
    "_get_name",
    "_export_begin",
    "_export_end",
    "_get_export_options",
}

VAGUE_FUNC_NAMES = {
    "handle",
    "process_data",
    "do_work",
    "do_stuff",
    "do_something",
    "run_stuff",
    "temp",
    "tmp",
    "misc",
    "helper",
    "foo",
    "bar",
}

SUFFIX_CLASS_RULES = (
    ("_cmd.gd", "Cmd"),
    ("_query.gd", "Query"),
    ("_rule.gd", "Rule"),
    ("_screen.gd", "Screen"),
    ("_stage.gd", "Stage"),
    ("_dialog.gd", "Dialog"),
    ("_view.gd", "View"),
    ("_store.gd", "Store"),
    ("_state.gd", "State"),
    ("_entity.gd", "Entity"),
    ("_flow.gd", "Flow"),
    ("_step.gd", "Step"),
    ("_actor.gd", "Actor"),
)

INTERFACE_OVERRIDES = {
    "execute",
    "execute_async",
    "validate",
    "get_lock_key",
    "to_dict",
    "from_dict",
    "clone",
    "sanitize",
    "initialize_async",
    "shutdown_async",
}

RE_GD_EXTENDS = re.compile(r"^extends\s+([A-Za-z_][A-Za-z0-9_]*)")
RE_STALE_PATH = re.compile(r"src/(?:features|app)/")
RE_GD_CLASS = re.compile(r"^class_name\s+([A-Za-z_][A-Za-z0-9_]*)")
RE_GD_FUNC = re.compile(
    r"^(?P<indent>[ \t]*)(?:@abstract\s+|@rpc[^\s]*\s+|static\s+)*func\s+(?P<name>[A-Za-z_][A-Za-z0-9_]*)\s*\((?P<params>[^)]*)\)"
)
RE_PY_FUNC = re.compile(r"^(?P<indent>[ \t]*)(?P<async>async\s+)?def\s+(?P<name>[A-Za-z_][A-Za-z0-9_]*)\s*\((?P<params>[^)]*)\)")
RE_AWAIT = re.compile(r"\bawait\b")
RE_SNAKE = re.compile(r"^_?[a-z][a-z0-9_]*$")
RE_TODO = re.compile(r"\b(TODO|FIXME|HACK|XXX)\b", re.IGNORECASE)
RE_PAREN_BLOAT = re.compile(r"[（(](?:例如|如|比如|e\.g\.|i\.e\.)[^）)]{4,}[）)]", re.IGNORECASE)
RE_COMMENTED_CODE = re.compile(
    r"^\s*#\s*(?:var\s+\w+|func\s+\w+|if\s+.+:|for\s+.+:|return\b|await\b|def\s+\w+|class\s+\w+)"
)
RE_VIEW_LEAK = re.compile(r"\b(CommandBus|[A-Z][A-Za-z0-9_]*Cmd)\b|\bApp\.(storage|net|auth)\b")
RE_DOMAIN_NODE = re.compile(r"\b(Node|Control|Node2D|Node3D|BaseScene|BaseView|BaseDialog)\b")
RE_RULE_EFFECT = re.compile(r"\b(App|EventBus|CommandBus|[A-Z][A-Za-z0-9_]*Cmd)\b")
RE_QUERY_MUTATE = re.compile(r"\b(CommandBus|[A-Z][A-Za-z0-9_]*Cmd)\b|\.(write_async|delete_async|clear_async)\s*\(")


@dataclass(slots=True)
class Finding:
    severity: str
    dimension: str
    rule: str
    location: str
    message: str


@dataclass(slots=True)
class FileMetrics:
    rel_path: str
    lang: str
    effective_lines: int = 0
    class_name: str = ""
    has_class_doc: bool = False
    public_funcs: int = 0
    documented_public_funcs: int = 0
    max_func_lines: int = 0
    max_indent_depth: int = 0


@dataclass(slots=True)
class AuditReport:
    root: str
    files_scanned: int = 0
    naming_score: int = 100
    comment_score: int = 100
    responsibility_score: int = 100
    total_score: int = 100
    verdict: str = "PASS"
    findings: list[Finding] = field(default_factory=list)
    metrics: list[FileMetrics] = field(default_factory=list)


def _strip_gd_comment(line: str) -> str:
    in_single = False
    in_double = False
    escaped = False
    for idx, ch in enumerate(line):
        if escaped:
            escaped = False
            continue
        if ch == "\\":
            escaped = True
            continue
        if ch == "'" and not in_double:
            in_single = not in_single
        elif ch == '"' and not in_single:
            in_double = not in_double
        elif ch == "#" and not in_single and not in_double:
            return line[:idx]
    return line


def _count_params(raw_params: str) -> int:
    clean = raw_params.strip()
    if not clean:
        return 0
    depth = 0
    count = 1
    for ch in clean:
        if ch in "([{":
            depth += 1
        elif ch in ")]}":
            depth = max(0, depth - 1)
        elif ch == "," and depth == 0:
            count += 1
    return count


def _indent_level(line: str, is_python: bool) -> int:
    expanded = line.expandtabs(4)
    lead = len(expanded) - len(expanded.lstrip(" "))
    return lead // 4 if is_python else (len(line) - len(line.lstrip("\t ")))


def _is_doc_required_public_script(rel_path: str) -> bool:
    name = Path(rel_path).name
    return (
        name.startswith("base_")
        or "/types/" in rel_path
        or "/domain/commands/" in rel_path
        or "/domain/queries/" in rel_path
        or "/api/" in rel_path
    )


def _audit_gd_file(fp: Path, rel_path: str, findings: list[Finding]) -> FileMetrics:
    lines = fp.read_text(encoding="utf-8", errors="replace").splitlines()
    fm = FileMetrics(rel_path=rel_path, lang="gd")

    code_lines: list[tuple[int, str]] = []
    dead_comment_streak = 0
    dead_comment_start = 0

    for idx, raw in enumerate(lines, start=1):
        stripped = raw.strip()
        if RE_COMMENTED_CODE.match(raw):
            if dead_comment_streak == 0:
                dead_comment_start = idx
            dead_comment_streak += 1
        else:
            if dead_comment_streak >= 3:
                findings.append(
                    Finding(
                        severity="P1",
                        dimension="comments",
                        rule="C03",
                        location=f"{rel_path}:{dead_comment_start}",
                        message=f"Commented-out dead code block ({dead_comment_streak} lines)",
                    )
                )
            dead_comment_streak = 0

        if stripped.startswith("#"):
            if RE_TODO.search(stripped):
                findings.append(
                    Finding(
                        severity="P2",
                        dimension="comments",
                        rule="C04",
                        location=f"{rel_path}:{idx}",
                        message=f"Unresolved marker in comment: {stripped[:60]}",
                    )
                )
            if RE_PAREN_BLOAT.search(stripped):
                findings.append(
                    Finding(
                        severity="P2",
                        dimension="comments",
                        rule="C02",
                        location=f"{rel_path}:{idx}",
                        message="Avoid parenthetical examples inside comments",
                    )
                )
            if RE_STALE_PATH.search(stripped):
                findings.append(
                    Finding(
                        severity="P1",
                        dimension="comments",
                        rule="C05",
                        location=f"{rel_path}:{idx}",
                        message="Stale legacy 'src/features/' or 'src/app/' path in comment",
                    )
                )
            continue

        cleaned = _strip_gd_comment(raw)
        if cleaned.strip():
            code_lines.append((idx, cleaned))

    if dead_comment_streak >= 3:
        findings.append(
            Finding(
                severity="P1",
                dimension="comments",
                rule="C03",
                location=f"{rel_path}:{dead_comment_start}",
                message=f"Commented-out dead code block ({dead_comment_streak} lines)",
            )
        )

    fm.effective_lines = len(code_lines)
    fname = fp.name
    base_class = ""

    for idx, raw in enumerate(lines[:35], start=1):
        m_ext = RE_GD_EXTENDS.match(raw.strip())
        if m_ext and not base_class:
            base_class = m_ext.group(1)
        m_cls = RE_GD_CLASS.match(raw.strip())
        if m_cls:
            fm.class_name = m_cls.group(1)
            for probe in range(max(0, idx - 3), min(len(lines), idx + 4)):
                if lines[probe].strip().startswith("##"):
                    fm.has_class_doc = True
                    break

    if fm.class_name and not fm.has_class_doc:
        findings.append(
            Finding(
                severity="P1",
                dimension="comments",
                rule="C01",
                location=f"{rel_path}:1",
                message=f"Global class '{fm.class_name}' missing '##' class responsibility doc",
            )
        )

    if fm.class_name:
        for file_sfx, cls_sfx in SUFFIX_CLASS_RULES:
            if fname.endswith(file_sfx) and not fm.class_name.endswith(cls_sfx):
                findings.append(
                    Finding(
                        severity="P1",
                        dimension="naming",
                        rule="A03",
                        location=f"{rel_path}:1",
                        message=f"File '{fname}' expects class_name ending with '{cls_sfx}', got '{fm.class_name}'",
                    )
                )

    is_shell = fname.endswith(("_screen.gd", "_scene.gd", "_stage.gd", "_actor.gd")) or fname in {
        "boot_scene.gd",
        "game_assembler.gd",
        "game_manifest.gd",
    }
    line_limit = 140 if is_shell else 220
    if rel_path.startswith("src/game/") and fm.effective_lines > line_limit:
        findings.append(
            Finding(
                severity="P0" if is_shell else "P1",
                dimension="responsibility",
                rule="M01",
                location=rel_path,
                message=f"Effective lines {fm.effective_lines} exceeds limit {line_limit}",
            )
        )

    funcs: list[dict[str, object]] = []
    active: dict[str, object] | None = None
    for idx, raw in enumerate(lines, start=1):
        cleaned = _strip_gd_comment(raw)
        if not cleaned.strip():
            continue
        m_fn = RE_GD_FUNC.match(cleaned)
        if m_fn and len(m_fn.group("indent")) == 0:
            if active is not None:
                funcs.append(active)
            has_doc = False
            back = idx - 2
            while back >= 0 and (lines[back].strip().startswith("@") or lines[back].strip().startswith("##")):
                if lines[back].strip().startswith("##"):
                    has_doc = True
                    break
                back -= 1
            active = {
                "name": m_fn.group("name"),
                "line": idx,
                "params": _count_params(m_fn.group("params")),
                "has_doc": has_doc,
                "eff_lines": 1,
                "has_await": False,
                "max_indent": 0,
            }
            continue

        if active is not None:
            indent_tabs = len(cleaned) - len(cleaned.lstrip("\t"))
            if indent_tabs == 0 and not cleaned.lstrip().startswith(")"):
                funcs.append(active)
                active = None
            else:
                active["eff_lines"] = int(active["eff_lines"]) + 1
                if RE_AWAIT.search(cleaned):
                    active["has_await"] = True
                if indent_tabs > int(active["max_indent"]):
                    active["max_indent"] = indent_tabs

    if active is not None:
        funcs.append(active)

    need_public_doc = _is_doc_required_public_script(rel_path)
    for fn in funcs:
        name = str(fn["name"])
        ln = int(fn["line"])
        eff = int(fn["eff_lines"])
        params = int(fn["params"])
        has_await = bool(fn["has_await"])
        has_doc = bool(fn["has_doc"])
        max_ind = int(fn["max_indent"])

        fm.max_func_lines = max(fm.max_func_lines, eff)
        fm.max_indent_depth = max(fm.max_indent_depth, max_ind)

        is_public = not name.startswith("_")
        is_override = name in INTERFACE_OVERRIDES
        if is_public:
            fm.public_funcs += 1
            if has_doc:
                fm.documented_public_funcs += 1
            elif need_public_doc and not is_override:
                findings.append(
                    Finding(
                        severity="P1",
                        dimension="comments",
                        rule="C01",
                        location=f"{rel_path}:{ln}",
                        message=f"Public API '{name}()' missing '##' doc comment",
                    )
                )

        if not RE_SNAKE.match(name):
            findings.append(
                Finding(
                    severity="P1",
                    dimension="naming",
                    rule="A02",
                    location=f"{rel_path}:{ln}",
                    message=f"Function '{name}()' must use snake_case",
                )
            )

        bare_name = name.lstrip("_")
        if bare_name in VAGUE_FUNC_NAMES:
            findings.append(
                Finding(
                    severity="P1",
                    dimension="naming",
                    rule="A04",
                    location=f"{rel_path}:{ln}",
                    message=f"Vague function name '{name}()', use domain-specific verb+noun",
                )
            )

        if has_await and name not in LIFECYCLE_HOOKS and not is_override and not name.endswith("_async") and not name.startswith("_on_"):
            findings.append(
                Finding(
                    severity="P1",
                    dimension="naming",
                    rule="A01",
                    location=f"{rel_path}:{ln}",
                    message=f"Coroutine '{name}()' uses await but lacks '_async' suffix",
                )
            )
        if not has_await and name.endswith("_async") and not is_override and "@abstract" not in lines[ln - 1] and (ln < 2 or "@abstract" not in lines[ln - 2]):
            findings.append(
                Finding(
                    severity="P2",
                    dimension="naming",
                    rule="A01",
                    location=f"{rel_path}:{ln}",
                    message=f"Method '{name}()' has '_async' suffix without await",
                )
            )

        if eff > 55:
            findings.append(
                Finding(
                    severity="P1",
                    dimension="responsibility",
                    rule="M02",
                    location=f"{rel_path}:{ln}",
                    message=f"Function '{name}()' has {eff} effective lines (> 55)",
                )
            )
        if params > 5:
            findings.append(
                Finding(
                    severity="P2",
                    dimension="responsibility",
                    rule="M03",
                    location=f"{rel_path}:{ln}",
                    message=f"Function '{name}()' takes {params} parameters (> 5; consider Params/Config object)",
                )
            )
        if max_ind > 4:
            findings.append(
                Finding(
                    severity="P2",
                    dimension="responsibility",
                    rule="M04",
                    location=f"{rel_path}:{ln}",
                    message=f"Function '{name}()' nesting depth {max_ind} (> 4; extract helper or guard clause)",
                )
            )

    is_facade_impl = base_class.startswith("Base") and base_class.endswith("System")
    if fm.public_funcs > 12 and not fname.startswith("base_") and not fname.endswith("_utils.gd") and not is_facade_impl:
        findings.append(
            Finding(
                severity="P1",
                dimension="responsibility",
                rule="M05",
                location=rel_path,
                message=f"Wide public API surface ({fm.public_funcs} public methods > 12; check SRP)",
            )
        )

    is_dumb_view = (
        rel_path.startswith("src/game/widgets/")
        or "/presentation/" in rel_path
        or "/ui/views/" in rel_path
        or "/hud/" in rel_path
        or "/stage/visuals/" in rel_path
    )
    is_domain = rel_path.startswith("src/game/services/") or (
        rel_path.startswith(("src/game/scenes/", "src/game/gameplay/")) and "/domain/" in rel_path
    )
    for ln, cleaned in code_lines:
        if is_dumb_view and RE_VIEW_LEAK.search(cleaned):
            findings.append(
                Finding(
                    severity="P0",
                    dimension="responsibility",
                    rule="M06",
                    location=f"{rel_path}:{ln}",
                    message="Presentation view leaks command or persistence/network call",
                )
            )
        if is_domain and ("/rules/" in rel_path or "/pipeline/" in rel_path) and RE_RULE_EFFECT.search(cleaned):
            findings.append(
                Finding(
                    severity="P0",
                    dimension="responsibility",
                    rule="M06",
                    location=f"{rel_path}:{ln}",
                    message="Pure rule/pipeline script introduces side-effect dependency",
                )
            )
        if is_domain and "/queries/" in rel_path and RE_QUERY_MUTATE.search(cleaned):
            findings.append(
                Finding(
                    severity="P0",
                    dimension="responsibility",
                    rule="M06",
                    location=f"{rel_path}:{ln}",
                    message="Read-only query script invokes mutation",
                )
            )
        if is_domain and cleaned.strip().startswith("extends ") and RE_DOMAIN_NODE.search(cleaned):
            findings.append(
                Finding(
                    severity="P0",
                    dimension="responsibility",
                    rule="M06",
                    location=f"{rel_path}:{ln}",
                    message="Headless domain script inherits Node/Scene type",
                )
            )

    return fm


def _audit_py_file(fp: Path, rel_path: str, findings: list[Finding]) -> FileMetrics:
    lines = fp.read_text(encoding="utf-8", errors="replace").splitlines()
    fm = FileMetrics(rel_path=rel_path, lang="py")
    code_count = 0
    for idx, raw in enumerate(lines, start=1):
        s = raw.strip()
        if not s:
            continue
        if s.startswith("#"):
            if RE_TODO.search(s):
                findings.append(
                    Finding("P2", "comments", "C04", f"{rel_path}:{idx}", f"Unresolved marker: {s[:60]}")
                )
            continue
        code_count += 1
        m_fn = RE_PY_FUNC.match(raw)
        if m_fn:
            name = m_fn.group("name")
            params = _count_params(m_fn.group("params"))
            if not name.startswith("_"):
                fm.public_funcs += 1
            if name.lstrip("_") in VAGUE_FUNC_NAMES:
                findings.append(
                    Finding("P1", "naming", "A04", f"{rel_path}:{idx}", f"Vague function name '{name}()'")
                )
            if params > 6:
                findings.append(
                    Finding("P2", "responsibility", "M03", f"{rel_path}:{idx}", f"Function '{name}()' has {params} params")
                )
    fm.effective_lines = code_count
    if fm.effective_lines > 250:
        findings.append(
            Finding("P1", "responsibility", "M01", rel_path, f"Python module has {fm.effective_lines} effective lines (> 250)")
        )
    return fm


def _collect_targets(root: Path, targets: list[str], use_git_diff: bool) -> list[Path]:
    files: list[Path] = []
    if use_git_diff:
        out = subprocess.check_output(
            ["git", "diff", "--name-only", "--diff-filter=ACMR", "HEAD"],
            cwd=root,
            text=True,
        )
        untracked = subprocess.check_output(
            ["git", "ls-files", "--others", "--exclude-standard"],
            cwd=root,
            text=True,
        )
        for rel in sorted(set(out.splitlines() + untracked.splitlines())):
            p = (root / rel).resolve()
            if p.is_file() and p.suffix in {".gd", ".py"}:
                files.append(p)
        return files

    scan_roots = [root / t for t in targets] if targets else [root / "src"]
    for item in scan_roots:
        resolved = item.resolve()
        if resolved.is_file() and resolved.suffix in {".gd", ".py"}:
            files.append(resolved)
        elif resolved.is_dir():
            for fp in sorted(resolved.rglob("*")):
                if fp.is_file() and fp.suffix in {".gd", ".py"} and "__pycache__" not in fp.parts:
                    files.append(fp)
    return files


def _score_dimension(findings: Iterable[Finding], dimension: str) -> int:
    penalty = 0
    for f in findings:
        if f.dimension != dimension:
            continue
        if f.severity == "P0":
            penalty += 25
        elif f.severity == "P1":
            penalty += 6
        else:
            penalty += 2
    return max(0, 100 - penalty)


def run_audit(root: Path, targets: list[str], use_git_diff: bool) -> AuditReport:
    report = AuditReport(root=root.as_posix())
    files = _collect_targets(root, targets, use_git_diff)
    report.files_scanned = len(files)

    for fp in files:
        rel_path = fp.relative_to(root).as_posix()
        if fp.suffix == ".gd":
            report.metrics.append(_audit_gd_file(fp, rel_path, report.findings))
        elif fp.suffix == ".py":
            report.metrics.append(_audit_py_file(fp, rel_path, report.findings))

    report.naming_score = _score_dimension(report.findings, "naming")
    report.comment_score = _score_dimension(report.findings, "comments")
    report.responsibility_score = _score_dimension(report.findings, "responsibility")
    report.total_score = round(
        report.naming_score * 0.30 + report.comment_score * 0.25 + report.responsibility_score * 0.45
    )

    has_p0 = any(f.severity == "P0" for f in report.findings)
    if has_p0 or report.total_score < 70:
        report.verdict = "REJECT"
    elif report.total_score < 85:
        report.verdict = "CONDITIONAL_PASS"
    else:
        report.verdict = "PASS"
    return report


def _render_text(report: AuditReport) -> str:
    lines = [
        f"[Code-Acceptance] Verdict={report.verdict} Total={report.total_score}/100 Files={report.files_scanned}",
        f"  Naming={report.naming_score}/100 | Comments={report.comment_score}/100 | Responsibility={report.responsibility_score}/100",
    ]
    if not report.findings:
        lines.append("  No static issues detected.")
        return "\n".join(lines)

    order = {"P0": 0, "P1": 1, "P2": 2}
    for f in sorted(report.findings, key=lambda x: (order.get(x.severity, 9), x.dimension, x.location)):
        lines.append(f"  [{f.severity}][{f.rule}][{f.dimension}] {f.location} -> {f.message}")
    return "\n".join(lines)


def main() -> int:
    parser = argparse.ArgumentParser(description="Code acceptance static pre-auditor")
    parser.add_argument("--target", action="append", default=[], help="Target file or directory relative to repo root")
    parser.add_argument("--git-diff", action="store_true", help="Audit modified and untracked files in git")
    parser.add_argument("--json", action="store_true", help="Emit JSON report")
    args = parser.parse_args()

    root = Path(__file__).resolve().parents[4]
    report = run_audit(root, args.target, args.git_diff)
    if args.json:
        print(json.dumps(asdict(report), ensure_ascii=False, indent=2))
    else:
        print(_render_text(report))
    return 0 if report.verdict != "REJECT" else 1


if __name__ == "__main__":
    sys.exit(main())
