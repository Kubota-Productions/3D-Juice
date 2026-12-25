extends Control
@export var Cam_controller: Node
@export var player_cam: Camera3D
@export var boresight: Control
@export var mouse_pos: Control
@export var gravity_controller: GravityController
@export var shift_power_bar: TextureProgressBar
@export var player: Player
@export var speed_lines: ColorRect

@export_group("Look At")
@export var look_at_target: Node3D

@export var flash_threshold: float = 0.3
@export var flash_speed_min: float = 3.0
@export var flash_speed_max: float = 8.0
@export var flash_color: Color = Color(1.0, 0.2, 0.2)
var flash_time: float = 0.0
var base_bar_color: Color = Color.WHITE

@export_group("Speed Lines")
@export var speed_lines_start_ratio: float = 0.55
@export var speed_lines_full_ratio: float = 0.9
@export var speed_lines_smoothing_time: float = 0.25
@export var speed_lines_shift_align_min: float = 0.2
@export var speed_lines_shift_align_full: float = 0.7
var speed_lines_intensity: float = 0.0

@export_group("Wall Move Indicators")
@export var wall_power_indicator1: Control
@export var wall_power_indicator2: Control

@export_group("Stamina Bar")
## Optional: assign a StaminaBar node to place it yourself. If empty, one is created at the bottom centre.
@export var stamina_bar: StaminaBar
@export var stamina_bar_margin_bottom: float = 48.0
@export var stamina_bar_hide_when_full: bool = false

@export_group("Wall Fatigue Bar")
## Optional: assign a FatigueBar node to place it yourself. If empty, one is created under the stamina bar.
@export var fatigue_bar: FatigueBar
@export var fatigue_bar_gap: float = 3.0
@export var fatigue_bar_hide_when_empty: bool = true

@export_group("Speed Display")
## Optional: assign a Label to place it yourself. If empty, one is created below the stamina bar.
@export var speed_label: Label
@export var speed_label_margin: float = 4.0
@export var speed_label_font_size: int = 18

@export_group("Tooltip")
@export var tooltip_item: Control

@export_group("Bottle Counter")
@export var bottle_label: RichTextLabel
@export_multiline var bottle_text_format: String = "Bottles Picked Up: %d\nBottles Left: %d"
var _bottles_total: int = 0
var _bottles_picked_up: int = 0


func _ready() -> void:
	if shift_power_bar:
		base_bar_color = shift_power_bar.modulate
	_setup_bottle_counter()
	_setup_stamina_bar()
	_setup_speed_display()


func _process(delta: float) -> void:
	update_graphics(delta)
	_update_stamina_bar()
	_update_speed_display()
	#update_wall_indicators()
	if Cam_controller == null or player_cam == null:
		return


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("DismissToolTip"):
		if tooltip_item:
			tooltip_item.visible = not tooltip_item.visible
		get_viewport().set_input_as_handled()


func _setup_bottle_counter() -> void:
	var bottles: Array[Node] = get_tree().get_nodes_in_group("gravity_pickup")
	_bottles_total = bottles.size()
	_bottles_picked_up = 0

	for node in bottles:
		var bottle := node as GravityPickup
		if bottle.was_collected_before():
			_bottles_picked_up += 1
		else:
			bottle.collected.connect(_on_bottle_collected)

	_update_bottle_label()


func _on_bottle_collected() -> void:
	_bottles_picked_up += 1
	_update_bottle_label()


func _update_bottle_label() -> void:
	if not bottle_label:
		return
	var bottles_left: int = _bottles_total - _bottles_picked_up
	bottle_label.text = bottle_text_format % [_bottles_picked_up, bottles_left]


func update_graphics(delta: float) -> void:
	if Cam_controller == null or player_cam == null:
		return

	var boresight_world_pos: Vector3 = Cam_controller.get_boresight_pos()

	if boresight:
		var boresight_screen_pos: Vector2 = player_cam.unproject_position(boresight_world_pos)
		boresight.position = boresight_screen_pos - boresight.size / 2

	if look_at_target:
		look_at_target.global_position = boresight_world_pos

	if mouse_pos:
		var mouse_aim_world_pos: Vector3 = Cam_controller.get_mouse_aim_pos()
		var mouse_pos_screen_pos: Vector2 = player_cam.unproject_position(mouse_aim_world_pos)
		mouse_pos.position = mouse_pos_screen_pos - mouse_pos.size / 2

	if shift_power_bar and gravity_controller:
		shift_power_bar.max_value = gravity_controller.max_shift_power
		shift_power_bar.value = gravity_controller.shift_power
		var ratio: float = gravity_controller.shift_power / gravity_controller.max_shift_power
		if ratio <= flash_threshold and ratio > 0.0:
			var urgency: float = 1.0 - (ratio / flash_threshold)
			var speed: float = lerp(flash_speed_min, flash_speed_max, urgency)
			flash_time += delta * speed
			var pulse: float = (sin(flash_time * TAU) + 1.0) * 0.5
			shift_power_bar.modulate = base_bar_color.lerp(flash_color, pulse)
		else:
			flash_time = 0.0
			shift_power_bar.modulate = base_bar_color

	if speed_lines and player:
		var speed_ratio: float

		if gravity_controller and gravity_controller.gravity_state == GravityController.GravityState.SHIFTING:
			speed_ratio = clampf(
				gravity_controller.shift_speed / max(gravity_controller.max_shift_speed, 0.001),
				0.0, 1.0
			)

			var camera_forward: Vector3 = -player_cam.global_transform.basis.z
			var shift_direction: Vector3 = gravity_controller.gravity_direction.normalized()
			var alignment: float = camera_forward.dot(shift_direction)
			var alignment_factor: float = smoothstep(
				speed_lines_shift_align_min,
				speed_lines_shift_align_full,
				alignment
			)
			speed_ratio *= alignment_factor
		else:
			speed_ratio = clampf(
				player.get_planar_speed() / max(player.lean_top_speed, 0.001),
				0.0, 1.0
			)

		var target_intensity: float = smoothstep(speed_lines_start_ratio, speed_lines_full_ratio, speed_ratio)
		var weight: float = 1.0 - exp(-delta / max(speed_lines_smoothing_time, 0.001))
		speed_lines_intensity = lerpf(speed_lines_intensity, target_intensity, weight)
		var mat := speed_lines.material as ShaderMaterial
		if mat:
			mat.set_shader_parameter("intensity", speed_lines_intensity)


func _setup_stamina_bar() -> void:
	if player == null:
		return

	if stamina_bar == null:
		stamina_bar = StaminaBar.new()
		add_child(stamina_bar)

		var bar_size: Vector2 = stamina_bar.custom_minimum_size
		stamina_bar.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
		stamina_bar.offset_left = -bar_size.x * 0.5
		stamina_bar.offset_right = bar_size.x * 0.5
		stamina_bar.offset_top = -(stamina_bar_margin_bottom + bar_size.y)
		stamina_bar.offset_bottom = -stamina_bar_margin_bottom

	stamina_bar.set_chunks(player.max_stamina)
	player.stamina_denied.connect(stamina_bar.flash)

	if fatigue_bar == null:
		fatigue_bar = FatigueBar.new()
		stamina_bar.get_parent().add_child(fatigue_bar)
		fatigue_bar.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
		var fatigue_size: Vector2 = fatigue_bar.custom_minimum_size
		fatigue_bar.offset_left = -fatigue_size.x * 0.5
		fatigue_bar.offset_right = fatigue_size.x * 0.5
		fatigue_bar.offset_top = -stamina_bar_margin_bottom + fatigue_bar_gap
		fatigue_bar.offset_bottom = fatigue_bar.offset_top + fatigue_size.y
	fatigue_bar.midpoint = player.WALL_FATIGUE_MIDPOINT


func _setup_speed_display() -> void:
	if speed_label == null:
		speed_label = Label.new()
		add_child(speed_label)

	speed_label.name = "SpeedLabel"
	speed_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	speed_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	speed_label.add_theme_font_size_override("font_size", speed_label_font_size)

	# Centre the speed readout directly underneath the stamina bar.
	speed_label.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	var bar_height: float = stamina_bar.custom_minimum_size.y if stamina_bar else 0.0
	speed_label.offset_left = -80.0
	speed_label.offset_right = 80.0
	speed_label.offset_top = -(stamina_bar_margin_bottom + bar_height + speed_label_margin + 24.0)
	speed_label.offset_bottom = -(stamina_bar_margin_bottom + bar_height + speed_label_margin)


func _update_stamina_bar() -> void:
	if stamina_bar == null or player == null:
		return

	stamina_bar.set_value(player.stamina)

	if fatigue_bar != null:
		fatigue_bar.set_value(player.wall_fatigue)
		if fatigue_bar_hide_when_empty:
			fatigue_bar.visible = player.wall_fatigue > 0.001

	if stamina_bar_hide_when_full:
		stamina_bar.visible = player.stamina < float(player.max_stamina) - 0.001


func _update_speed_display() -> void:
	if speed_label == null or player == null:
		return

	# Planar speed measures movement along the ground/wall, excluding vertical velocity.
	var current_speed: float = player.get_planar_speed()
	speed_label.text = "%.1f" % current_speed
