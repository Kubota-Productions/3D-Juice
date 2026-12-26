class_name PlayerDebugView
extends Node

## Debug views for the whole player controller.
##   F3  toggle the text panels
##   F4  toggle the 3D gizmos (velocity, floor/wall normals, run/slide direction, wall probes)
##   F2  cycle which panels are shown (all -> one at a time)
## Created automatically by Player in debug builds.

var show_panels: bool = true
var show_gizmos: bool = true
var gizmo_scale: float = 0.35

var player: Player

var _layer: CanvasLayer
var _background: PanelContainer
var _labels: Dictionary = {}
var _titles: Array[String] = ["Player", "Input", "Stamina", "Slide", "Wall", "Other modules", "Animation"]
var _only_panel: int = -1

var _gizmo_root: Node3D
var _gizmo_mesh: ImmediateMesh
var _gizmo_instance: MeshInstance3D


func setup(target: Player) -> void:
	player = target
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build_panels()
	_build_gizmos()


func _build_panels() -> void:
	_layer = CanvasLayer.new()
	_layer.layer = 100
	add_child(_layer)

	_background = PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0, 0, 0, 0.55)
	style.content_margin_left = 8
	style.content_margin_right = 8
	style.content_margin_top = 6
	style.content_margin_bottom = 6
	_background.add_theme_stylebox_override("panel", style)
	_background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_background.position = Vector2(8, 8)
	_layer.add_child(_background)

	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation", 18)
	columns.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_background.add_child(columns)

	for panel_title in _titles:
		var label := Label.new()
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		label.add_theme_font_size_override("font_size", 11)
		label.add_theme_color_override("font_color", Color(0.9, 1.0, 0.9))
		label.add_theme_font_override("font", _monospace_font())
		columns.add_child(label)
		_labels[panel_title] = label


func _monospace_font() -> Font:
	var font := SystemFont.new()
	font.font_names = PackedStringArray(["Consolas", "Menlo", "DejaVu Sans Mono", "monospace"])
	return font


func _build_gizmos() -> void:
	_gizmo_root = Node3D.new()
	_gizmo_root.top_level = true
	player.add_child(_gizmo_root)

	_gizmo_mesh = ImmediateMesh.new()
	_gizmo_instance = MeshInstance3D.new()
	_gizmo_instance.mesh = _gizmo_mesh
	_gizmo_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.vertex_color_use_as_albedo = true
	material.no_depth_test = true
	_gizmo_instance.material_override = material
	_gizmo_root.add_child(_gizmo_instance)


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return

	match event.keycode:
		KEY_F3:
			show_panels = not show_panels
		KEY_F4:
			show_gizmos = not show_gizmos
		KEY_F2:
			_only_panel += 1
			if _only_panel >= _titles.size():
				_only_panel = -1


func _process(_delta: float) -> void:
	if player == null or not is_instance_valid(player):
		return

	_background.visible = show_panels
	_gizmo_instance.visible = show_gizmos

	if show_panels:
		_update_panels()
	if show_gizmos:
		_update_gizmos()


# --------------------------------------------------------------------------
# Helpers
# --------------------------------------------------------------------------

## Safe property read: returns the fallback if the property does not exist.
func _read(obj: Object, property: String, fallback: Variant = "-") -> Variant:
	if obj == null:
		return fallback
	var value: Variant = obj.get(property)
	return fallback if value == null else value


func _f(value: Variant, decimals: int = 2) -> String:
	if value is float or value is int:
		return ("%." + str(decimals) + "f") % float(value)
	return str(value)


func _v3(value: Variant) -> String:
	if value is Vector3:
		return "(%.2f, %.2f, %.2f)" % [value.x, value.y, value.z]
	return str(value)


func _b(value: Variant) -> String:
	return "ON " if value else "off"


func _key(action: String) -> String:
	if InputMap.has_action(action):
		return _b(Input.is_action_pressed(action))
	return "n/a"


func _set_panel(panel_title: String, lines: Array[String]) -> void:
	var label: Label = _labels[panel_title]
	var index: int = _titles.find(panel_title)
	label.visible = _only_panel == -1 or _only_panel == index
	label.text = "[ %s ]\n%s" % [panel_title.to_upper(), "\n".join(lines)]


# --------------------------------------------------------------------------
# Panels
# --------------------------------------------------------------------------

func _update_panels() -> void:
	var p: Player = player
	var planar: Vector3 = p.velocity.slide(p.up_direction)
	var floor_angle: float = 0.0
	if p.is_on_floor():
		floor_angle = rad_to_deg(acos(clampf(p.get_floor_normal().dot(p.up_direction), -1.0, 1.0)))

	_set_panel("Player", [
		"fps          %d" % Engine.get_frames_per_second(),
		"position     %s" % _v3(p.global_position),
		"velocity     %s" % _v3(p.velocity),
		"planar speed %s" % _f(planar.length()),
		"vertical     %s" % _f(p.velocity.dot(p.up_direction)),
		"on floor     %s  (angle %s deg)" % [_b(p.is_on_floor()), _f(floor_angle, 1)],
		"running      %s" % _b(_read(p, "is_running", false)),
		"crouching    %s" % _b(_read(p, "is_crouching", false)),
		"sliding      %s" % _b(_read(p, "is_sliding", false)),
		"wall run     %s   wall slide %s" % [_b(_read(p, "is_wall_running", false)), _b(_read(p, "is_wall_sliding", false))],
		"ots mode     %s   locked %s" % [_b(_read(p, "is_ots_mode", false)), _b(_read(p, "movement_locked", false))],
		"jumps used   %s   phase %s" % [str(_read(p, "jumps_used")), str(_read(p, "jump_phase"))],
		"coyote       %s   jump buf %s" % [_f(_read(p, "coyote_timer", 0.0)), _f(_read(p, "jump_buffer_timer", 0.0))],
		"landing brake %s" % _f(_read(p, "landing_brake_timer", 0.0)),
		"run blend    %s" % _f(_read(p, "run_blend", 0.0)),
		"time airborne %s" % _f(_read(p, "time_since_grounded", 0.0)),
	])

	var input_direction: Vector3 = p.get_input_direction() if p.has_method("get_input_direction") else Vector3.ZERO
	_set_panel("Input", [
		"move_input   (%s, %s)" % [_f(p.move_input.x), _f(p.move_input.y)],
		"input dir    %s" % _v3(input_direction),
		"Run (shift)  %s" % _key("Run"),
		"Crouch       %s" % _key("Crouch"),
		"Slide        %s" % _key("Slide"),
		"Jump         %s" % _key("Jump"),
		"A / D        %s / %s" % [_key("left"), _key("right")],
		"W / S        %s / %s" % [_key("forward"), _key("backwards")],
	])

	var speed: float = planar.length()
	_set_panel("Stamina", [
		"stamina      %s / %s" % [_f(_read(p, "stamina", 0.0)), str(_read(p, "max_stamina"))],
		"wall fatigue %s  (mid %s)" % [_f(_read(p, "wall_fatigue", 0.0)), str(_read(p, "WALL_FATIGUE_MIDPOINT"))],
		"high speed   %s" % _f(p.get_high_speed_amount(speed)),
		"gain scale   %s" % _f(p.get_speed_gain_scale(speed)),
		"recovery on  slide %s  wall run %s" % [_b(_read(p, "is_sliding", false)), _b(_read(p, "is_wall_running", false))],
	])

	var slide: Object = _read(p, "slide", null)
	var slide_lines: Array[String] = ["(no slide module)"]
	if slide != null:
		slide_lines = [
			"active       %s" % _b(_read(slide, "is_active", false)),
			"speed        %s" % _f(_read(slide, "current_speed", 0.0)),
			"direction    %s" % _v3(_read(slide, "direction", Vector3.ZERO)),
			"timer/heat   %s / %s" % [_f(_read(slide, "timer", 0.0)), _f(_read(slide, "heat", 0.0))],
			"elapsed      %s" % _f(_read(slide, "elapsed", 0.0)),
			"downhill     %s" % _f(_read(slide, "last_downhill", 0.0)),
			"alignment    %s" % _f(_read(slide, "last_alignment", 0.0)),
			"buffered     %s" % _b(_read(slide, "buffered", false)),
			"jump grace   %s" % _f(_read(slide, "jump_grace_timer", 0.0)),
			"can start    %s" % _b(slide.has_method("can_start") and slide.can_start()),
		]
	_set_panel("Slide", slide_lines)

	var wall: Object = _read(p, "wall", null)
	var wall_lines: Array[String] = ["(no wall module)"]
	if wall != null:
		wall_lines = [
			"state        %s" % str(_read(wall, "state")),
			"run speed    %s" % _f(_read(wall, "current_run_speed", 0.0)),
			"run dir      %s" % _v3(_read(wall, "run_direction", Vector3.ZERO)),
			"wall normal  %s" % _v3(_read(wall, "wall_normal", Vector3.ZERO)),
			"side         %s  (-1 left, 1 right)" % str(_read(wall, "side")),
			"gap          %s" % _f(_read(wall, "gap", 0.0)),
			"lockout      %s" % _f(_read(wall, "lockout_timer", 0.0)),
			"corner cd    %s" % _f(_read(wall, "corner_cooldown", 0.0)),
			"entry min    %s" % _f(_read(wall, "run_entry_min_speed", 0.0)),
			"A/D side key %s" % _f(p.move_input.x),
		]
	_set_panel("Wall", wall_lines)

	var other: Array[String] = []
	var hover: Object = _read(p, "hover", null)
	if hover != null:
		other.append("hover  active %s  speed %s" % [_b(_read(hover, "is_active", false)), _f(_read(hover, "current_speed", 0.0))])
	var slam: Object = _read(p, "slam", null)
	if slam != null:
		other.append("slam   active %s" % _b(_read(slam, "is_active", false)))
	var pole: Object = _read(p, "pole", null)
	if pole != null:
		other.append("pole   active %s  topping %s" % [_b(_read(pole, "is_active", false)), _b(_read(pole, "is_topping_out", false))])
	var ledge: Object = _read(p, "ledge", null)
	if ledge != null:
		var ledge_active: bool = ledge.has_method("is_active") and ledge.is_active()
		other.append("ledge  active %s  climbing %s" % [_b(ledge_active), _b(_read(ledge, "is_climbing", false))])
	if other.is_empty():
		other.append("(none)")
	_set_panel("Other modules", other)

	var animation: Object = _read(p, "animation_controller", null)
	var animation_lines: Array[String] = ["(no animation controller)"]
	if animation != null:
		var tree: Variant = _read(animation, "animation_tree", null)
		var travel: String = "-"
		if tree is AnimationTree:
			var playback: Variant = tree.get("parameters/playback")
			if playback is AnimationNodeStateMachinePlayback:
				travel = str(playback.get_current_node())
		animation_lines = [
			"state        %s" % str(_read(animation, "current_anim_state")),
			"tree node    %s" % travel,
			"loco speed   %s" % _f(_read(animation, "smoothed_locomotion_speed", 0.0)),
			"land anim    %s  t %s" % [_b(_read(animation, "land_anim_active", false)), _f(_read(animation, "landing_timer", 0.0))],
			"wall run scl %s" % _f(_read(animation, "_wall_run_scale", 1.0)),
		]
	_set_panel("Animation", animation_lines)


# --------------------------------------------------------------------------
# 3D gizmos
# --------------------------------------------------------------------------

func _line(from: Vector3, to: Vector3, color: Color) -> void:
	_gizmo_mesh.surface_set_color(color)
	_gizmo_mesh.surface_add_vertex(from)
	_gizmo_mesh.surface_set_color(color)
	_gizmo_mesh.surface_add_vertex(to)


func _arrow(origin: Vector3, vector: Vector3, color: Color, scale: float = 1.0) -> void:
	if vector.length_squared() < 0.0001:
		return
	_line(origin, origin + vector * scale, color)


func _update_gizmos() -> void:
	var p: Player = player
	var origin: Vector3 = p.get_body_center() if p.has_method("get_body_center") else p.global_position

	_gizmo_mesh.clear_surfaces()
	_gizmo_mesh.surface_begin(Mesh.PRIMITIVE_LINES)

	# Velocity (cyan = full, blue = planar).
	_arrow(origin, p.velocity, Color(0.2, 0.9, 1.0), gizmo_scale)
	_arrow(origin, p.velocity.slide(p.up_direction), Color(0.2, 0.4, 1.0), gizmo_scale)

	# Input direction (white).
	if p.has_method("get_input_direction"):
		_arrow(origin, p.get_input_direction(), Color.WHITE, 1.5)

	# Floor normal (green).
	if p.is_on_floor():
		_arrow(p.global_position, p.get_floor_normal(), Color(0.2, 1.0, 0.3), 1.2)

	# Slide direction (magenta).
	var slide: Object = _read(p, "slide", null)
	if slide != null and _read(slide, "is_active", false):
		_arrow(origin, _read(slide, "direction", Vector3.ZERO), Color(1.0, 0.2, 1.0), 2.0)

	# Wall run / slide: wall normal (orange), run direction (yellow).
	var wall: Object = _read(p, "wall", null)
	if wall != null:
		var wall_state: Variant = _read(wall, "state", 0)
		if wall_state != 0:
			_arrow(origin, _read(wall, "wall_normal", Vector3.ZERO), Color(1.0, 0.55, 0.1), 1.5)
			_arrow(origin, _read(wall, "run_direction", Vector3.ZERO), Color(1.0, 1.0, 0.2), 2.0)
		elif wall.has_method("probe_wall"):
			# Idle: show where the wall probes are looking.
			var planar: Vector3 = p.velocity.slide(p.up_direction)
			if planar.length_squared() > 0.01:
				var forward: Vector3 = planar.normalized()
				var right: Vector3 = forward.cross(p.up_direction).normalized()
				for probe_direction in [forward, right, -right]:
					var hit: Dictionary = wall.probe_wall(probe_direction)
					var color: Color = Color(1.0, 0.3, 0.3) if hit.is_empty() else Color(0.3, 1.0, 0.3)
					_line(origin, origin + probe_direction * float(_read(wall, "check_distance", 1.0)), color)

	_gizmo_mesh.surface_end()
