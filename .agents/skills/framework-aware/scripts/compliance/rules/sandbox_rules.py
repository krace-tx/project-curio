# -*- coding: utf-8 -*-
"""Sandbox persistence (user://) topology and Tier-2 STORAGE_DOMAIN ownership checker (R16)."""

from __future__ import annotations

import re

from ..context import WorkspaceContext
from ..models import RuleResult, Violation


def check_sandbox_persistence(ctx: WorkspaceContext) -> RuleResult:
    """R16: Enforce zero raw user:// literals in game & 1:1 STORAGE_DOMAIN ownership in game/services/*/*_entity.gd."""
    res = RuleResult(
        rule_id="R16",
        title="Sandbox Persistence Topology & Tier-2 Ownership",
        pass_summary="Sandbox persistence topology & Tier-2 domain ownership (user:// & StorageItem)",
        fail_header="Sandbox persistence topology & Tier-2 domain violations",
    )
    target_prefixes = ("src/game",)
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
    re_service_entity = re.compile(r"^src/game/services/([a-z][a-z0-9_]*)/(?:.+/)?[a-z0-9_]+_entity\.gd$")

    for sf in ctx.iter_files(prefixes=target_prefixes, exts=(".gd",)):
        owner_domain = ""
        is_entity = False
        m_ent = re_service_entity.match(sf.rel_path)
        if m_ent and m_ent.group(1) != "contracts":
            owner_domain = m_ent.group(1)
            is_entity = True

        for ln, line in sf.code_lines:
            if not is_entity and re_construct.search(line):
                res.errors.append(
                    Violation(
                        location=f"{sf.rel_path}:{ln}",
                        message="StorageItem constructed outside 'src/game/services/<slice>/*_entity.gd'",
                    )
                )
            m_dom = re_domain.search(line)
            if m_dom:
                declared = m_dom.group(1)
                if not is_entity:
                    res.errors.append(
                        Violation(
                            location=f"{sf.rel_path}:{ln}",
                            message="STORAGE_DOMAIN only allowed inside 'src/game/services/<slice>/*_entity.gd'",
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
