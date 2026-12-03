#!/usr/bin/env python3
"""本地分包切片发布与 HTTP Range 206 热更新测试服务器。"""

from __future__ import annotations

import argparse
import http.server
import json
import os
import re
import socketserver
import subprocess
import sys
from pathlib import Path


RANGE_RE = re.compile(r"^bytes=(\d*)-(\d*)$")


def resolve_project_root(raw: str | None) -> Path:
	if raw:
		return Path(raw).resolve()
	return Path(__file__).resolve().parents[4]


def resolve_cli_binary(project_root: Path) -> Path:
	suffix = ".exe" if os.name == "nt" else ""
	primary = project_root / "build" / "shield-cli" / f"shield-cli{suffix}"
	if primary.exists():
		return primary
	release_bin = project_root / "build" / "shield-cli" / "Release" / f"shield-cli{suffix}"
	if release_bin.exists():
		return release_bin
	raise FileNotFoundError(f"shield-cli binary missing: {primary}")


def run_slice_and_verify(args: argparse.Namespace, project_root: Path, out_dir: Path) -> dict:
	cli_bin = resolve_cli_binary(project_root)
	key_path = (project_root / args.key).resolve() if not Path(args.key).is_absolute() else Path(args.key)
	policy_path = (project_root / args.policy).resolve() if not Path(args.policy).is_absolute() else Path(args.policy)
	gen_dir = project_root / "addons" / "shield_exporter" / "native" / "godot-module" / "shield" / "generated"
	lexicons_dir = project_root / "addons" / "shield_exporter" / "native" / "profiles" / "poison_lexicons"
	ignore_file = project_root / ".exportignore"
	map_out = project_root / "build" / "shield.map"

	slice_cmd = [
		str(cli_bin),
		"slice",
		"--key", str(key_path),
		"--in", str(project_root),
		"--out-dir", str(out_dir),
		"--gen-dir", str(gen_dir),
		"--policy", str(policy_path),
		"--lexicons", str(lexicons_dir),
		"--map-out", str(map_out),
		"--platform", args.platform,
		"--release-seq", str(max(1, args.release_seq)),
	]
	if ignore_file.exists():
		slice_cmd.extend(["--ignore-file", str(ignore_file)])
	if args.build_id:
		slice_cmd.extend(["--build-id", args.build_id])
	if args.only_modules:
		slice_cmd.extend(["--only-modules", args.only_modules])
	if args.no_base:
		slice_cmd.append("--no-base")
	if args.no_obfuscate:
		slice_cmd.append("--no-obfuscate")

	res = subprocess.run(slice_cmd, cwd=str(project_root), text=True, capture_output=True)
	if res.returncode != 0:
		sys.stderr.write(res.stdout + res.stderr)
		raise RuntimeError(f"shield-cli slice failed with code {res.returncode}")
	print(res.stdout.strip())

	verify_cmd = [
		str(cli_bin),
		"verify-manifest",
		"--key", str(key_path),
		"--in", str(out_dir / "manifest.json"),
		"--sig", str(out_dir / "manifest.sig"),
		"--packs-dir", str(out_dir / "packs"),
	]
	vres = subprocess.run(verify_cmd, cwd=str(project_root), text=True, capture_output=True)
	if vres.returncode != 0:
		sys.stderr.write(vres.stdout + vres.stderr)
		raise RuntimeError(f"shield-cli verify-manifest failed with code {vres.returncode}")
	print(vres.stdout.strip())

	return json.loads((out_dir / "manifest.json").read_text(encoding="utf-8"))


class RangeRequestHandler(http.server.SimpleHTTPRequestHandler):
	"""支持 HTTP Range 206 断点续传的极简静态文件处理器。"""

	def send_head(self):
		path = self.translate_path(self.path)
		if os.path.isdir(path) or not os.path.exists(path):
			return super().send_head()

		file_size = os.path.getsize(path)
		range_header = self.headers.get("Range")
		if not range_header:
			return super().send_head()

		match = RANGE_RE.match(range_header.strip())
		if not match:
			self.send_error(416, "Invalid Range")
			return None

		start_s, end_s = match.groups()
		start = int(start_s) if start_s else 0
		end = int(end_s) if end_s else file_size - 1
		if start >= file_size or end < start:
			self.send_response(416)
			self.send_header("Content-Range", f"bytes */{file_size}")
			self.end_headers()
			return None

		end = min(end, file_size - 1)
		length = end - start + 1
		f = open(path, "rb")
		f.seek(start)
		self.send_response(206)
		self.send_header("Content-Type", self.guess_type(path))
		self.send_header("Accept-Ranges", "bytes")
		self.send_header("Content-Range", f"bytes {start}-{end}/{file_size}")
		self.send_header("Content-Length", str(length))
		self.end_headers()
		self._range_remaining = length
		return f

	def copyfile(self, source, outputfile):
		remaining = getattr(self, "_range_remaining", None)
		if remaining is None:
			return super().copyfile(source, outputfile)
		self._range_remaining = None
		while remaining > 0:
			chunk = source.read(min(65536, remaining))
			if not chunk:
				break
			outputfile.write(chunk)
			remaining -= len(chunk)


class ReusableTCPServer(socketserver.ThreadingMixIn, socketserver.TCPServer):
	allow_reuse_address = True
	daemon_threads = True


def main() -> int:
	parser = argparse.ArgumentParser(description="Build sliced release and serve HTTP Range 206 patch directory")
	parser.add_argument("--project", default="", help="Project root path")
	parser.add_argument("--key", default="build/master.skey", help="Master key path")
	parser.add_argument("--policy", default="addons/shield_exporter/native/profiles/default_policy.toml", help="Policy path")
	parser.add_argument("--out-dir", default="build/patch_release", help="Slice output directory")
	parser.add_argument("--platform", default="macos", help="Target platform tag")
	parser.add_argument("--release-seq", type=int, default=1, help="Monotonic release sequence")
	parser.add_argument("--build-id", default="", help="Optional build_id override")
	parser.add_argument("--only-modules", default="", help="Comma-separated pack IDs to emit")
	parser.add_argument("--no-base", action="store_true", help="Skip base.spck generation")
	parser.add_argument("--no-obfuscate", action="store_true", help="Skip code obfuscation passes")
	parser.add_argument("--serve-only", action="store_true", help="Serve existing out-dir without slicing")
	parser.add_argument("--no-serve", action="store_true", help="Build slices and exit without starting server")
	parser.add_argument("--host", default="127.0.0.1", help="HTTP bind host")
	parser.add_argument("--port", type=int, default=8765, help="HTTP bind port")
	args = parser.parse_args()

	project_root = resolve_project_root(args.project or None)
	out_dir = (project_root / args.out_dir).resolve() if not Path(args.out_dir).is_absolute() else Path(args.out_dir)

	if args.serve_only:
		manifest_path = out_dir / "manifest.json"
		if not manifest_path.exists():
			raise FileNotFoundError(f"manifest.json missing in {out_dir}")
		manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
	else:
		manifest = run_slice_and_verify(args, project_root, out_dir)

	base_url = f"http://{args.host}:{args.port}"
	print(f"READY url={base_url} build_id={manifest.get('build_id', '')} seq={manifest.get('release_seq', 0)} packs={len(manifest.get('packs', []))}")
	if args.no_serve:
		return 0

	handler = lambda *h_args, **h_kwargs: RangeRequestHandler(*h_args, directory=str(out_dir), **h_kwargs)
	with ReusableTCPServer((args.host, args.port), handler) as httpd:
		print(f"Serving {out_dir} on {base_url} with HTTP Range 206")
		try:
			httpd.serve_forever()
		except KeyboardInterrupt:
			pass
	return 0


if __name__ == "__main__":
	raise SystemExit(main())
