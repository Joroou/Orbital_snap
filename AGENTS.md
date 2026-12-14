# ORBITAL SNAP — AGENT CONTEXT (V0.3 IN PROGRESS)

## 1. Project & Current Stage
- **Engine / Language:** Godot 4 / GDScript (`res://`). Target OS: PC (Windows).
- **Completed:**
  - **V0.1:** 2-layer grid (`GridModel` 5x9 starting platform + `WireLayer` with wire view & double-click toggle), Tetris `InventoryModel` (no personal player inventory, anti-nesting, type filters, moving filled containers), `WorldInput` (drag-and-drop vs double-click, Q/E rotate, F flip), `CameraRig` (WASD + wheel zoom), `ItemInteraction` (overlap recipes), 44 GUT unit tests (136 checks).
  - **V0.2:** `SimTicker` (FPS-independent fixed tick), `wire_box` (1x1 ext / 7x7 int), `PowerNetwork` (wire pathfinding, `E / N` load sharing across batteries), adjacency rules (`fuel_tank <-> engine`), test mining cycle (30s auto-output to adjacent container), cursor priority fix on item overlap.
- **Active Stage — V0.3 (Piloting & Autopilot), planned file names:**
  1. **Pilot module (`pilot_t1`, renamed from `autopilot_t1`):** Without it the shuttle cannot be controlled. Its menu contains: enable/disable autopilot, take manual control (only one of these is active at a time), record Point 1 / Point 2 (current position + nose angle), launch. Needs no power.
  2. **Manual flight (`src/space/flight_model.gd` pure logic, `src/space/shuttle_flight.gd` RigidBody2D):** `A/D` rotate constantly while held; `W` thrust forward, `S` thrust back. Forward = away from the side with the centroid of engines (`thruster_t1`). If the centroid is at the hull center, piloting and autopilot are blocked with a warning. Thrust scales with engine count, speed is capped, small friction when no thrust is applied. Fuel is not consumed; only adjacency is checked.
  3. **Autopilot (`src/space/autopilot_model.gd` pure logic):** Points store the current position and nose angle. After launch the ship flies to the nearer point, then the farther one, and keeps cycling until switched off (no docking in V0.3; the dock-wait phase is reserved for V0.5).
  4. **Camera:** While piloting, the camera is bound to the active shuttle and rotates with it; WASD does not move the camera. Otherwise WASD moves the camera freely around the focused platform. Two shuttles exist: a test copy of the starter shuttle placed to the side; HUD button switches focus.
  5. **Input & background:** Drag is blocked while the shuttle is moving. The space background is black with a dark blue grid in world coordinates, so motion and rotation are visible.
  6. **Ticker:** `SimTicker` stays for energy, mining and production. Flight runs in `_physics_process`.
- **Out of Scope (DO NOT implement unless explicitly asked):** V0.4 asteroid range/depletion, V0.5 docking, V0.6 conveyors/ports/smelter/T1 builder, V1.0 box multi-select/trade/NPCs, V1.1 save-load/state sprites, V2+ liquids/gases/hydroponics/weapons/dynamic economy.

## 2. Architecture Rules (STRICT)
- **Data vs Visuals:** Keep `src/core/`, `src/grid/`, `src/inventory/`, `src/simulation/`, and pure state/math in `src/space/` free of rendering/UI dependencies so `tests/` run headless via GUT.
- **Data-Driven:** Modules, items, recipes and presets live in `data/`: `data/modules/core_modules.json`, `data/modules/factory_modules.json`, `data/items/items.json`, `data/recipes/crafting.json`, `data/recipes/item_on_item.json`, `data/ships/presets.json`. They load via `src/core/data_registry.gd`.
- **No Hidden Buffers:** Machines/lasers use their own Tetris `InventoryModel` directly; if full, excess output is lost.
- **Input Separation:** World grid = hold-drag vs double-click menu/wire toggle; UI menus = single click.

## 3. Key Paths
- **Docs (read only when task requires spec details):** `res://documentations/` (`Orbital_Snap_Design_Doc_Ai.txt`, `Orbital_Snap_Project_Structure_Ai.txt`, `Orbital_Snap_System_Analytics_Ai_1.txt`, `roadmap_mechanics.txt`)
- **Core & Tick:** `src/core/event_bus.gd`, `src/core/data_registry.gd`, `src/core/mod_loader.gd`, `src/core/sim_ticker.gd`
- **Grid & Wires:** `src/grid/tetris_shape.gd`, `src/grid/grid_entry.gd`, `src/grid/grid_model.gd`, `src/grid/wire_layer.gd`, `src/grid/grid_renderer.gd`, `src/grid/placeholder_textures.gd`
- **Inventory & Overlap:** `src/inventory/inventory_model.gd`, `src/inventory/item_interaction.gd`, `src/inventory/inventory_window.gd`
- **Simulation:** `src/simulation/power_network.gd`, `src/simulation/adjacency_rules.gd`, `src/simulation/mining_system.gd`
- **Space (existing):** `src/space/platform_model.gd`, `src/space/camera_rig.gd`
- **Space (V0.3 planned, not yet created):** `src/space/flight_model.gd`, `src/space/autopilot_model.gd`, `src/space/shuttle_flight.gd`, `src/space/space_background.gd`, `src/space/platform_fleet.gd`
- **Input & HUD:** `src/input/world_input.gd`, `src/ui/hud.gd`, `src/ui/entry_status.gd`, `src/ui/pilot_window.gd` (V0.3 planned)
- **Entry & scene:** `src/main.gd`, `src/main.tscn`
- **Tests:** `tests/test_*.gd` (runner: `tests/test_runner.tscn`)

## 4. Orca & Gemini Working Protocol (Token & Error Optimization)
- **Discover Cheaply:** Use `find_project_symbols`, `read_gdscript_function`, `inspect_scene(include_properties=false)`, and `inspect_editor_scene` BEFORE `read_file`. Read only line ranges you need; never dump unrelated scripts or docs.
- **Batch Read-Only Calls:** Issue independent read/search/inspect tool calls in parallel in a single turn.
- **Safe Edits:** Always use the exact `sha256` from `read_file` for `base_hash`. Never edit `.tscn` script attachments via `apply_patch` — use `propose_scene_changes`.
- **Minimal Scope & Verification:** Edit only files directly needed for the requested task. Never refactor working V0.1/V0.2 code outside scope. Run `get_diagnostics` or relevant `tests/test_*.gd` after changes, and report modified files, key changes, and test results concisely.
