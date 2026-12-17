extends RefCounted
## Pure text helper: builds the live status lines shown in the hover tooltip
## (battery charge, module status, laser mining state, docking port status).
## It only READS the data models and simulation helpers; no Node/UI dependencies.

const PowerNetwork = preload("res://src/simulation/power_network.gd")
const MiningSystem = preload("res://src/simulation/mining_system.gd")

const STATUS_READY := "Ready"
const STATUS_NO_POWER := "No Power"


## "fuel_tank" -> "Missing Adjacent Fuel Tank"
static func missing_text(tag: String) -> String:
	return "Missing Adjacent %s" % tag.replace("_", " ").capitalize()


## Module status: Ready / No Power / Missing Adjacent <Tag>. "" when the module
## has no power or adjacency requirements.
static func get_module_status(entry) -> String:
	var missing: Array = entry.state.get("missing_adjacent", [])
	if not missing.is_empty():
		return missing_text(String(missing[0]))
	if PowerNetwork.get_consumption(entry) > 0.0:
		return STATUS_READY if bool(entry.state.get("powered", false)) else STATUS_NO_POWER
	if entry.def.has("requires_adjacent"):
		return STATUS_READY
	return ""


## Laser line: "Mining: 12.4s / 30s", "Paused (reset in 3.2s)", "No Asteroid in Range",
## "Output Full / Waiting", "No Power" or "Idle".
static func get_mining_text(entry) -> String:
	match MiningSystem.get_status(entry):
		MiningSystem.STATUS_MINING:
			return "Mining: %.1fs / %.0fs" % [MiningSystem.get_progress(entry), MiningSystem.get_duration(entry)]
		MiningSystem.STATUS_PAUSED:
			var left := maxf(MiningSystem.LOST_TARGET_TIMEOUT - MiningSystem.get_lost_timer(entry), 0.0)
			return "Paused: %.1fs / %.0fs (reset in %.1fs)" % [MiningSystem.get_progress(entry), MiningSystem.get_duration(entry), left]
		MiningSystem.STATUS_NO_TARGET:
			return "No Asteroid in Range"
		MiningSystem.STATUS_OUTPUT_FULL:
			return "Output Full / Waiting"
		MiningSystem.STATUS_NO_POWER:
			return STATUS_NO_POWER
	return "Idle"


## Docking port lines: edge validity, auto-dock state, phase and cooldown.
static func get_docking_lines(entry) -> Array[String]:
	var out: Array[String] = []
	var auto_on: bool = bool(entry.state.get("auto_dock", true))
	out.append("Auto-dock: %s" % ("ON" if auto_on else "OFF"))
	var st := String(entry.state.get("docking_status", "idle"))
	match st:
		"docked":
			out.append("Dock: Docked")
		"approaching":
			out.append("Dock: Aligning...")
		"cooldown":
			var cd: float = maxf(float(entry.state.get("docking_cooldown", 0.0)), 0.0)
			out.append("Dock: Cooldown (%.1fs)" % cd)
		"not_on_edge":
			out.append("Dock: Face must point to open space")
		"blocked":
			out.append("Dock: Path blocked")
		_:
			out.append("Dock: Ready")
	return out


## Extra tooltip lines for an entry. 'on_platform' tells whether the entry sits
## on the platform main layer (only then the simulation updates its status).
static func get_lines(entry, on_platform: bool) -> Array[String]:
	var out: Array[String] = []
	if entry == null:
		return out
	if PowerNetwork.is_battery(entry):
		out.append("Energy: %.1f / %.1f" % [PowerNetwork.get_energy(entry), PowerNetwork.get_capacity(entry)])
	if not on_platform:
		return out
	var status := get_module_status(entry)
	if status != "":
		out.append("Status: " + status)
	if MiningSystem.is_miner(entry):
		out.append(get_mining_text(entry))
	if entry.has_tag("docking_port"):
		out.append_array(get_docking_lines(entry))
	return out
