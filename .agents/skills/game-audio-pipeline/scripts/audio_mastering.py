"""基于 ffmpeg 与 ffprobe 的游戏音频母带处理与五道量化门禁工具。"""

from __future__ import annotations

import argparse
import json
import re
import shutil
import subprocess
import sys
import tempfile
from dataclasses import dataclass
from pathlib import Path
from typing import Any


@dataclass(frozen=True, slots=True)
class AudioProfile:
    """单类游戏音频的编码、响度、时长与门禁基准配置。"""

    kind: str
    exts: tuple[str, ...]
    channels: int
    sample_rate: int
    target_lufs: float
    lufs_tolerance: float
    true_peak_db: float
    min_duration: float
    max_duration: float
    fade_in_ms: float
    fade_out_ms: float
    default_crossfade: float
    highpass_hz: int
    prefix_regex: str


PROFILES: dict[str, AudioProfile] = {
    "bgm": AudioProfile(
        "bgm", (".ogg", ".mp3"), 2, 48000, -16.0, 2.5, -1.5,
        10.0, 300.0, 0.0, 0.0, 1.5, 0, r"^bgm_[a-z0-9_]+\.(ogg|mp3)$",
    ),
    "ambience": AudioProfile(
        "ambience", (".ogg", ".mp3"), 2, 48000, -22.0, 3.0, -2.0,
        8.0, 300.0, 0.0, 0.0, 2.0, 40, r"^amb_[a-z0-9_]+\.(ogg|mp3)$",
    ),
    "sfx": AudioProfile(
        "sfx", (".wav",), 1, 48000, -14.0, 3.5, -1.0,
        0.05, 6.0, 3.0, 15.0, 0.0, 0, r"^sfx_[a-z0-9_]+\.wav$",
    ),
    "ui": AudioProfile(
        "ui", (".wav",), 1, 48000, -18.0, 3.5, -1.5,
        0.03, 1.5, 2.0, 10.0, 0.0, 0, r"^(ui|sfx)_[a-z0-9_]+\.wav$",
    ),
    "voice": AudioProfile(
        "voice", (".ogg", ".mp3"), 1, 48000, -16.0, 2.5, -1.0,
        0.2, 60.0, 5.0, 20.0, 0.0, 80, r"^vo_[a-z0-9_]+\.(ogg|mp3)$",
    ),
}

_EXT_CODECS: dict[str, str] = {".ogg": "vorbis", ".mp3": "mp3", ".wav": "pcm_s16le"}


def _require_tool(name: str) -> str:
    path = shutil.which(name)
    if not path:
        raise RuntimeError(f"Missing required tool: {name}")
    return path


def _run_cmd(cmd: list[str]) -> subprocess.CompletedProcess[str]:
    proc = subprocess.run(cmd, capture_output=True, text=True, check=False)
    if proc.returncode != 0:
        raise RuntimeError(f"Command failed: {' '.join(cmd)}\n{proc.stderr.strip()}")
    return proc


def _has_encoder(ffmpeg: str, encoder: str) -> bool:
    proc = _run_cmd([ffmpeg, "-hide_banner", "-encoders"])
    return bool(re.search(rf"\b{re.escape(encoder)}\b", proc.stdout))


def probe_audio(path: Path) -> dict[str, Any]:
    """提取音频基础流元数据与时长。"""
    ffprobe = _require_tool("ffprobe")
    proc = _run_cmd([
        ffprobe, "-v", "error", "-select_streams", "a:0",
        "-show_entries", "stream=codec_name,sample_rate,channels,duration:format=duration",
        "-of", "json", str(path),
    ])
    payload = json.loads(proc.stdout)
    streams = payload.get("streams") or []
    if not streams:
        raise RuntimeError(f"No audio stream found in {path}")
    stream = streams[0]
    dur_raw = stream.get("duration") or (payload.get("format") or {}).get("duration") or "0"
    return {
        "codec_name": str(stream.get("codec_name", "")),
        "sample_rate": int(stream.get("sample_rate", 0)),
        "channels": int(stream.get("channels", 0)),
        "duration": float(dur_raw),
    }


def _measure_loudness_and_dc(path: Path) -> dict[str, float]:
    ffmpeg = _require_tool("ffmpeg")
    proc = _run_cmd([
        ffmpeg, "-hide_banner", "-nostats", "-i", str(path),
        "-af", "ebur128=peak=true,astats=metadata=0:reset=0",
        "-f", "null", "-",
    ])
    lufs_m = re.findall(r"I:\s*(-?\d+(?:\.\d+)?)\s*LUFS", proc.stderr)
    peak_m = re.findall(r"Peak:\s*(-?\d+(?:\.\d+)?)\s*dBFS", proc.stderr)
    rms_m = re.findall(r"RMS level dB:\s*(-?\d+(?:\.\d+)?)", proc.stderr)
    dc_m = re.findall(r"DC offset:\s*(-?\d+(?:\.\d+)?)", proc.stderr)
    return {
        "lufs": float(lufs_m[-1]) if lufs_m else -70.0,
        "rms_db": float(rms_m[-1]) if rms_m else -70.0,
        "true_peak_db": float(peak_m[-1]) if peak_m else -70.0,
        "dc_offset": max((abs(float(v)) for v in dc_m), default=0.0),
    }


def _measure_leading_silence_ms(path: Path) -> float:
    ffmpeg = _require_tool("ffmpeg")
    proc = _run_cmd([
        ffmpeg, "-hide_banner", "-i", str(path),
        "-af", "silencedetect=noise=-45dB:d=0.01",
        "-f", "null", "-",
    ])
    start_m = re.search(r"silence_start:\s*(-?\d+(?:\.\d+)?)", proc.stderr)
    end_m = re.search(r"silence_end:\s*(\d+(?:\.\d+)?)", proc.stderr)
    # 仅统计从 0 秒起算的开头死寂段
    if start_m and end_m and float(start_m.group(1)) <= 0.005:
        return float(end_m.group(1)) * 1000.0
    return 0.0


def _build_prep_chain(profile: AudioProfile, pitch_ratio: float) -> str:
    # 始终保留 20Hz 高通消除直流偏置与次声波
    hp_hz = max(20, profile.highpass_hz)
    filters = [
        f"highpass=f={hp_hz}",
        # 双向反转切除尾端静音，避免单向 silenceremove 误切中间停顿
        "silenceremove=start_periods=1:start_duration=0.01:start_threshold=-45dB,"
        "areverse,silenceremove=start_periods=1:start_duration=0.02:start_threshold=-50dB,areverse",
    ]
    if abs(pitch_ratio - 1.0) > 1e-4:
        rate = int(round(profile.sample_rate * pitch_ratio))
        filters.append(f"asetrate={rate},aresample={profile.sample_rate}")
    return ",".join(filters)


def _apply_seamless_loop(ffmpeg: str, src: Path, dst: Path, crossfade: float) -> None:
    dur = probe_audio(src)["duration"]
    if crossfade <= 0.0 or dur <= crossfade * 2.5:
        shutil.copy2(src, dst)
        return
    body_end = dur - crossfade
    # 将首段交叉淡入尾段并拼接至主体末端，构造零接缝循环体
    graph = (
        f"[0:a]asplit=3[head][body][tail];"
        f"[head]atrim=start=0:end={crossfade:.4f},asetpts=PTS-STARTPTS[h];"
        f"[body]atrim=start={crossfade:.4f}:end={body_end:.4f},asetpts=PTS-STARTPTS[b];"
        f"[tail]atrim=start={body_end:.4f}:end={dur:.4f},asetpts=PTS-STARTPTS[t];"
        f"[t][h]acrossfade=d={crossfade:.4f}:c1=tri:c2=tri[seam];"
        f"[b][seam]concat=n=2:v=0:a=1[out]"
    )
    _run_cmd([ffmpeg, "-y", "-i", str(src), "-filter_complex", graph, "-map", "[out]", str(dst)])


def _codec_args(ffmpeg: str, dst: Path, profile: AudioProfile) -> list[str]:
    ext = dst.suffix.lower()
    if ext == ".wav":
        return ["-c:a", "pcm_s16le"]
    if ext == ".mp3":
        return ["-c:a", "libmp3lame", "-q:a", "2"]
    if ext == ".ogg":
        if _has_encoder(ffmpeg, "libvorbis"):
            return ["-c:a", "libvorbis", "-q:a", "6" if profile.kind == "bgm" else "5"]
        # Homebrew 精简版 FFmpeg 未编入 libvorbis 时回退至内置 vorbis 编码器
        return ["-c:a", "vorbis", "-strict", "-2", "-b:a", "192k" if profile.kind == "bgm" else "160k"]
    raise RuntimeError(f"Unsupported output extension: {ext}")


def _encode_final(ffmpeg: str, src: Path, dst: Path, profile: AudioProfile, channels: int) -> None:
    dur = probe_audio(src)["duration"]
    if dur < 0.6:
        # 短促瞬态不足 EBU R128 400ms 门控窗口，改用 RMS 增益与真峰值限幅防止响度泵浦
        stats = _measure_loudness_and_dc(src)
        gain_db = max(-24.0, min(24.0, profile.target_lufs - stats["rms_db"]))
        max_safe_gain = profile.true_peak_db - stats["true_peak_db"]
        gain_db = min(gain_db, max_safe_gain)
        filters = [f"volume={gain_db:.2f}dB"]
    else:
        filters = [f"loudnorm=I={profile.target_lufs}:TP={profile.true_peak_db}:LRA=11:linear=true"]
    if profile.fade_in_ms > 0.0 and dur > 0.02:
        filters.append(f"afade=t=in:st=0:d={profile.fade_in_ms / 1000.0:.4f}")
    if profile.fade_out_ms > 0.0 and dur > 0.05:
        fade_out_s = min(profile.fade_out_ms / 1000.0, dur * 0.4)
        filters.append(f"afade=t=out:st={max(0.0, dur - fade_out_s):.4f}:d={fade_out_s:.4f}")
    dst.parent.mkdir(parents=True, exist_ok=True)
    cmd = [
        ffmpeg, "-y", "-i", str(src), "-af", ",".join(filters),
        "-ar", str(profile.sample_rate), "-ac", str(channels),
        *_codec_args(ffmpeg, dst, profile), str(dst),
    ]
    _run_cmd(cmd)


def master_audio(
    src: Path,
    dst: Path,
    profile: AudioProfile,
    *,
    crossfade: float,
    channels: int,
    variants: int,
) -> list[Path]:
    """执行完整母带流水线，按需生成音高微调变体。"""
    ffmpeg = _require_tool("ffmpeg")
    if not src.is_file():
        raise RuntimeError(f"Input file not found: {src}")
    ratios = [1.0] if variants <= 1 else [1.0 + (i - (variants - 1) / 2.0) * 0.035 for i in range(variants)]
    outputs: list[Path] = []
    with tempfile.TemporaryDirectory(prefix="curio_audio_master_") as tmp:
        tmp_dir = Path(tmp)
        for idx, ratio in enumerate(ratios, start=1):
            stem = re.sub(r"_\d{2}$", "", dst.stem)
            out_path = dst if len(ratios) == 1 else dst.with_name(f"{stem}_{idx:02d}{dst.suffix}")
            prep_wav, loop_wav = tmp_dir / f"prep_{idx}.wav", tmp_dir / f"loop_{idx}.wav"
            _run_cmd([
                ffmpeg, "-y", "-i", str(src), "-af", _build_prep_chain(profile, ratio),
                "-ar", str(profile.sample_rate), "-ac", str(channels), "-c:a", "pcm_s16le", str(prep_wav),
            ])
            _apply_seamless_loop(ffmpeg, prep_wav, loop_wav, crossfade)
            _encode_final(ffmpeg, loop_wav, out_path, profile, channels)
            outputs.append(out_path)
    return outputs


def audit_audio(path: Path, profile: AudioProfile, *, skip_naming: bool = False) -> dict[str, Any]:
    """执行五道量化门禁检查并返回结构化报告。"""
    if not path.is_file():
        raise RuntimeError(f"Audio file not found: {path}")
    meta = probe_audio(path)
    stats = _measure_loudness_and_dc(path)
    lead_ms = _measure_leading_silence_ms(path) if profile.kind in {"sfx", "ui"} else 0.0
    ext = path.suffix.lower()
    expected_codec = _EXT_CODECS.get(ext, "")
    use_rms = meta["duration"] < 0.6 and stats["lufs"] <= -69.0
    measured_level = stats["rms_db"] if use_rms else stats["lufs"]
    level_unit = "dBFS_RMS" if use_rms else "LUFS"
    gates: list[dict[str, Any]] = [
        {
            "gate": "G1_FORMAT",
            "ok": ext in profile.exts and meta["codec_name"] == expected_codec and meta["sample_rate"] in {44100, 48000},
            "detail": f"ext={ext} codec={meta['codec_name']} rate={meta['sample_rate']} ch={meta['channels']}",
        },
        {"gate": "G2_TRUE_PEAK", "ok": stats["true_peak_db"] <= -0.5, "detail": f"true_peak={stats['true_peak_db']:.2f} dBTP"},
        {
            "gate": "G3_LOUDNESS",
            "ok": abs(measured_level - profile.target_lufs) <= profile.lufs_tolerance,
            "detail": f"level={measured_level:.2f} {level_unit} target={profile.target_lufs:.1f}±{profile.lufs_tolerance:.1f}",
        },
        {
            "gate": "G4_DC_DURATION",
            "ok": stats["dc_offset"] < 0.01 and profile.min_duration <= meta["duration"] <= profile.max_duration,
            "detail": f"dc={stats['dc_offset']:.5f} duration={meta['duration']:.2f}s",
        },
        {
            "gate": "G5_TRANSIENT_NAMING",
            "ok": (skip_naming or bool(re.match(profile.prefix_regex, path.name))) and lead_ms <= 50.0,
            "detail": f"name={path.name} lead_silence={lead_ms:.1f}ms",
        },
    ]
    return {"path": str(path), "type": profile.kind, "passed": all(g["ok"] for g in gates), "gates": gates}


def main() -> int:
    parser = argparse.ArgumentParser(description="Game audio mastering and 5-gate audit CLI")
    sub = parser.add_subparsers(dest="cmd", required=True)
    p_master = sub.add_parser("master")
    p_master.add_argument("--in", dest="src", type=Path, required=True)
    p_master.add_argument("--out", dest="dst", type=Path, required=True)
    p_master.add_argument("--type", choices=sorted(PROFILES), required=True)
    p_master.add_argument("--loop-crossfade", type=float, default=None)
    p_master.add_argument("--stereo", action="store_true")
    p_master.add_argument("--variants", type=int, default=1)

    p_audit = sub.add_parser("audit")
    p_audit.add_argument("--path", type=Path, required=True)
    p_audit.add_argument("--type", choices=sorted(PROFILES), required=True)
    p_audit.add_argument("--skip-naming", action="store_true")
    p_audit.add_argument("--json", action="store_true", dest="as_json")

    args = parser.parse_args()
    profile = PROFILES[args.type]
    if args.cmd == "master":
        crossfade = profile.default_crossfade if args.loop_crossfade is None else args.loop_crossfade
        channels = 2 if args.stereo else profile.channels
        for out in master_audio(args.src, args.dst, profile, crossfade=crossfade, channels=channels, variants=max(1, args.variants)):
            print(f"MASTER_OK {out}")
        return 0

    report = audit_audio(args.path, profile, skip_naming=args.skip_naming)
    if args.as_json:
        print(json.dumps(report, ensure_ascii=False, indent=2))
    else:
        print(f"[Audio-Audit] Verdict={'PASS' if report['passed'] else 'FAIL'} Type={report['type']} File={report['path']}")
        for g in report["gates"]:
            print(f"  [{'PASS' if g['ok'] else 'FAIL'}] {g['gate']} -> {g['detail']}")
    return 0 if report["passed"] else 1


if __name__ == "__main__":
    sys.exit(main())
