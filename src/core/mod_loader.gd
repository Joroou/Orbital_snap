extends RefCounted
## Basic mod-override hook. Reads external mod folders on top of res://data/.
##
## Expected layout (V0.1 convention):
##   user://mods/<mod_name>/data/modules/core_modules.json
##   user://mods/<mod_name>/data/items/items.json
##   ... i.e. the same relative paths as res://data/.
## Each file found is deep-merged into the registry (same ids override, new ids
## are added). Mods are applied in alphabetical order of folder name.

const DEFAULT_MODS_ROOT := "user://mods"

var mods_root: String = DEFAULT_MODS_ROOT
## Names of mods that were applied by the last apply_mods() call.
var applied_mods: Array[String] = []


func _init(p_mods_root: String = DEFAULT_MODS_ROOT) -> void:
	mods_root = p_mods_root


## Lists mod folder names (sorted). Empty if the root does not exist.
func list_mods() -> Array[String]:
	var out: Array[String] = []
	var dir := DirAccess.open(mods_root)
	if dir == null:
		return out
	for d in dir.get_directories():
		out.append(d)
	out.sort()
	return out


## Merges every known data file found in every mod folder into the registry.
## 'registry' must provide DATA_FILES (Dictionary path_suffix -> kind) and
## merge_file(path: String, kind: String) -> bool.
func apply_mods(registry) -> int:
	applied_mods.clear()
	for mod_name in list_mods():
		var data_root := "%s/%s/data" % [mods_root, mod_name]
		var touched := false
		for rel_path in registry.DATA_FILES.keys():
			var full := "%s/%s" % [data_root, rel_path]
			if FileAccess.file_exists(full):
				if registry.merge_file(full, registry.DATA_FILES[rel_path]):
					touched = true
		if touched:
			applied_mods.append(mod_name)
	return applied_mods.size()
