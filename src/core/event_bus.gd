extends RefCounted
## Global signal hub. Decouples input/UI/renderers from each other.
## Not an autoload (project.godot stays untouched); use EventBus.get_instance()
## or inject one instance. It can be registered as an autoload later without
## changing any caller, because all signals live on the instance.

## A module/container was double-clicked in the world: open its inventory window.
signal inventory_open_requested(entry)
## A pilot module was double-clicked: open its pilot menu.
signal pilot_open_requested(entry)
## A docking port was double-clicked: open its docking menu (V0.5).
signal docking_open_requested(entry)
## A wire was double-clicked: its connection state toggled.
signal wire_toggled(cell: Vector2i, enabled: bool)
## An entry was placed in some grid (world or inventory).
signal entry_placed(entry, grid_name: String)
## A drop was refused (collision, filter, out of bounds). Reason is a short code.
signal placement_rejected(entry, reason: String)
## Item-on-item recipe executed.
signal interaction_resolved(tool_entry, target_entry, results: Array)
## A conveyor filter was double-clicked: open its filter menu (V0.6).
signal filter_open_requested(entry)


static var _instance: RefCounted = null


static func get_instance():
	if _instance == null:
		_instance = new()
	return _instance


## Test helper: drop the shared instance so tests do not leak connections.
static func reset_instance() -> void:
	_instance = null
