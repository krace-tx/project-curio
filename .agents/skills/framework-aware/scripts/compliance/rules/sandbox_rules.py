# -*- coding: utf-8 -*-
"""Sandbox persistence (user://) topology and Tier-2 STORAGE_DOMAIN ownership checker (R16)."""

from __future__ import annotations

import re

from ..context import WorkspaceContext
from ..models import RuleResult, Violation
from .architecture_rules import strip_module_prefix


def check_sandbox_persistence(ctx: WorkspaceContext) -> RuleResult:
    """R16: Enforce zero raw user:// literals in app/features & 1:1 STORAGE_DOMAIN ownership."""
    res = RuleResult(
        rule_id="R16",
        title="Sandbox Persistence Topology & Tier-2 Ownership",
        pass_summary="Sandbox persistence topology & Tier-2 domain ownership (user:// & StorageItem)",
        fail_header="Sandbox persistence topology & Tier-2 domain violations",
    )
    target_prefixes = ("src/app/", "src/features/")
    for sf in ctx.iter_files(prefixes=target_prefixes, exts=(".gd", ".tscn", ".tres")):
        for ln, line in sf.code_lines:
            if '"user://' in line or "'user://" in line:
                res.errors.append(
                    Violation(
                        location=f"{sf.rel_path}:{ln}",
                        message="Raw 'user://' literal outside framework (use StorageItem.for_config / for_save)",
                    )
                )

    re_construct = re.compile(r"\bStorageItem\.(new|for_config|for_save)\s*\(")
    re_domain = re.compile(r'const\s+STORAGE_DOMAIN(?:\s*:\s*StringName)?\s*=\s*&"([^"]+)"')
    re_mod_entity_path = re.compile(r"^(?:domain|data)/(.+/)?[a-z0-9_]+_entity\.gd$")
    re_app_host_entity_path = re.compile(
        r"^src/app/(settings|account|session)/(?:([a-z][a-z0-9_]*)/)?(?:(?:domain|data)/)?(.+/)?[a-z0-9_]+_entity\.gd$"
    )

    for sf in ctx.iter_files(prefixes=target_prefixes, exts=(".gd",)):
        owner_domain = ""
        is_entity = False
        if sf.rel_path.startswith("src/features/"):
            mod_name, sub_rel = ctx.resolve_module_owner(sf.rel_path)
            if mod_name:
                owner_domain = strip_module_prefix(mod_name)
                is_entity = bool(re_mod_entity_path.search(sub_rel))
        elif sf.rel_path.startswith(("src/app/settings/", "src/app/account/", "src/app/session/")):
            m_host = re_app_host_entity_path.match(sf.rel_path)
            if m_host:
                owner_domain = strip_module_prefix(m_host.group(2) or m_host.group(1))
                is_entity = True

        for ln, line in sf.code_lines:
            if not is_entity and re_construct.search(line):
                res.errors.append(
                    Violation(
                        location=f"{sf.rel_path}:{ln}",
                        message="StorageItem constructed outside '*_entity.gd' under 'src/app/{settings,account,session}/' or 'src/features/'",
                    )
                )
            m_dom = re_domain.search(line)
            if m_dom:
                declared = m_dom.group(1)
                if not is_entity:
                    res.errors.append(
                        Violation(
                            location=f"{sf.rel_path}:{ln}",
                            message="STORAGE_DOMAIN only allowed inside '*_entity.gd'",
                        )
                    )
                elif declared != owner_domain:
                    res.errors.append(
                        Violation(
                            location=f"{sf.rel_path}:{ln}",
                            message=f"Tier-2 STORAGE_DOMAIN mismatch (expected '&\"{owner_domain}\"', got '&\"{declared}\"')",
                        )
                    )
    return res
