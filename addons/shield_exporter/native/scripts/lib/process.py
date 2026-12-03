"""
模块职责: 跨平台子进程调度、UTF-8 控制台适配、只读树安全清理与临时离线密钥上下文管理。

核心能力:
- 提供 configure_utf8_stdio 与 run_capture，防止 Windows GBK 控制台或管道出现编解码异常。
- 提供 safe_rmtree 兼容 Windows 只读文件锁清理。
- 提供 temporary_key_file 上下文管理器，按优先级解析主密钥并在使用临时 Base64 密钥后全零覆写销毁。

边界与依赖:
- 仅依赖 Python 标准库与路径参数，不承载具体业务工具链逻辑。
"""

from __future__ import annotations

import base64
import os
import shutil
import stat
import subprocess
import sys
import tempfile
from collections.abc import Callable, Iterator, Mapping, Sequence
from contextlib import contextmanager
from pathlib import Path
from typing import Final

__all__: Final[tuple[str, ...]] = (
    "configure_utf8_stdio",
    "run",
    "run_capture",
    "safe_rmtree",
    "temporary_key_file",
)


def configure_utf8_stdio() -> None:
    """统一将标准输出与错误流切换为 UTF-8，防止 Windows 默认代码页打印中文异常。"""
    for stream in (sys.stdout, sys.stderr):
        if callable(reconfigure := getattr(stream, "reconfigure", None)):
            reconfigure(encoding="utf-8", errors="replace")


def safe_rmtree(path: Path) -> None:
    """递归删除目录树，遇到只读文件属性锁定时自动去除只读位并重试删除。"""
    if not path.exists():
        return

    def _clear_readonly_and_retry(func: Callable[[str], None], target: str) -> None:
        mode = 0o700 if os.path.isdir(target) else (stat.S_IWRITE | stat.S_IREAD)
        os.chmod(target, mode)
        func(target)

    if sys.version_info >= (3, 12):
        shutil.rmtree(path, onexc=lambda func, target, _exc: _clear_readonly_and_retry(func, target))
    else:
        shutil.rmtree(path, onerror=lambda func, target, _exc: _clear_readonly_and_retry(func, target))


def run(
    cmd: Sequence[str],
    *,
    cwd: Path | None = None,
    env: Mapping[str, str] | None = None,
    quiet: bool = False,
    echo: bool | None = None,
) -> None:
    """执行外部命令并在失败时抛出异常，支持分别控制命令行回显与标准输出屏蔽。"""
    should_echo = (not quiet) if echo is None else echo
    if should_echo:
        print(f"[Run] {' '.join(cmd)}", flush=True)
    stdout = subprocess.DEVNULL if quiet else None
    subprocess.run(list(cmd), cwd=str(cwd) if cwd else None, env=dict(env) if env is not None else None, check=True, stdout=stdout)


def run_capture(
    cmd: Sequence[str],
    *,
    cwd: Path | None = None,
    env: Mapping[str, str] | None = None,
) -> str:
    """执行外部命令并以 UTF-8 安全解码返回去除首尾空白的标准输出文本。"""
    proc = subprocess.run(
        list(cmd),
        cwd=str(cwd) if cwd else None,
        env=dict(env) if env is not None else None,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        check=True,
    )
    return proc.stdout.strip()


@contextmanager
def temporary_key_file(
    explicit_key: str,
    env: Mapping[str, str],
    default_key_file: Path,
) -> Iterator[Path]:
    """按参数、环境变量路径、Base64 密钥与默认路径解析主密钥，临时文件退出时强制全零覆写删除。"""
    if key_arg := (explicit_key.strip() or env.get("SHIELD_KEY_FILE", "").strip()):
        yield Path(key_arg)
        return

    if not (key_b64 := env.get("SHIELD_KEY_B64", "").strip()):
        yield default_key_file
        return

    raw_bytes = base64.b64decode(key_b64)
    fd, tmp_name = tempfile.mkstemp(prefix="shield_ci_key_", suffix=".skey")
    try:
        # Windows 不支持 os.fchmod，仅在 POSIX 宿主收紧临时私钥文件权限
        if hasattr(os, "fchmod"):
            os.fchmod(fd, 0o600)
        os.write(fd, raw_bytes)
    finally:
        os.close(fd)

    temp_key_path = Path(tmp_name)
    try:
        yield temp_key_path
    finally:
        if temp_key_path.exists():
            size = temp_key_path.stat().st_size
            with temp_key_path.open("r+b") as wf:
                wf.write(b"\x00" * size)
            temp_key_path.unlink(missing_ok=True)
