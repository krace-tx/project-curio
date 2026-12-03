@tool
class_name SteamPeInspector
extends RefCounted

## 原生二进制解析器，读取 Windows PE 节表幂等检测 Steam DRM .bind 段

const MZ_MAGIC: int = 0x5A4D
const PE_MAGIC: int = 0x00004550
const PE_POINTER_OFFSET: int = 0x3C
const COFF_HEADER_SIZE: int = 24
const SECTION_HEADER_SIZE: int = 40


static func has_bind_section(exe_path: String) -> bool:
	if not FileAccess.file_exists(exe_path):
		return false
	var f := FileAccess.open(exe_path, FileAccess.READ)
	if f == null:
		return false
	f.big_endian = false
	var length: int = f.get_length()
	if length < 128 or f.get_16() != MZ_MAGIC:
		f.close()
		return false

	f.seek(PE_POINTER_OFFSET)
	var pe_offset: int = f.get_32()
	if pe_offset <= 0 or pe_offset + COFF_HEADER_SIZE > length:
		f.close()
		return false

	f.seek(pe_offset)
	if f.get_32() != PE_MAGIC:
		f.close()
		return false

	var _machine: int = f.get_16()
	var num_sections: int = f.get_16()
	f.seek(pe_offset + 20)
	var opt_header_size: int = f.get_16()
	var section_table_offset: int = pe_offset + COFF_HEADER_SIZE + opt_header_size

	var found_bind: bool = false
	for i: int in range(num_sections):
		var sec_pos: int = section_table_offset + i * SECTION_HEADER_SIZE
		if sec_pos + 8 > length:
			break
		f.seek(sec_pos)
		var name_bytes: PackedByteArray = f.get_buffer(8)
		var end_idx: int = name_bytes.find(0)
		if end_idx >= 0:
			name_bytes = name_bytes.slice(0, end_idx)
		if name_bytes.get_string_from_ascii() == ".bind":
			found_bind = true
			break

	f.close()
	return found_bind


static func archive_unwrapped_exe(exe_path: String, symbols_dir: String) -> String:
	if not FileAccess.file_exists(exe_path):
		return ""
	DirAccess.make_dir_recursive_absolute(symbols_dir)
	var backup_path: String = symbols_dir.path_join(exe_path.get_file() + ".unwrapped")
	if DirAccess.copy_absolute(exe_path, backup_path) != OK:
		return ""
	return backup_path
