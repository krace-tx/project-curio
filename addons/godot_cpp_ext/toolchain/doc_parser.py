#!/usr/bin/env python3
"""
C++ GDCLASS 源码注释、方法签名与绑定元数据解析器。

模块定位与核心流程：
1. 扫描 C++ 桥接源码首部模块说明、GDCLASS 类声明注释及 _bind_methods 绑定注册表；
2. 定位绑定成员函数的多行形参签名、返回值与前置注释，映射为 Godot 标准类型名；
3. 组装不可变 ClassDocSpec 数据模型供上层 XML 渲染器消费。

依赖边界与约束：
- 仅依赖 Python 3.12 标准库，供同目录 doc_emitter.py 调用；
- 不含 GDCLASS 宏的纯算法源码自动快速跳过。
"""

from collections.abc import Sequence
from dataclasses import dataclass
from itertools import takewhile
from pathlib import Path
import re
from typing import Final

# 属性类型枚举名与属性名称二元组。
type PropertySpec = tuple[str, str]

# C++ 原生类型与 Godot 帮助系统类型名称映射表。
CPP_TO_GODOT_TYPES: Final[dict[str, str]] = {
    "void": "void",
    "bool": "bool",
    "int": "int",
    "int8_t": "int",
    "int16_t": "int",
    "int32_t": "int",
    "int64_t": "int",
    "uint8_t": "int",
    "uint16_t": "int",
    "uint32_t": "int",
    "uint64_t": "int",
    "size_t": "int",
    "float": "float",
    "double": "float",
    "real_t": "float",
    "Vector2": "Vector2",
    "Vector2i": "Vector2i",
    "Vector3": "Vector3",
    "Vector3i": "Vector3i",
    "Vector4": "Vector4",
    "Color": "Color",
    "Rect2": "Rect2",
    "Transform2D": "Transform2D",
    "Transform3D": "Transform3D",
    "Quaternion": "Quaternion",
    "Basis": "Basis",
    "AABB": "AABB",
    "Plane": "Plane",
    "RID": "RID",
    "String": "String",
    "StringName": "StringName",
    "NodePath": "NodePath",
    "Variant": "Variant",
    "Array": "Array",
    "Dictionary": "Dictionary",
    "Callable": "Callable",
    "Signal": "Signal",
    "PackedByteArray": "PackedByteArray",
    "PackedInt32Array": "PackedInt32Array",
    "PackedInt64Array": "PackedInt64Array",
    "PackedFloat32Array": "PackedFloat32Array",
    "PackedFloat64Array": "PackedFloat64Array",
    "PackedStringArray": "PackedStringArray",
    "PackedVector2Array": "PackedVector2Array",
    "PackedVector3Array": "PackedVector3Array",
    "PackedColorArray": "PackedColorArray",
}

# 匹配继承自公开基类的 C++ 扩展类声明头。
RE_CLASS_DECL: Final[re.Pattern[str]] = re.compile(
    r"^\s*class\s+([A-Za-z_][A-Za-z0-9_]*)\s*:\s*public\s+([A-Za-z0-9_:]+)\s*\{"
)

# 匹配 ClassDB::bind_method 与 bind_static_method 注册语句。
RE_METHOD_BIND: Final[re.Pattern[str]] = re.compile(
    r'bind_(static_)?method\s*\(\s*(?:[A-Za-z0-9_"]+\s*,\s*)?(?:godot::)?D_METHOD\s*\(([^)]+)\)\s*,\s*&([A-Za-z_][A-Za-z0-9_]*)::([A-Za-z_][A-Za-z0-9_]*)'
)

# 匹配 ADD_SIGNAL 注册语句中的信号名称。
RE_SIGNAL_DECL: Final[re.Pattern[str]] = re.compile(r'ADD_SIGNAL\s*\(\s*MethodInfo\s*\(\s*"([A-Za-z_][A-Za-z0-9_]*)"')

# 匹配 ADD_PROPERTY 注册语句中的属性类型与名称。
RE_PROPERTY_DECL: Final[re.Pattern[str]] = re.compile(
    r'ADD_PROPERTY\s*\(\s*PropertyInfo\s*\(\s*Variant::([A-Z0-9_]+)\s*,\s*"([A-Za-z_][A-Za-z0-9_]*)"'
)

# 匹配双引号包裹的字符串字面量内容。
RE_QUOTED_STR: Final[re.Pattern[str]] = re.compile(r'"([^"]+)"')

# 匹配需要剥离的 C++ 类型修饰词与属性注解。
RE_TYPE_NOISE: Final[re.Pattern[str]] = re.compile(r"\b(?:const|volatile|inline|static|virtual|nodiscard)\b|\[\[[^\]]+\]\]")


@dataclass(frozen=True, slots=True, kw_only=True)
class MethodDocSpec:
    """单个导出方法的签名契约与文档描述。"""

    gd_name: str
    arg_names: tuple[str, ...]
    arg_types: tuple[str, ...]
    return_type: str
    qualifiers: str
    description: str


@dataclass(frozen=True, slots=True, kw_only=True)
class ClassDocSpec:
    """单个 GDCLASS 扩展类的完整结构化文档模型。"""

    name: str
    inherits: str
    brief: str
    description: str
    methods: tuple[MethodDocSpec, ...]
    members: tuple[PropertySpec, ...]
    signals: tuple[str, ...]


@dataclass(frozen=True, slots=True)
class _MethodSignature:
    """内部解析产出的 C++ 成员函数签名快照。"""

    return_type: str
    arg_types: tuple[str, ...]
    qualifiers: str
    description: str


def map_cpp_type(raw_type: str) -> str:
    """将 C++ 形参或返回类型规整为 Godot 帮助系统标准类型名。"""
    cleaned = RE_TYPE_NOISE.sub("", raw_type).replace("&", "").replace("*", "").strip().removeprefix("godot::").strip()
    if ref_match := re.match(r"^(?:godot::)?Ref<\s*([^>]+?)\s*>$", cleaned):
        return ref_match.group(1).strip().removeprefix("godot::")
    if cleaned.startswith("TypedArray<") and cleaned.endswith(">"):
        return f"Array[{map_cpp_type(cleaned[11:-1].strip())}]"
    return CPP_TO_GODOT_TYPES.get(cleaned, cleaned or "Variant")


def _extract_leading_comments(lines: Sequence[str], target_line: int) -> list[str]:
    """向上收集紧邻目标行上方连续的单行注释文本。"""
    above = (lines[i].strip() for i in range(target_line - 1, -1, -1))
    raw_block = list(takewhile(lambda s: s.startswith("//"), above))
    return [text for s in reversed(raw_block) if (text := s[2:].strip())]


def _extract_file_header(lines: Sequence[str]) -> list[str]:
    """提取源码文件顶部连续的单行模块注释。"""
    top_block = takewhile(lambda s: s.startswith("//"), (ln.strip() for ln in lines))
    return [text for s in top_block if (text := s[2:].strip())]


def _find_class_end(lines: Sequence[str], start_line: int) -> int:
    """按花括号配对深度定位类定义结束行下标。"""
    depth = 0
    for idx in range(start_line, len(lines)):
        depth += lines[idx].count("{") - lines[idx].count("}")
        if depth <= 0:
            return idx
    return len(lines) - 1


def _split_top_level_params(raw_params: str) -> list[str]:
    """按顶层逗号切分 C++ 形参列表并忽略模板参数内部逗号。"""
    parts: list[str] = []
    depth = 0
    buf: list[str] = []
    for ch in raw_params:
        depth += (ch in "<(") - (ch in ">)" and depth > 0)
        if ch == "," and depth == 0:
            if item := "".join(buf).strip():
                parts.append(item)
            buf.clear()
        else:
            buf.append(ch)
    if tail := "".join(buf).strip():
        parts.append(tail)
    return parts


def _consume_balanced_parens(lines: Sequence[str], start_idx: int, end_limit: int, initial_tail: str) -> tuple[str, str]:
    """从左括号后扫描跨行文本直至圆括号闭合，返回形参串与函数尾修饰串。"""
    buf = initial_tail
    cur_idx = start_idx
    depth = 1
    pos = 0
    while depth > 0:
        while pos < len(buf) and depth > 0:
            depth += (buf[pos] == "(") - (buf[pos] == ")")
            pos += 1
        if depth == 0 or cur_idx >= end_limit:
            break
        cur_idx += 1
        buf = f"{buf} {lines[cur_idx]}"
    params_raw = buf[: max(0, pos - 1)]
    after_paren = buf[pos:]
    brace_pos = after_paren.find("{")
    tail_qual = after_paren[:brace_pos] if brace_pos >= 0 else after_paren
    return params_raw, tail_qual


def _is_candidate_method_line(line: str) -> bool:
    """判断源码行是否可能为成员函数定义起始行。"""
    stripped = line.strip()
    if stripped.startswith("//") or stripped.endswith(";"):
        return False
    return not any(tok in stripped for tok in ("bind_method", "bind_static_method", "D_METHOD"))


def _find_method_signature(lines: Sequence[str], start_line: int, end_line: int, cpp_name: str) -> _MethodSignature:
    """在类行区间内定位指定成员函数定义并解析其返回类型、参数类型与前置注释。"""
    sig_re = re.compile(rf"^\s*(?:([A-Za-z0-9_:<>*&\s\[\]]+?)\s+)?{re.escape(cpp_name)}\s*\(")
    for idx in range(start_line, end_line + 1):
        line = lines[idx]
        if not _is_candidate_method_line(line) or not (m := sig_re.match(line)):
            continue
        ret_raw = (m.group(1) or "").strip()
        if ret_raw in {"return", "else", "if"}:
            continue
        params_raw, tail_qual = _consume_balanced_parens(lines, idx, end_line, line[m.end() :])
        quals = [q for q, hit in (("static", "static" in ret_raw.split()), ("const", "const" in tail_qual.split())) if hit]
        strip_var_re = re.compile(r"[A-Za-z_][A-Za-z0-9_]*\s*(?:=.*)?$")
        arg_types = tuple(map_cpp_type(strip_var_re.sub("", p).strip()) for p in _split_top_level_params(params_raw))
        desc = "\n".join(_extract_leading_comments(lines, idx))
        return _MethodSignature(map_cpp_type(ret_raw), arg_types, " ".join(quals), desc)
    return _MethodSignature("void", (), "", "")


def _build_method_spec(lines: Sequence[str], start_idx: int, end_idx: int, bind_match: re.Match[str]) -> MethodDocSpec | None:
    """将单条 D_METHOD 绑定记录与类内成员函数签名合并为 MethodDocSpec。"""
    d_args = RE_QUOTED_STR.findall(bind_match.group(2))
    if not d_args:
        return None
    gd_name, *rest_names = d_args
    arg_names = tuple(rest_names)
    sig = _find_method_signature(lines, start_idx, end_idx, bind_match.group(4))
    qual = sig.qualifiers
    if bind_match.group(1) is not None and "static" not in qual:
        qual = f"static {qual}".strip()
    padded_types = tuple(sig.arg_types[i] if i < len(sig.arg_types) else "Variant" for i in range(len(arg_names)))
    return MethodDocSpec(
        gd_name=gd_name,
        arg_names=arg_names,
        arg_types=padded_types,
        return_type=sig.return_type,
        qualifiers=qual,
        description=sig.description,
    )


def _merge_class_comments(cls_comments: list[str], file_header: list[str]) -> list[str]:
    """合并类声明前置注释与文件头模块注释，消除重复行。"""
    if not cls_comments:
        return file_header
    if not file_header or cls_comments == file_header:
        return cls_comments
    return [*cls_comments, *(ln for ln in file_header if ln not in cls_comments)]


def parse_cpp_classes(cpp_path: Path) -> list[ClassDocSpec]:
    """解析单个 C++ 源文件内全部 GDCLASS 类并返回结构化文档规格列表。"""
    text = cpp_path.read_text(encoding="utf-8")
    if "GDCLASS" not in text:
        return []
    lines = text.splitlines()
    file_header = _extract_file_header(lines)
    specs: list[ClassDocSpec] = []

    idx = 0
    while idx < len(lines):
        if (m_cls := RE_CLASS_DECL.match(lines[idx])) is None:
            idx += 1
            continue
        end_idx = _find_class_end(lines, idx)
        merged_desc = _merge_class_comments(_extract_leading_comments(lines, idx), file_header)
        block_text = "\n".join(lines[idx : end_idx + 1])
        methods = tuple(
            spec
            for bm in RE_METHOD_BIND.finditer(block_text)
            if (spec := _build_method_spec(lines, idx, end_idx, bm)) is not None
        )
        specs.append(
            ClassDocSpec(
                name=m_cls.group(1),
                inherits=map_cpp_type(m_cls.group(2)),
                brief=merged_desc[0] if merged_desc else "",
                description="\n".join(merged_desc),
                methods=methods,
                members=tuple(RE_PROPERTY_DECL.findall(block_text)),
                signals=tuple(RE_SIGNAL_DECL.findall(block_text)),
            )
        )
        idx = end_idx + 1
    return specs
