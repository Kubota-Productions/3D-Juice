extends Node
class_name PlayerAnimationController

@export var player: Player
@export var character_model: Node3D

var animation_tree: AnimationTree
var animation_player: AnimationPlayer
var anim_playback: AnimationNodeStateMachinePlayback

var mesh_instances: Array[MeshInstance3D] = []

@export_group("Locomotion Blend")
@export var speed_blend_smoothing_time: float = 0.06

var smoothed_locomotion_speed: float = 0.0

@export_group("Power Sprint Blend")
## Above run speed plus this margin the locomotion blend moves toward the PowerSprint animation.
@export var power_sprint_speed_margin: float = 0.25
## How much extra speed (m/s) it takes to fully reach the PowerSprint animation.
@export var power_sprint_blend_range: float = 1.5
## Blend-space position of the PowerSprint point (matches the BlendSpace1D).
@export var power_sprint_blend_position: float = 15.0

@export_group("Wall Run Lean")
@export var wall_run_lean_angle_deg: float = 8.0
@export var wall_run_lean_smoothing_speed: float = 10.0

var current_wall_run_lean: float = 0.0

@export_group("Wall Run Animation")
## Speed along the wall at which the animation plays at its authored speed (scale 1.0).
@export var wall_run_anim_reference_speed: float = 6.0
@export var wall_run_speed_scale_min: float = 0.25
@export var wall_run_speed_scale_max: float = 2.0
## How quickly the playback speed follows the actual speed (higher = snappier).
@export var wall_run_scale_smoothing_speed: float = 12.0

var _wall_run_scale: float = 1.0

var _wall_run_time_scale_params: Dictionary = {}
var _current_wall_run_state: String = ""

@export_group("Landing Anticipation")
@export var land_anim_duration: float = 0.25
@export var landing_predict_ray_length: float = 50.0
@export var ground_contact_offset: float = 0.0

var land_anim_active: bool = false
var landing_timer: float = 0.0

@export_group("Jump To Fall")
@export var fall_anticipation_time: float = 0.1

@export_group("Slide Exit Blending")
@export var slide_to_locomotion_blend_time: float = 0.25
@export var slide_to_crouch_blend_time: float = 0.2

@export_group("Dive Blending")
@export var into_dive_blend_time: float = 0.15
@export var dive_to_slide_blend_time: float = 0.1

@export_group("Hover Blending")
@export var hover_animation_name: String = "Hover"
@export var into_hover_blend_time: float = 0.15
@export var out_of_hover_blend_time: float = 0.2

@export_group("Pole")
@export var into_pole_blend_time: float = 0.15
@export var out_of_pole_blend_time: float = 0.15
@export_range(0.0, 1.0) var pole_idle_time_scale: float = 0.0
@export var into_pole_top_blend_time: float = 0.1
@export var out_of_pole_top_blend_time: float = 0.2

enum AnimState {
	IDLE,
	JOG,
	RUN,
	SLIDE,
	WALL_SLIDE,
	WALL_KICK,
	JUMP,
	DOUBLE_JUMP,
	TRIPLE_JUMP,
	JUMP_OUT_OF_SLIDE,
	FALL,
	LAND,
	LEDGE_HANG,
	LEDGE_CLIMB,
	CROUCH,
	WALL_RUN,
	DIVE,
	WALL_CLIMB,
	HOVER,
	POLE,
	POLE_TOP
}

const LOCOMOTION_BLEND_PARAM := "parameters/BlendSpace1D/blend_position"

const CROUCH_BLEND_PARAM := "parameters/CrouchBlend/blend_position"

const SLIDE_STATE := "Slide"
const LOCOMOTION_STATE := "BlendSpace1D"
const CROUCH_STATE := "CrouchBlend"
const WALL_RUN_LEFT_STATE := "WallRunLeft"
const WALL_RUN_RIGHT_STATE := "WallRunRight"
const DIVE_STATE := "Dive"
const WALL_CLIMB_STATE := "WallClimb"
const WALL_CLIMB_FALLBACK_STATE := "WallSlide"
const WALL_RUN_TIME_SCALE_NODE := "TimeScale"
const POLE_STATE := "Pole"
const POLE_ENTRY_STATES: Array[String] = ["Fall", "Jump", "DoubleJump", "TripleJump", "WallKick", "JumpOutOfSlide", "Land", "BlendSpace1D"]
const POLE_EXIT_STATES: Array[String] = ["Fall", "Land", "WallKick", "BlendSpace1D"]
const POLE_TOP_STATE := "PoleClimbTop"
const POLE_TOP_FALLBACK_STATE := "LedgeClimb"
const POLE_TOP_EXIT_STATES: Array[String] = ["BlendSpace1D", "Fall"]

const DIVE_ENTRY_STATES: Array[String] = [
	"Fall",
	"Jump",
	"DoubleJump",
	"TripleJump",
	"WallKick",
	"JumpOutOfSlide",
	"Land"
]

const HOVER_STATE := "Hover"
const HOVER_FALLBACK_STATE := "Fall"

const HOVER_ENTRY_STATES: Array[String] = [
	"Fall",
	"Jump",
	"DoubleJump",
	"TripleJump",
	"WallKick",
	"JumpOutOfSlide",
	"Land"
]

const HOVER_EXIT_STATES: Array[String] = [
	"Fall",
	"Land",
	"WallSlide",
	"WallRunLeft",
	"WallRunRight",
	"LedgeHang"
]

var current_anim_state := AnimState.IDLE
var was_on_floor := true

var was_sliding := false

var _warned_missing_states: Array[String] = []


func _ready() -> void:
	if not player:
		push_error("PlayerAnimationController: 'player' not assigned")
		return

	if not character_model:
		push_error("PlayerAnimationController: 'character_model' not assigned")
		return

	animation_player = _find_first_of_type(
		character_model,
		"AnimationPlayer"
	) as AnimationPlayer

	animation_tree = _find_first_of_type(
		player,
		"AnimationTree"
	) as AnimationTree

	if not animation_player:
		push_error(
			"PlayerAnimationController: no AnimationPlayer found anywhere under %s"
			% character_model.name
		)

	if not animation_tree:
		push_error(
			"PlayerAnimationController: no AnimationTree found anywhere under %s"
			% player.name
		)
		return

	_setup_wall_run_time_scale()
	_setup_dive_transitions()
	_setup_hover_state()
	_setup_pole_state()

	animation_tree.active = true

	anim_playback = animation_tree.get(
		"parameters/playback"
	)

	if not anim_playback:
		push_error(
			"PlayerAnimationController: 'parameters/playback' came back null -- "
			+ "Tree Root probably isn't an AnimationNodeStateMachine"
		)

	_apply_slide_blend_times()

	mesh_instances.clear()

	_find_all_of_type(
		character_model,
		"MeshInstance3D",
		mesh_instances
	)

	if mesh_instances.is_empty():
		push_error(
			"PlayerAnimationController: no MeshInstance3D found under %s "
			% character_model.name
			+ "-- lean/squash shader params won't apply"
		)


func _travel_if_present(state_name: String) -> void:
	var machine := animation_tree.tree_root as AnimationNodeStateMachine

	if machine and not machine.has_node(state_name):
		if not _warned_missing_states.has(state_name):
			_warned_missing_states.append(state_name)
			push_warning(
				"PlayerAnimationController: no '%s' state in the AnimationTree state machine"
				% state_name
			)
		return

	var current: StringName = anim_playback.get_current_node()

	if current == StringName(state_name) or _has_direct_transition(machine, current, state_name):
		anim_playback.travel(state_name)
	else:
		anim_playback.start(state_name)


func _has_direct_transition(
	machine: AnimationNodeStateMachine,
	from_state: StringName,
	to_state: StringName
) -> bool:
	if not machine:
		return true

	for i in machine.get_transition_count():
		if machine.get_transition_from(i) != from_state or machine.get_transition_to(i) != to_state:
			continue

		var transition: AnimationNodeStateMachineTransition = machine.get_transition(i)
		return transition.advance_mode != AnimationNodeStateMachineTransition.ADVANCE_MODE_DISABLED

	return false

func _apply_slide_blend_times() -> void:
	var machine := animation_tree.tree_root as AnimationNodeStateMachine
	if not machine:
		return

	var found_locomotion := false
	var found_crouch := false

	for i in machine.get_transition_count():
		if machine.get_transition_from(i) != SLIDE_STATE:
			continue

		var to_state: StringName = machine.get_transition_to(i)
		var transition: AnimationNodeStateMachineTransition = machine.get_transition(i)

		if to_state == LOCOMOTION_STATE:
			found_locomotion = true
			if slide_to_locomotion_blend_time >= 0.0:
				transition.xfade_time = slide_to_locomotion_blend_time
		elif to_state == CROUCH_STATE:
			found_crouch = true
			if slide_to_crouch_blend_time >= 0.0:
				transition.xfade_time = slide_to_crouch_blend_time

	if machine.has_node(LOCOMOTION_STATE) and not found_locomotion:
		push_warning(
			"PlayerAnimationController: no direct '%s' -> '%s' transition in the AnimationTree; "
			% [SLIDE_STATE, LOCOMOTION_STATE]
			+ "leaving the slide into walk/run won't blend cleanly."
		)

	if machine.has_node(CROUCH_STATE) and not found_crouch:
		push_warning(
			"PlayerAnimationController: no direct '%s' -> '%s' transition in the AnimationTree; "
			% [SLIDE_STATE, CROUCH_STATE]
			+ "leaving the slide into a crouch won't blend cleanly."
		)


func _setup_dive_transitions() -> void:
	var machine := animation_tree.tree_root as AnimationNodeStateMachine
	if not machine or not machine.has_node(DIVE_STATE):
		return

	for from_state in DIVE_ENTRY_STATES:
		if machine.has_node(from_state):
			_ensure_transition(machine, from_state, DIVE_STATE, into_dive_blend_time)

	if machine.has_node(SLIDE_STATE):
		_ensure_transition(machine, DIVE_STATE, SLIDE_STATE, dive_to_slide_blend_time)


func _ensure_transition(
	machine: AnimationNodeStateMachine,
	from_state: StringName,
	to_state: StringName,
	xfade: float
) -> void:
	var transition: AnimationNodeStateMachineTransition = null

	for i in machine.get_transition_count():
		if machine.get_transition_from(i) == from_state and machine.get_transition_to(i) == to_state:
			transition = machine.get_transition(i)
			break

	if transition:
		if xfade >= 0.0:
			transition.xfade_time = xfade
	else:
		transition = AnimationNodeStateMachineTransition.new()
		transition.xfade_time = maxf(xfade, 0.0)
		machine.add_transition(from_state, to_state, transition)

	transition.switch_mode = AnimationNodeStateMachineTransition.SWITCH_MODE_IMMEDIATE
	transition.advance_mode = AnimationNodeStateMachineTransition.ADVANCE_MODE_ENABLED

func _setup_hover_state() -> void:
	var machine := animation_tree.tree_root as AnimationNodeStateMachine
	if not machine:
		return

	if not machine.has_node(HOVER_STATE):
		var hover_node := AnimationNodeAnimation.new()

		if animation_player and animation_player.has_animation(hover_animation_name):
			hover_node.animation = StringName(hover_animation_name)
		elif machine.has_node(HOVER_FALLBACK_STATE) and machine.get_node(HOVER_FALLBACK_STATE) is AnimationNodeAnimation:
			var fall_node := machine.get_node(HOVER_FALLBACK_STATE) as AnimationNodeAnimation
			hover_node.animation = fall_node.animation
			push_warning(
				"PlayerAnimationController: no '%s' animation found -- Hover is reusing the Fall animation."
				% hover_animation_name
			)
		else:
			push_warning(
				"PlayerAnimationController: couldn't create a Hover state (no '%s' animation and no Fall state to borrow from)."
				% hover_animation_name
			)
			return

		machine.add_node(HOVER_STATE, hover_node, Vector2(400.0, -200.0))

	for from_state in HOVER_ENTRY_STATES:
		if machine.has_node(from_state):
			_ensure_transition(machine, from_state, HOVER_STATE, into_hover_blend_time)

	for to_state in HOVER_EXIT_STATES:
		if machine.has_node(to_state):
			_ensure_transition(machine, HOVER_STATE, to_state, out_of_hover_blend_time)

func _push_blend_positions() -> void:
	animation_tree.set(LOCOMOTION_BLEND_PARAM, _get_locomotion_blend_position())
	animation_tree.set(CROUCH_BLEND_PARAM, smoothed_locomotion_speed)


func _setup_wall_run_time_scale() -> void:
	var machine := animation_tree.tree_root as AnimationNodeStateMachine
	if not machine:
		return

	for state_name in [WALL_RUN_LEFT_STATE, WALL_RUN_RIGHT_STATE]:
		_setup_state_time_scale(machine, state_name)


func _setup_state_time_scale(machine: AnimationNodeStateMachine, state_name: String) -> void:
	if not machine.has_node(state_name):
		return

	var state_node: AnimationNode = machine.get_node(state_name)
	var param: String = "parameters/%s/%s/scale" % [state_name, WALL_RUN_TIME_SCALE_NODE]

	if state_node is AnimationNodeBlendTree:
		var existing_tree := state_node as AnimationNodeBlendTree

		if existing_tree.has_node(WALL_RUN_TIME_SCALE_NODE):
			_wall_run_time_scale_params[state_name] = param
		else:
			push_warning(
				"PlayerAnimationController: '%s' is a blend tree with no '%s' node -- "
				% [state_name, WALL_RUN_TIME_SCALE_NODE]
				+ "add an AnimationNodeTimeScale with that name to control its speed."
			)
		return

	if not state_node is AnimationNodeAnimation:
		push_warning(
			"PlayerAnimationController: '%s' is a %s -- can't add speed control to it."
			% [state_name, state_node.get_class()]
		)
		return

	var blend_tree := AnimationNodeBlendTree.new()
	blend_tree.add_node("Animation", state_node, Vector2(-300.0, 0.0))
	blend_tree.add_node(WALL_RUN_TIME_SCALE_NODE, AnimationNodeTimeScale.new(), Vector2(0.0, 0.0))
	blend_tree.connect_node(WALL_RUN_TIME_SCALE_NODE, 0, "Animation")
	blend_tree.connect_node("output", 0, WALL_RUN_TIME_SCALE_NODE)

	machine.replace_node(state_name, blend_tree)

	_wall_run_time_scale_params[state_name] = param


func _get_wall_climb_state_name() -> String:
	var machine := animation_tree.tree_root as AnimationNodeStateMachine
	if machine and not machine.has_node(WALL_CLIMB_STATE):
		return WALL_CLIMB_FALLBACK_STATE

	return WALL_CLIMB_STATE


func _get_wall_run_state_name() -> String:
	return WALL_RUN_RIGHT_STATE if player.wall_side > 0 else WALL_RUN_LEFT_STATE


func _get_wall_run_along_speed() -> float:
	# Speed actually travelled along the wall, ignoring the push into it.
	if player.wall != null and player.wall.run_direction != Vector3.ZERO:
		return absf(player.velocity.dot(player.wall.run_direction))
	return player.get_planar_speed()


func _get_wall_run_target_time_scale() -> float:
	var reference_speed: float = maxf(wall_run_anim_reference_speed, 0.001)

	return clampf(
		_get_wall_run_along_speed() / reference_speed,
		wall_run_speed_scale_min,
		wall_run_speed_scale_max
	)


func _apply_wall_run_time_scale(delta: float) -> void:
	var param: String = _wall_run_time_scale_params.get(_current_wall_run_state, "")
	if param.is_empty():
		return

	var weight: float = 1.0 - exp(-wall_run_scale_smoothing_speed * delta)
	_wall_run_scale = lerpf(_wall_run_scale, _get_wall_run_target_time_scale(), weight)
	animation_tree.set(param, _wall_run_scale)


func _find_first_of_type(root: Node, type_name: String) -> Node:
	for child in root.get_children():
		if child.is_class(type_name):
			return child

		var found := _find_first_of_type(child, type_name)

		if found:
			return found

	return null


func _find_all_of_type(
	root: Node,
	type_name: String,
	out_list: Array
) -> void:
	for child in root.get_children():
		if child.is_class(type_name):
			out_list.append(child)

		_find_all_of_type(
			child,
			type_name,
			out_list
		)


func _debug_print_tree(
	root: Node,
	indent: String = ""
) -> void:
	print(
		indent,
		root.name,
		"  [",
		root.get_class(),
		"]"
	)

	for child in root.get_children():
		_debug_print_tree(
			child,
			indent + "  "
		)


func _predict_landing_within(
	lead_time: float
) -> bool:

	if not player:
		return false

	var down: Vector3 = -player.up_direction

	var fall_speed: float = player.velocity.dot(down)

	if fall_speed <= 0.0:
		return false

	var origin: Vector3 = player.global_position
	var target: Vector3 = (
		origin
		+ down * landing_predict_ray_length
	)

	var query := PhysicsRayQueryParameters3D.create(
		origin,
		target
	)

	query.exclude = [player]

	var hit := player.get_world_3d().direct_space_state.intersect_ray(
		query
	)

	if not hit:
		return false

	var raw_distance: float = (
		hit.position - origin
	).length()

	var distance: float = (
		raw_distance
		- ground_contact_offset
	)

	if distance <= 0.0:
		return true

	var time_to_land: float

	if fall_speed >= player.max_fall_speed:
		time_to_land = distance / fall_speed
	else:
		var a: float = maxf(
			player.get_fall_gravity(),
			0.001
		)

		var discriminant: float = (
			fall_speed * fall_speed
			+ 2.0 * a * distance
		)

		if discriminant < 0.0:
			return false

		time_to_land = (
			-fall_speed
			+ sqrt(discriminant)
		) / a

	return time_to_land <= lead_time


func _is_still_rising() -> bool:
	match player.jump_phase:
		Player.JumpPhase.RISING:
			var until_fall: float = player.jump_phase_timer + maxf(player.jump_hang_time, 0.0)
			return until_fall > fall_anticipation_time
		Player.JumpPhase.HANGING:
			return player.jump_phase_timer > fall_anticipation_time

	return player.velocity.dot(player.up_direction) > 0.5


func update(delta: float) -> void:

	if not animation_tree or not anim_playback:
		return

	var on_floor := player.is_on_floor()

	if player.is_ledge_climbing or player.is_ledge_hanging:

		var ledge_target: AnimState = (
			AnimState.LEDGE_CLIMB if player.is_ledge_climbing else AnimState.LEDGE_HANG
		)

		if current_anim_state != ledge_target:

			current_anim_state = ledge_target

			_travel_if_present(
				"LedgeClimb" if player.is_ledge_climbing else "LedgeHang"
			)

		was_on_floor = true
		was_sliding = false
		land_anim_active = false
		landing_timer = 0.0

		_update_locomotion_speed(delta)

		return
	if player.is_pole_topping_out:
		if current_anim_state != AnimState.POLE_TOP:
			current_anim_state = AnimState.POLE_TOP
			_travel_if_present(_get_pole_top_state_name())

		was_on_floor = true
		was_sliding = false
		land_anim_active = false
		landing_timer = 0.0

		_update_locomotion_speed(delta)
		return
		
	if player.is_on_pole:
			if current_anim_state != AnimState.POLE:
				current_anim_state = AnimState.POLE
				_travel_if_present(_get_pole_state_name())

			was_on_floor = on_floor
			was_sliding = false
			land_anim_active = false
			landing_timer = 0.0

			_update_locomotion_speed(delta)
			_apply_pole_time_scale()
			return
		
	if player.is_hovering:

		if current_anim_state != AnimState.HOVER:

			current_anim_state = AnimState.HOVER

			_travel_if_present(HOVER_STATE)

		was_on_floor = on_floor
		was_sliding = false
		land_anim_active = false
		landing_timer = 0.0

		_update_locomotion_speed(delta)

		return

	if (
		not on_floor
		and not land_anim_active
		and not player.is_wall_sliding
		and not player.is_wall_running
		and not player.is_wall_climbing
		and not player.is_sliding
	):
		if _predict_landing_within(land_anim_duration):

			land_anim_active = true
			current_anim_state = AnimState.LAND
			landing_timer = land_anim_duration

			_travel_if_present("Land")

	if !was_on_floor and on_floor and not land_anim_active and not player.is_sliding:

		land_anim_active = true
		current_anim_state = AnimState.LAND
		landing_timer = land_anim_duration

		_travel_if_present("Land")

	was_on_floor = on_floor

	if landing_timer > 0.0:

		landing_timer -= delta

		if landing_timer <= 0.0:
			land_anim_active = false

		_update_locomotion_speed(delta)

		return

	land_anim_active = false

	if player.is_sliding:

		was_sliding = true

		if current_anim_state != AnimState.SLIDE:

			current_anim_state = AnimState.SLIDE

			_travel_if_present(SLIDE_STATE)

		_update_locomotion_speed(delta)
		_push_blend_positions()

		return

	if !on_floor:

		if was_sliding:

			var jumping_up: bool = (
				player.velocity.dot(
					player.up_direction
				) > 0.0
			)

			if jumping_up:

				if current_anim_state != AnimState.JUMP_OUT_OF_SLIDE:

					current_anim_state = AnimState.JUMP_OUT_OF_SLIDE

					_travel_if_present(
						"JumpOutOfSlide"
					)

				was_sliding = false

				_update_locomotion_speed(delta)

				return

		if player.is_wall_climbing:

			if current_anim_state != AnimState.WALL_CLIMB:

				current_anim_state = AnimState.WALL_CLIMB

				_travel_if_present(_get_wall_climb_state_name())

			_update_locomotion_speed(delta)

			return

		if player.is_wall_sliding:

			if current_anim_state != AnimState.WALL_SLIDE:

				current_anim_state = AnimState.WALL_SLIDE

				_travel_if_present("WallSlide")

			_update_locomotion_speed(delta)

			return

		if player.is_wall_running:

			var wall_run_state: String = _get_wall_run_state_name()

			if current_anim_state != AnimState.WALL_RUN or _current_wall_run_state != wall_run_state:

				current_anim_state = AnimState.WALL_RUN
				_current_wall_run_state = wall_run_state
				_wall_run_scale = _get_wall_run_target_time_scale()

				_travel_if_present(wall_run_state)

			_update_locomotion_speed(delta)
			_apply_wall_run_time_scale(delta)

			animation_tree.set(
				LOCOMOTION_BLEND_PARAM,
				smoothed_locomotion_speed
			)

			return

		var in_jump: bool = _is_still_rising()

		if in_jump:

			if (
				current_anim_state != AnimState.JUMP
				and current_anim_state != AnimState.DOUBLE_JUMP
				and current_anim_state != AnimState.TRIPLE_JUMP
				and current_anim_state != AnimState.JUMP_OUT_OF_SLIDE
				and current_anim_state != AnimState.WALL_KICK
			):

				current_anim_state = AnimState.JUMP

				_travel_if_present("Jump")

		else:

			if current_anim_state != AnimState.FALL:

				current_anim_state = AnimState.FALL

				_travel_if_present("Fall")

		_update_locomotion_speed(delta)

		return

	was_sliding = false

	if player.is_crouching:
		_update_locomotion_speed(delta)

		animation_tree.set(
			CROUCH_BLEND_PARAM,
			smoothed_locomotion_speed
		)

		if current_anim_state != AnimState.CROUCH:
			current_anim_state = AnimState.CROUCH
			_travel_if_present(CROUCH_STATE)

		return

	var was_grounded_locomotion := current_anim_state in [
		AnimState.IDLE,
		AnimState.JOG,
		AnimState.RUN
	]

	if player.move_input.length_squared() == 0.0:

		current_anim_state = AnimState.IDLE

	elif player.is_running:

		current_anim_state = AnimState.RUN

	else:

		current_anim_state = AnimState.JOG

	_update_locomotion_speed(delta)

	animation_tree.set(
		LOCOMOTION_BLEND_PARAM,
		_get_locomotion_blend_position()
	)

	if not was_grounded_locomotion:

		_travel_if_present(
			LOCOMOTION_STATE
		)


func _get_locomotion_blend_position() -> float:
	var start: float = player.run_speed + power_sprint_speed_margin
	if smoothed_locomotion_speed <= start:
		return smoothed_locomotion_speed

	var amount: float = clampf(
		(smoothed_locomotion_speed - start) / maxf(power_sprint_blend_range, 0.001),
		0.0,
		1.0
	)
	return lerpf(start, power_sprint_blend_position, amount)


func _update_locomotion_speed(delta: float) -> void:

	var actual_speed: float = (
		player.get_planar_speed()
	)

	var weight: float = (
		1.0
		- exp(
			-delta
			/ max(
				speed_blend_smoothing_time,
				0.001
			)
		)
	)

	smoothed_locomotion_speed = lerpf(
		smoothed_locomotion_speed,
		actual_speed,
		weight
	)


func play_double_jump() -> void:

	if not animation_tree or not anim_playback:
		return

	current_anim_state = AnimState.DOUBLE_JUMP

	was_sliding = false

	_travel_if_present(
		"DoubleJump"
	)


func play_triple_jump() -> void:

	if not animation_tree or not anim_playback:
		return

	current_anim_state = AnimState.TRIPLE_JUMP

	was_sliding = false

	_travel_if_present(
		"TripleJump"
	)


func play_wall_kick() -> void:

	if not animation_tree or not anim_playback:
		return

	current_anim_state = AnimState.WALL_KICK

	was_sliding = false
	land_anim_active = false
	landing_timer = 0.0

	_travel_if_present(
		"WallKick"
	)

func _setup_pole_state() -> void:
	var machine := animation_tree.tree_root as AnimationNodeStateMachine
	if not machine:
		return

	if machine.has_node(POLE_STATE):
		_setup_state_time_scale(machine, POLE_STATE)

		for from_state in POLE_ENTRY_STATES:
			if machine.has_node(from_state):
				_ensure_transition(machine, from_state, POLE_STATE, into_pole_blend_time)

		for to_state in POLE_EXIT_STATES:
			if machine.has_node(to_state):
				_ensure_transition(machine, POLE_STATE, to_state, out_of_pole_blend_time)

		if machine.has_node(POLE_TOP_STATE):
			_ensure_transition(machine, POLE_STATE, POLE_TOP_STATE, into_pole_top_blend_time)

	if machine.has_node(POLE_TOP_STATE):
		for to_state in POLE_TOP_EXIT_STATES:
			if machine.has_node(to_state):
				_ensure_transition(machine, POLE_TOP_STATE, to_state, out_of_pole_top_blend_time)

func _get_pole_top_state_name() -> String:
	var machine := animation_tree.tree_root as AnimationNodeStateMachine
	if machine and not machine.has_node(POLE_TOP_STATE):
		return POLE_TOP_FALLBACK_STATE
	return POLE_TOP_STATE

func _get_pole_state_name() -> String:
	var machine := animation_tree.tree_root as AnimationNodeStateMachine
	if machine and not machine.has_node(POLE_STATE):
		return _get_wall_climb_state_name()
	return POLE_STATE


func _apply_pole_time_scale() -> void:
	var param: String = _wall_run_time_scale_params.get(POLE_STATE, "")
	if param.is_empty():
		return
	animation_tree.set(param, lerpf(pole_idle_time_scale, 1.0, player.pole.get_motion_ratio()))

func play_launch() -> void:
	if not animation_tree or not anim_playback:
		return

	current_anim_state = AnimState.JUMP
	was_sliding = false
	land_anim_active = false
	landing_timer = 0.0

	_travel_if_present("Jump")

func force_idle() -> void:

	current_anim_state = AnimState.IDLE

	smoothed_locomotion_speed = 0.0

	current_wall_run_lean = 0.0

	was_sliding = false

	if animation_tree and anim_playback:

		_travel_if_present(
			"BlendSpace1D"
		)

		animation_tree.set(
			LOCOMOTION_BLEND_PARAM,
			0.0
		)
