# -*- coding: utf-8 -*-
"""Declarative forbidden-pattern rules for R01~R04, R07, R08, R11, R13, and R21."""

from __future__ import annotations

import re
from typing import Tuple

from ..context import WorkspaceContext
from ..models import ForbiddenPatternSpec, RuleFunc, RuleResult, Violation


def make_pattern_checker(spec: ForbiddenPatternSpec) -> RuleFunc:
    def _check(ctx: WorkspaceContext) -> RuleResult:
        res = RuleResult(
            rule_id=spec.rule_id,
            title=spec.title,
            pass_summary=spec.pass_summary,
            fail_header=spec.fail_header,
        )
        for sf in ctx.iter_files(
            prefixes=spec.prefixes,
            exts=spec.exts,
            exclude_paths=spec.exclude_paths,
        ):
            line_stream = (
                sf.code_lines
                if (spec.code_only and sf.ext == ".gd")
                else enumerate(sf.lines, start=1)
            )
            for ln, text in line_stream:
                if spec.ignore_md_tables and sf.ext == ".md" and text.strip().startswith("|"):
                    continue
                if spec.pattern.search(text):
                    v = Violation(location=f"{sf.rel_path}:{ln}", message=text.strip())
                    if spec.as_warning:
                        res.warnings.append(v)
                    else:
                        res.errors.append(v)
        return res

    return _check


DECLARATIVE_PATTERN_SPECS: Tuple[ForbiddenPatternSpec, ...] = (
    ForbiddenPatternSpec(
        rule_id="R01",
        title="Network Facade Convention",
        pass_summary="Network facade convention (App.net)",
        fail_header="Deprecated 'App.network' usage detected (use 'App.net')",
        pattern=re.compile(r"\bApp\.network\b"),
        prefixes=("src/",),
        exts=(".gd",),
    ),
    ForbiddenPatternSpec(
        rule_id="R02",
        title="Codec Kernel Path",
        pass_summary="Codec kernel path under core/codec/",
        fail_header="Deprecated path 'infra/param/' or 'infra/params/' detected; use 'core/codec/'",
        pattern=re.compile(r"infra/params?/"),
        prefixes=("src/", "addons/", "docs/"),
        exts=(".gd", ".md", ".tscn"),
        code_only=False,
    ),
    ForbiddenPatternSpec(
        rule_id="R03",
        title="Plural Asset Container Path",
        pass_summary="Plural asset container path under assets/videos/",
        fail_header="Deprecated singular path 'assets/video/' detected; use 'assets/videos/'",
        pattern=re.compile(r"assets/video/"),
        prefixes=("src/", "addons/", "docs/"),
        exts=(".gd", ".md", ".tscn"),
        code_only=False,
    ),
    ForbiddenPatternSpec(
        rule_id="R04",
        title="Framework 6-Domain Canonical Paths",
        pass_summary="Framework 6-domain paths verified with zero legacy servers/ or core grab-bag paths",
        fail_header="Deprecated framework/servers/ or core/{types,object,io}/ path detected",
        pattern=re.compile(r"(?:modules|servers)/log/|framework/modules/logger/|framework/servers/|framework/core/(?:types|object|io)/"),
        prefixes=("src/", "addons/", "docs/"),
        exts=(".gd", ".md", ".tscn"),
        code_only=False,
        ignore_md_tables=False,
    ),
    ForbiddenPatternSpec(
        rule_id="R07",
        title="Unidirectional Dependency & Project-Agnostic Framework/Addon Boundary",
        pass_summary="Unidirectional and project-agnostic boundary with zero business or project-name leaks",
        fail_header="Reverse dependency or project-specific identifier leak inside framework or generic addons",
        pattern=re.compile(r'(?<!`)res://src/(shared|bootstrap|modules|features|assets|app|game|test)/|\b(curio|PCUR)\b|project[_-]?curio|file:///', re.IGNORECASE),
        prefixes=(
            "src/framework/",
            "addons/steam_publisher/",
            "addons/godot_env_sync/",
            "addons/shield_exporter/",
            "addons/build_isolation/",
            "addons/flow_graph/",
            "addons/perf_stat/",
            "addons/godot_cpp_ext/",
        ),
        exts=(".gd", ".md", ".tscn", ".tres", ".cfg"),
        code_only=False,
        ignore_md_tables=False,
    ),
    ForbiddenPatternSpec(
        rule_id="R08",
        title="Explicit Dependency Injection",
        pass_summary="Explicit dependency injection with zero implicit App.xxx across all 6 framework domains",
        fail_header="Implicit 'App.xxx' access inside framework domain layers (outside runtime/)",
        pattern=re.compile(r"\bApp\."),
        prefixes=(
            "src/framework/core/",
            "src/framework/platform/",
            "src/framework/content/",
            "src/framework/media/",
            "src/framework/device/",
            "src/framework/systems/",
        ),
        exts=(".gd",),
    ),
    ForbiddenPatternSpec(
        rule_id="R11",
        title="Core Role Naming & Anti-Utils Guard",
        pass_summary="Core role-based naming verified with zero legacy *Utils, *Helper, or *Ops classes",
        fail_header="Deprecated *Utils symbol or forbidden *Utils/*Helper/*Ops core class declaration detected",
        pattern=re.compile(
            r"\b(FileCodecUtils|FileCodecType|ImageFileCodec|Texture2DFileCodec|ImageCodecUtils|ResourceCodecUtils|"
            r"FileUtils|CryptoUtils|NodeUtils|MemoryUtils|CoordUtils|TimeUtils|UuidUtils|VersionUtils|"
            r"AsyncUtils|SpineUtils)\b|TimeUtils\.wait_safe|^class_name\s+[A-Z][A-Za-z0-9_]*(?:Utils|Helper|Ops)\b"
        ),
        prefixes=("src/",),
        exts=(".gd",),
    ),
    ForbiddenPatternSpec(
        rule_id="R13",
        title="Structured Logger Enforcement",
        pass_summary="No raw print() statements found",
        fail_header="Raw print() statements found; use App.logger",
        pattern=re.compile(r"^\s*print\("),
        prefixes=("src/framework/", "src/app/", "src/features/"),
        exts=(".gd",),
        as_warning=True,
    ),
    ForbiddenPatternSpec(
        rule_id="R21",
        title="SPCK Virtual Path Enumeration Guard",
        pass_summary="SPCK virtual path guard with zero raw DirAccess or ResourceLoader.list_directory outside SandboxFS",
        fail_header="Forbidden raw DirAccess or ResourceLoader.list_directory usage outside SandboxFS",
        pattern=re.compile(r"\bDirAccess\b|ResourceLoader\.list_directory\b"),
        prefixes=(
            "src/framework/",
            "src/app/",
            "src/features/",
        ),
        exclude_paths=("src/framework/platform/io/sandbox_fs.gd",),
        exts=(".gd",),
    ),
)
