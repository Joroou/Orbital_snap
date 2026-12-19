extends Node
## Mouse / keyboard input for V0.1 (world + inventory windows).
##
## WORLD (platform grid):
##   - press + hold + move  -> drag the object (release without moving = nothing changes)
##   - double click         -> open a container's / module's inventory window,
##                             or toggle the connection state of a wire
## INVENTORY WINDOWS:
##   - plain single-click drag (the object is picked up immediately)
## WHILE DRAGGING: Q rotate CCW, E rotate CW, F flip, RMB / Esc cancel.
## Drop highlight: green = free, red = blocked, orange = Item-on-Item recipe.
##
## The same drag works in every direction: window -> platform, platform ->
## window, inside one inventory and between two open windows.
## This node only converts input into calls on the data models; it draws
## nothing except the drag ghost.

const EventBus = preload("res://src/core/event_bus.gd")
const ItemInteraction = preload("res://src/inventory/item_interaction.gd")
const PlaceholderTextures = preload("res://src/grid/placeholder_textures.gd")
const EntryStatus = preload("res://src/ui/entry_status.gd")
const ConveyorSystem = preload("res://src/simulation/conveyor_system.gd")

const CELL := 32
const DRAG_THRESHOLD := 5.0
const C_OK := Color(0.2, 0.9, 0.3)
const C_BAD := Color(0.95, 0.2, 0.2)
const C_INTERACT := Color(1.0, 0.65, 0.1)
## Drop onto an object that has an inventory: stored inside without opening it.
const C_STORE := Color(0.25, 0.8, 1.0)

const REASON_TEXT := {
	"occupied": "Cells are occupied",
	"out_of_bounds": "Does not fit inside the grid",
	"denied_tag": "This inventory does not accept this object (containers cannot be nested)",
	"not_allowed_tag": "This inventory only accepts matching items (laser: ore only)",
	"self_nesting": "A container cannot be put into itself",
	"no_target": "No valid drop target here",
	"no_space": "No free space for the crafting result",
	"origin_blocked": "The tool could not return to its place",
	"target_full": "Not enough free space inside that object",
	"no_inventory": "That object has no inventory",
	"hull_occupied": "Hull plate can only be placed in open space",
	"too_far": "Too far from any platform",
	"last_cell": "Cannot remove the last hull plate",
	"has_module": "Remove the module before removing this plate",
	"has_wire": "Remove the wire before removing this plate",
	"splits_platform": "Removing this plate would split the platform",
	"hull_blocked": "Another platform occupies this space",

}

var registry = null
## Node whose Control children are the open inventory windows (later = on top).
var window_layer: Node = null
var hud = null

## Optional callback: Callable(platform) called after a hull plate is added or removed.
var on_hull_changed: Callable = Callable()

var _platforms: Array = []
var _ii = null
var _bus = null
var _held = null
var _src: Dictionary = {}
var _grab: Vector2i = Vector2i.ZERO
var _pending: Dictionary = {}
var _ghost: Control = null
var _hl_key: String = ""

## Hover tooltip (name + description). Hidden while dragging / pressing.
const TIP_DELAY := 0.3
var _tip: PanelContainer = null
var _tip_title: Label = null
var _tip_body: Label = null
var _tip_key: String = ""
var _tip_time: float = 0.0
var _tip_name: String = ""
var _tip_desc: String = ""


func setup(p_platform, p_renderer, p_registry, p_window_layer: Node, p_hud) -> void:
	_platforms.clear()
	if p_platform != null and p_renderer != null:
		add_platform(p_platform, p_renderer)
	registry = p_registry
	window_layer = p_window_layer
	hud = p_hud
	_ii = ItemInteraction.new(registry)
	_bus = EventBus.get_instance()
	var layer := CanvasLayer.new()
	layer.layer = 20
	add_child(layer)
	_ghost = Control.new()
	_ghost.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ghost.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_ghost.visible = false
	_ghost.draw.connect(_draw_ghost)
	layer.add_child(_ghost)
	_build_tooltip(layer)


func add_platform(p_platform, p_renderer) -> void:
	if p_platform == null or p_renderer == null:
		return
	_platforms.append({"platform": p_platform, "renderer": p_renderer})


func remove_platform(p_platform) -> void:
	for i in range(_platforms.size() - 1, -1, -1):
		if _platforms[i]["platform"] == p_platform:
			_platforms.remove_at(i)


func is_dragging() -> bool:
	return _held != null


func _find_world_target_at_mouse() -> Dictionary:
	for i in range(_platforms.size() - 1, -1, -1):
		var item: Dictionary = _platforms[i]
		var r = item["renderer"]
		var cell: Vector2i = r.global_to_cell(r.get_global_mouse_position())
		if r.in_platform(cell):
			return {"platform": item["platform"], "renderer": r, "cell": cell}
	return {}


# ---------------------------------------------------------------- input

func _input(event: InputEvent) -> void:
	if _platforms.is_empty():
		return
	if _held != null:
		_input_while_dragging(event)
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_on_press(event)
		else:
			_pending.clear()


func _input_while_dragging(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		var used := true
		match event.keycode:
			KEY_Q:
				_held.rotate_ccw()
			KEY_E:
				_held.rotate_cw()
			KEY_F:
				_held.flip()
			KEY_ESCAPE:
				_cancel_drag()
				get_viewport().set_input_as_handled()
				return
			_:
				used = false
		if used:
			_after_orientation_change()
			get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
			_finish_drag()
			get_viewport().set_input_as_handled()
		elif event.button_index == MOUSE_BUTTON_RIGHT and event.pressed:
			_cancel_drag()
			get_viewport().set_input_as_handled()


func _on_press(event: InputEventMouseButton) -> void:
	var mouse: Vector2 = get_viewport().get_mouse_position()

	# 1) inventory windows: ordinary single-click behaviour
	var win = _window_at(mouse)
	if win != null:
		var hit: Dictionary = win.hit_test(mouse)
		if hit.get("zone", "") != "grid":
			return  # title bar / close button: the window handles it itself
		window_layer.move_child(win, -1)
		get_viewport().set_input_as_handled()
		var entry = win.model.get_grid(hit["inv"]).get_entry_at(hit["cell"])
		if entry == null:
			return
		if event.double_click:
			if entry.has_inventory():
				_bus.inventory_open_requested.emit(entry)
			return
		_begin_drag(entry, win.model, hit["inv"], hit["cell"] - entry.origin, Vector2i(-1, -1))
		return

	# 2) HUD controls
	if get_viewport().gui_get_hovered_control() != null:
		return

	# 3) world grid
	var target := _find_world_target_at_mouse()
	if target.is_empty():
		return
	var p = target["platform"]
	var r = target["renderer"]
	var cell: Vector2i = target["cell"]
	get_viewport().set_input_as_handled()
	var wires = p.wire_layer
	var module = p.get_module_at(cell)
	var wire_wins: bool = wires.has_wire(cell) and (r.wire_view or module == null)
	if event.double_click:
		_pending.clear()
		if wire_wins:
			var state: bool = wires.toggle_connection(cell)
			_bus.wire_toggled.emit(cell, state)
			_status("Wire %s: %s" % [cell, "ON" if state else "OFF (link cut)"], Color(1, 0.9, 0.4))
		elif module != null and module.has_tag("pilot"):
			_bus.pilot_open_requested.emit(module)
		elif module != null and module.has_tag("docking_port"):
			_bus.docking_open_requested.emit(module)
		elif module != null and module.has_inventory():
			_bus.inventory_open_requested.emit(module)
		elif module != null and module.has_tag("conveyor_filter"):
			_bus.filter_open_requested.emit(module)
		return
	if wire_wins:
		_pending = {"type": "wire", "platform": p, "cell": cell, "press": mouse}
	elif module != null:
		_pending = {"type": "module", "platform": p, "entry": module, "cell": cell, "press": mouse}


func _window_at(pos: Vector2):
	if window_layer == null:
		return null
	var kids: Array = window_layer.get_children()
	for i in range(kids.size() - 1, -1, -1):
		var c = kids[i]
		if c is Control and c.visible and c.has_method("hit_test") and not c.hit_test(pos).is_empty():
			return c
	return null


# ---------------------------------------------------------------- drag lifecycle

func _process(delta: float) -> void:
	if _platforms.is_empty():
		return
	_update_tooltip(delta)
	if _held == null:
		if _pending.is_empty():
			return
		if not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
			_pending.clear()
			return
		var mouse: Vector2 = get_viewport().get_mouse_position()
		if mouse.distance_to(_pending["press"]) >= DRAG_THRESHOLD:
			var p: Dictionary = _pending
			_pending = {}
			_start_world_drag(p)
		return
	_update_drag()


func _start_world_drag(p: Dictionary) -> void:
	var plat = p["platform"]
	var cell: Vector2i = p["cell"]
	if p["type"] == "module":
		var e = p["entry"]
		if ConveyorSystem.is_conveyor(e) and not ConveyorSystem.is_empty(e):
			var item = ConveyorSystem.pop_last_item(e)
			if item != null:
				plat.main_grid.changed.emit()
				_begin_drag(item, null, "", Vector2i.ZERO, Vector2i(-1, -1), plat)
				_src["conveyor"] = e
			return
		if plat.main_grid.has_entry(e):
			_begin_drag(e, plat.world_inventory, "main", cell - e.origin, Vector2i(-1, -1), plat)
	else:
		var wires = plat.wire_layer
		if not wires.has_wire(cell):
			return
		var id: String = wires.get_wire_id(cell)
		var enabled: bool = wires.is_enabled(cell)
		var e = registry.create_entry(id)
		if e == null:
			return
		e.set_meta("wire_enabled", enabled)
		wires.remove(cell)
		_begin_drag(e, null, "", Vector2i.ZERO, cell, plat)


## wire_cell.x >= 0 means the entry is a wire taken from the wire layer.
func _begin_drag(entry, model, inv: String, grab: Vector2i, wire_cell: Vector2i, p_platform = null) -> void:
	_src = {
		"model": model, "inv": inv, "pos": entry.origin,
		"orient": entry.save_orientation(), "wire_cell": wire_cell,
		"platform": p_platform,
	}
	if model != null:
		model.remove(inv, entry)
	_held = entry
	_grab = grab
	_hl_key = ""
	_ghost.visible = true
	_ghost.queue_redraw()
	_update_drag()


func _after_orientation_change() -> void:
	_grab = Vector2i(int(_held.shape.width / 2), int(_held.shape.height / 2))
	_hl_key = ""
	_ghost.queue_redraw()
	_update_drag()


func _update_drag() -> void:
	var mouse: Vector2 = get_viewport().get_mouse_position()
	_ghost.position = mouse - (Vector2(_grab) + Vector2(0.5, 0.5)) * CELL
	var ev: Dictionary = _evaluate()
	var win = ev.get("win", null)
	var rend = ev.get("renderer", null)
	var key := "%s|%s|%s|%s|%s|%s|%s" % [ev["target"], ev.get("inv", ""), str(ev.get("pos", "")), ev["state"],
			str(win.get_instance_id()) if win != null else "-",
			str(rend.get_instance_id()) if rend != null else "-",
			"/".join(_held.shape.to_rows())]
	if key == _hl_key:
		return
	_hl_key = key
	_clear_highlights()
	if ev["target"] == "none":
		return
	var color: Color = C_OK
	match ev["state"]:
		"bad":
			color = C_BAD
		"interact":
			color = C_INTERACT
		"store":
			color = C_STORE
	if win != null:
		win.set_highlight(ev["inv"], ev["cells"], color)
	elif rend != null:
		rend.set_highlight(ev["cells"], color)


func _clear_highlights() -> void:
	for item in _platforms:
		item["renderer"].clear_highlight()
	if window_layer == null:
		return
	for c in window_layer.get_children():
		if c.has_method("clear_highlight"):
			c.clear_highlight()


## Where would the held entry land if released now?
## Returns {target: none|wire|grid, state: ok|bad|interact, reason, cells, ...}
## Where would the held entry land if released now?
## Returns {target: none|wire|hull|hull_remove|grid, state: ok|bad|interact|store, reason, cells, ...}
func _evaluate() -> Dictionary:
	var none := {"target": "none", "state": "bad", "reason": "no_target", "cells": []}
	var mouse: Vector2 = get_viewport().get_mouse_position()
	var win = _window_at(mouse)
	if win != null:
		var hit: Dictionary = win.hit_test(mouse)
		if hit.get("zone", "") != "grid":
			return none
		return _evaluate_grid(win.model, hit["inv"], hit["cell"] - _grab, win, hit["cell"])
	if get_viewport().gui_get_hovered_control() != null:
		return none

	# Hull plate: snaps to open space adjacent to the nearest platform
	if _held.layer == "hull":
		var attach := _find_hull_attach_target()
		if not attach.is_empty():
			var ok: bool = not bool(attach["blocked"])
			return {
				"target": "hull",
				"platform": attach["platform"],
				"renderer": attach["renderer"],
				"state": "ok" if ok else "bad",
				"pos": attach["cell"],
				"cells": [attach["cell"]],
				"reason": "" if ok else "hull_blocked",
			}
		var over := _find_world_target_at_mouse()
		if not over.is_empty():
			return {
				"target": "hull",
				"platform": over["platform"],
				"renderer": over["renderer"],
				"state": "bad",
				"pos": over["cell"],
				"cells": [over["cell"]],
				"reason": "hull_occupied",
			}
		return {"target": "none", "state": "bad", "reason": "too_far", "cells": []}

	var target := _find_world_target_at_mouse()
	if target.is_empty():
		return none
	var p = target["platform"]
	var r = target["renderer"]
	var cell: Vector2i = target["cell"]
	if _held.layer == "wire":
		var ok: bool = p.wire_layer.can_place(cell)
		return {"target": "wire", "platform": p, "renderer": r, "state": "ok" if ok else "bad",
				"pos": cell, "cells": [cell],
				"reason": "" if ok else ("occupied" if r.in_platform(cell) else "out_of_bounds")}

	var res := _evaluate_grid(p.world_inventory, "main", cell - _grab, null, cell)
	res["renderer"] = r

	# Crowbar over a hull cell (when not triggering an Item-on-Item recipe like trash_pile)
	if _held.def_id == "crowbar" and res["state"] != "interact":
		var block: String = p.get_hull_remove_block_reason(cell)
		if block == "":
			return {
				"target": "hull_remove",
				"platform": p,
				"renderer": r,
				"state": "interact",
				"pos": cell,
				"cells": [cell],
				"reason": "",
			}
		else:
			return {
				"target": "hull_remove",
				"platform": p,
				"renderer": r,
				"state": "bad",
				"pos": cell,
				"cells": [cell],
				"reason": block,
			}
	return res


func _evaluate_grid(model, inv: String, pos: Vector2i, win, cursor_cell: Vector2i = Vector2i(-1, -1)) -> Dictionary:
	var res := {"target": "grid", "model": model, "inv": inv, "pos": pos, "win": win,
			"cursor": cursor_cell, "cells": _held.get_cells_at(pos), "state": "bad", "reason": ""}
	var reason: String = model.get_reject_reason(inv, _held, pos)
	if reason == "":
		res["state"] = "ok"
		return res
	if reason != "occupied" and reason != "out_of_bounds":
		res["reason"] = reason
		return res
	# Cursor priority: the object directly under the cursor is checked first, so
	# a tool partly overlapping unrelated neighbours still hits its real target.
	var tgt = _ii.find_target(model, inv, _held, pos, cursor_cell)
	if tgt != null:
		# Item-on-Item: highlight the whole TARGET object, not the tool footprint
		res["state"] = "interact"
		res["cells"] = tgt.get_cells_at(tgt.origin)
		return res
	if reason == "occupied":
		# Drop onto an object owning an inventory: store inside it (no need to
		# open it). Highlight the whole holder: cyan = fits, red = refused.
		var holder = model.find_storage_target(inv, _held, pos)
		if holder != null:
			var slot: Dictionary = holder.inventory.find_store_slot(_held)
			res["holder"] = holder
			res["cells"] = holder.get_cells_at(holder.origin)
			if slot["ok"]:
				res["state"] = "store"
			else:
				res["reason"] = String(slot["reason"])
			return res
	res["reason"] = reason
	return res


func _finish_drag() -> void:
	var ev: Dictionary = _evaluate()
	var entry = _held
	var reason: String = String(ev.get("reason", ""))
	if ev["state"] == "ok":
		if ev["target"] == "hull":
			var c: Vector2i = ev["pos"]
			var p = ev["platform"]
			if p.add_hull_cell(c):
				if on_hull_changed.is_valid():
					on_hull_changed.call(p)
				_bus.entry_placed.emit(entry, "hull")
				_status("Hull plate added at %s" % str(c), C_OK)
				_clear_drag()
				return
			reason = "hull_occupied"
		elif ev["target"] == "wire":
			var c: Vector2i = ev["pos"]
			var p = ev["platform"]
			if p.wire_layer.place(c, entry.def_id):
				p.wire_layer.set_enabled(c, bool(entry.get_meta("wire_enabled", true)))
				_bus.entry_placed.emit(entry, "wire")
				_clear_drag()
				return
		elif ev["target"] == "grid" and ev["model"].place(ev["inv"], entry, ev["pos"]):
			_bus.entry_placed.emit(entry, ev["inv"])
			_clear_drag()
			return
		reason = "occupied"
	elif ev["state"] == "store":
		var holder = ev["holder"]
		var sr: Dictionary = holder.inventory.store(entry)
		if sr["ok"]:
			_bus.entry_placed.emit(entry, String(sr["inv"]))
			_status("%s -> stored inside %s" % [entry.display_name, holder.display_name], C_STORE)
			_clear_drag()
			return
		reason = String(sr["reason"])
	elif ev["state"] == "interact":
		if ev["target"] == "hull_remove":
			var c: Vector2i = ev["pos"]
			var p = ev["platform"]
			if p.remove_hull_cell(c):
				_store_removed_plate(p, c)
				if on_hull_changed.is_valid():
					on_hull_changed.call(p)
				_status("Removed hull plate at %s" % str(c), C_INTERACT)
				_return_to_origin()
				_clear_drag()
				return
			reason = p.get_hull_remove_block_reason(c)
		else:
			var r: Dictionary = {"ok": false, "reason": "origin_blocked"}
			if _src["model"] != null:
				r = _ii.resolve(ev["model"], ev["inv"], entry, ev["pos"],
						_src["model"], _src["inv"], _src["pos"], _src["orient"], ev.get("cursor", Vector2i(-1, -1)))
			if r["ok"]:
				_bus.interaction_resolved.emit(entry, r["target"], r["results"])
				var names: Array = []
				for x in r["results"]:
					names.append(x.display_name)
				_status("%s + %s -> %s" % [entry.display_name, r["target"].display_name, ", ".join(names)], C_INTERACT)
				_clear_drag()
				return
			reason = String(r["reason"])
	_bus.placement_rejected.emit(entry, reason)
	_status(String(REASON_TEXT.get(reason, "Cannot drop here (%s)" % reason)), C_BAD)
	_return_to_origin()
	_clear_drag()
	

func _cancel_drag() -> void:
	_return_to_origin()
	_clear_drag()


func _return_to_origin() -> void:
	var e = _held
	var belt = _src.get("conveyor", null)
	if belt != null:
		ConveyorSystem.push_back_item(belt, e)
		var p = _src.get("platform", null)
		if p != null:
			p.main_grid.changed.emit()
		return
	if _src["wire_cell"].x >= 0:
		var wc: Vector2i = _src["wire_cell"]
		var p = _src["platform"]
		if p != null and p.wire_layer.place(wc, e.def_id):
			p.wire_layer.set_enabled(wc, bool(e.get_meta("wire_enabled", true)))
		return
	e.restore_orientation(_src["orient"])
	var model = _src["model"]
	if not model.place(_src["inv"], e, _src["pos"]):
		if not model.auto_place(_src["inv"], e):
			push_warning("world_input: could not return '%s' to its origin" % e.def_id)


func _clear_drag() -> void:
	_held = null
	_src = {}
	_hl_key = ""
	_ghost.visible = false
	_clear_highlights()


func _draw_ghost() -> void:
	if _held == null:
		return
	var rect := Rect2(Vector2.ZERO, Vector2(_held.shape.width, _held.shape.height) * CELL)
	_ghost.draw_texture_rect(PlaceholderTextures.get_entry_texture(_held), rect, false, Color(1, 1, 1, 0.8))
	if _held.layer != "wire":
		PlaceholderTextures.draw_label(_ghost, _held, rect)


func _status(text: String, color: Color) -> void:
	if hud != null:
		hud.show_status(text, color)


# ---------------------------------------------------------------- tooltip

func _build_tooltip(layer: CanvasLayer) -> void:
	_tip = PanelContainer.new()
	_tip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tip.visible = false
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.07, 0.09, 0.13, 0.96)
	sb.border_color = Color(0.55, 0.62, 0.80)
	sb.set_border_width_all(1)
	sb.content_margin_left = 8
	sb.content_margin_right = 8
	sb.content_margin_top = 5
	sb.content_margin_bottom = 6
	_tip.add_theme_stylebox_override("panel", sb)
	var box := VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tip.add_child(box)
	_tip_title = Label.new()
	_tip_title.add_theme_font_size_override("font_size", 14)
	_tip_title.add_theme_color_override("font_color", Color(1.0, 0.92, 0.6))
	box.add_child(_tip_title)
	_tip_body = Label.new()
	_tip_body.add_theme_font_size_override("font_size", 12)
	_tip_body.add_theme_color_override("font_color", Color(0.85, 0.88, 0.95))
	_tip_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_tip_body.custom_minimum_size = Vector2(200, 0)
	box.add_child(_tip_body)
	layer.add_child(_tip)


func _update_tooltip(delta: float) -> void:
	if _held != null or Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		_hide_tip()
		return
	var info: Dictionary = _hover_info()
	if info.is_empty():
		_hide_tip()
		return
	# Text is refreshed every frame: status lines (energy, mining progress) are live.
	_tip_name = String(info["name"])
	_tip_desc = String(info["desc"])
	if String(info["key"]) != _tip_key:
		_tip_key = String(info["key"])
		_tip_time = 0.0
		_tip.visible = false
		return
	_tip_time += delta
	if _tip_time < TIP_DELAY:
		return
	if not _tip.visible or _tip_body.text != _tip_desc or _tip_title.text != _tip_name:
		_tip_title.text = _tip_name
		_tip_body.text = _tip_desc
		_tip_body.visible = _tip_desc != ""
		_tip.reset_size()
		_tip.visible = true
	var mouse: Vector2 = get_viewport().get_mouse_position()
	var vr: Vector2 = get_viewport().get_visible_rect().size
	var p: Vector2 = mouse + Vector2(16, 18)
	if p.x + _tip.size.x > vr.x:
		p.x = mouse.x - _tip.size.x - 8.0
	if p.y + _tip.size.y > vr.y:
		p.y = mouse.y - _tip.size.y - 8.0
	_tip.position = p.max(Vector2.ZERO)


func _hide_tip() -> void:
	_tip_key = ""
	_tip_time = 0.0
	if _tip != null and _tip.visible:
		_tip.visible = false


## What is under the cursor: {key, name, desc} or {} (nothing / UI / frame).
func _hover_info() -> Dictionary:
	var mouse: Vector2 = get_viewport().get_mouse_position()
	var win = _window_at(mouse)
	if win != null:
		var hit: Dictionary = win.hit_test(mouse)
		if hit.get("zone", "") != "grid":
			return {}
		return _entry_info(win.model.get_grid(hit["inv"]).get_entry_at(hit["cell"]), false)
	if get_viewport().gui_get_hovered_control() != null:
		return {}
	var target := _find_world_target_at_mouse()
	if target.is_empty():
		return {}
	var p = target["platform"]
	var r = target["renderer"]
	var cell: Vector2i = target["cell"]
	var wires = p.wire_layer
	var module = p.get_module_at(cell)
	if wires.has_wire(cell) and (r.wire_view or module == null):
		var def: Dictionary = registry.get_def(wires.get_wire_id(cell))
		var state: String = "Connection: ON" if wires.is_enabled(cell) else "Connection: OFF (cut)"
		var d: String = String(def.get("description", ""))
		return {"key": "wire:%s:%s:%s" % [p.get_instance_id(), cell, wires.is_enabled(cell)],
				"name": String(def.get("display_name", "Wire")),
				"desc": (d + "\n" if d != "" else "") + state}
	return _entry_info(module, true)


## Name + description, plus live status lines (battery energy; on the platform
## also module status and laser mining state) from EntryStatus.
func _entry_info(e, on_platform: bool = false) -> Dictionary:
	if e == null:
		return {}
	var desc: String = String(e.description)
	for line in EntryStatus.get_lines(e, on_platform):
		desc += ("\n" if desc != "" else "") + line
	return {"key": "entry:%d" % e.uid, "name": String(e.display_name), "desc": desc}


func _cell_overlaps_other_platform(owner_plat, owner_rend, cell: Vector2i) -> bool:
	var cell_world: Vector2 = owner_rend.to_global(owner_rend.cell_to_local(cell) + Vector2(CELL, CELL) * 0.5)
	for item in _platforms:
		var other_plat = item["platform"]
		if other_plat == owner_plat:
			continue
		var other_rend = item["renderer"]
		var other_cell: Vector2i = other_rend.global_to_cell(cell_world)
		if other_plat.is_hull_cell(other_cell):
			return true
	return false


func _find_hull_attach_target() -> Dictionary:
	var best_dist: float = INF
	var best := {}
	for i in range(_platforms.size() - 1, -1, -1):
		var item: Dictionary = _platforms[i]
		var p = item["platform"]
		var r = item["renderer"]
		var mouse_world: Vector2 = r.get_global_mouse_position()
		var cell: Vector2i = r.global_to_cell(mouse_world)
		if not p.can_add_hull_cell(cell):
			continue
		var cell_center_local: Vector2 = r.cell_to_local(cell) + Vector2(CELL, CELL) * 0.5
		var dist: float = r.to_global(cell_center_local).distance_to(mouse_world)
		if dist < best_dist:
			best_dist = dist
			var blocked: bool = _cell_overlaps_other_platform(p, r, cell)
			best = {"platform": p, "renderer": r, "cell": cell, "blocked": blocked}
	return best


func _store_removed_plate(plat, near_cell: Vector2i) -> bool:
	var plate = registry.create_entry("hull_plate")
	if plate == null:
		return false
	# 1. Try existing plate_box on this platform, then across docked cluster
	var search_plats: Array = [plat]
	if plat.has_method("get_docked_cluster"):
		for cp in plat.get_docked_cluster():
			if cp != plat:
				search_plats.append(cp)
	for sp in search_plats:
		for e in sp.main_grid.get_entries():
			if e.has_tag("plate_box") and e.has_inventory():
				var sr: Dictionary = e.inventory.store(plate)
				if sr.get("ok", false):
					return true
	# 2. Otherwise create a new plate_box containing the plate on a free cell
	var box = registry.create_entry("plate_box")
	if box == null:
		return false
	box.inventory.auto_place("main", plate)
	var pos: Vector2i = plat.main_grid.find_nearest_free_position(box, near_cell)
	if pos.x < 0 or not plat.main_grid.place(box, pos):
		return false
	return true
