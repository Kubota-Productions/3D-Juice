class_name PlayerWallMovement
extends PlayerMovementModule

enum WallState { NONE, RUNNING, SLIDING, CLIMBING }

@export_group("Wall Movement")
@export var check_distance: float = 1.2
@export var run_speed: float = 6.0
@export var run_min_speed: float = 4.0
@export var run_entry_speed_bonus: float = 5.0
@export var slide_speed: float = 2.0
@export var slide_turn_speed: float = 16.0
@export var jump_away_speed: float = 6.5
@export var jump_air_control: float = 2
@export var regrab_delay: float = 0.25

@export_group("Wall Run Placement")
@export var run_wall_gap: float = 0.03
@export var run_attach_gain: float = 12.0
@export var run_attach_max_speed: float = 8.0
@export_flags_3d_physics var wall_detection_mask: int = 1

const RUN_MAX_APPROACH := 0.64
const SLIDE_MIN_APPROACH := 0.3
const STICK_SPEED := 5.0
const RUN_ACCELERATION := 40.0
const VERTICAL_ACCELERATION := 30.0

var state: WallState = WallState.NONE
var is_wall_running := false
var is_wall_sliding := false
var is_wall_climbing := false
var side: int = 0
var wall_normal: Vector3 = Vector3.ZERO
var run_direction: Vector3 = Vector3.ZERO
var current_run_speed: float = 0.0
var lockout_timer: float = 0.0
var gap: float = 0.0


func update(delta: float) -> void:

	lockout_timer = maxf(lockout_timer - delta, 0.0)

	if player.is_on_floor() or player.movement_locked or player.is_ots_mode:
		end_wall_movement(false)
		return

	match state:
		WallState.RUNNING:
			update_run(delta)
		WallState.SLIDING:
			update_slide()
		WallState.NONE:
			if lockout_timer <= 0.0 and not player.slam.is_active and not try_start_run():
				try_start_slide()


func try_start_run() -> bool:
	if not player.is_running:
		return false

	var planar: Vector3 = player.velocity.slide(player.up_direction)
	if planar.length() < run_min_speed:
		return false

	# Use camera direction for wall approach detection.
	var camera: Camera3D = player.get_node("SpringArm3D/Cameraoffset/Camera3D")
	var camera_forward: Vector3 = -camera.global_transform.basis.z
	camera_forward = camera_forward.slide(player.up_direction).normalized()
	var camera_right: Vector3 = camera_forward.cross(player.up_direction).normalized()

	var center: Vector3 = player.get_body_center()
	var best: Dictionary = {}
	var best_distance: float = INF

	var candidates: Array[Dictionary] = [
		probe_wall(camera_forward),
		probe_wall(camera_right),
		probe_wall(-camera_right)
	]

	for hit in candidates:
		if hit.is_empty():
			continue

		var normal: Vector3 = hit["normal"]

		# Check the camera angle against the wall.
		if absf(camera_forward.dot(normal)) > RUN_MAX_APPROACH:
			continue

		var distance: float = center.distance_to(hit["position"])
		if distance < best_distance:
			best = hit
			best_distance = distance

	if best.is_empty():
		return false

	var best_normal: Vector3 = best["normal"]

	# Keep movement direction based on player momentum.
	var along: Vector3 = planar.normalized().slide(best_normal)
	if along.length_squared() < 0.0001:
		return false

	set_state(WallState.RUNNING)
	player.velocity = player.velocity.slide(player.up_direction)
	wall_normal = best_normal
	gap = measure_wall_gap(best)
	run_direction = along.normalized()

	var parallel_factor: float = clampf(along.length() / planar.length(), 0.0, 1.0)
	var entry_boost: float = run_entry_speed_bonus * parallel_factor
	current_run_speed = along.length() + entry_boost

	update_side()
	player.jump_phase = Player.JumpPhase.NONE
	player.jump_phase_timer = 0.0

	return true


func try_start_slide() -> void:
	if player.velocity.dot(player.up_direction) > 0.5:
		return

	var input_dir: Vector3 = player.get_input_direction()
	if input_dir.length_squared() == 0.0:
		return

	var hit: Dictionary = probe_wall(input_dir)
	if hit.is_empty():
		return

	var normal: Vector3 = hit["normal"]
	if -input_dir.dot(normal) < SLIDE_MIN_APPROACH:
		return

	if not player.try_spend_stamina(player.wall_slide_cost):
		return

	set_state(WallState.SLIDING)
	wall_normal = normal
	player.jump_phase = Player.JumpPhase.NONE
	player.jump_phase_timer = 0.0


func update_run(_delta: float) -> void:
	var hit: Dictionary = probe_wall(-wall_normal)

	var keep_going: bool = (
		player.is_running
		and not hit.is_empty()
		and player.get_planar_speed() >= run_min_speed * 0.5
	)
	if not keep_going:
		end_wall_movement(true)
		return

	wall_normal = hit["normal"]
	gap = measure_wall_gap(hit)
	# Prevent gravity or inherited vertical velocity from carrying the player down the wall.
	player.velocity = player.velocity.slide(player.up_direction)

	var along: Vector3 = run_direction.slide(wall_normal)
	if along.length_squared() < 0.0001:
		end_wall_movement(true)
		return

	run_direction = along.normalized()
	# Track the actual tangential velocity so momentum can carry through the run
	# instead of being pulled back toward the fixed run_speed setting.
	var tangential_speed: float = player.velocity.slide(player.up_direction).slide(wall_normal).length()
	current_run_speed = maxf(current_run_speed, tangential_speed)
	update_side()


func update_slide() -> void:
	var hit: Dictionary = probe_wall(-wall_normal)
	var pressing_in: bool = player.get_input_direction().dot(-wall_normal) > SLIDE_MIN_APPROACH

	if hit.is_empty() or not pressing_in:
		end_wall_movement(false)
		return

	wall_normal = hit["normal"]

func try_handle_jump() -> bool:
	if state != WallState.NONE:
		# Wall kick costs stamina; without it you just stay on the wall.
		if not player.try_spend_stamina(player.wall_kick_cost):
			player.jump_buffer_timer = 0.0
			return true

		start_wall_jump()
		return true

	return false


func start_wall_jump() -> void:
	kick_off(wall_normal)

func kick_off(normal: Vector3) -> void:
	# Redirect the jump away from the wall while retaining the player's
	# current horizontal speed. Keep half of the along-wall component when
	# choosing the launch direction, then restore the original speed magnitude.
	var away_from_wall: Vector3 = normal.slide(player.up_direction).normalized()
	var original_planar: Vector3 = player.velocity.slide(player.up_direction)
	var original_along_wall: Vector3 = original_planar.slide(normal)
	# Use the wall-run's stored speed too, because the movement target may be
	# replacing the raw velocity each physics frame.
	var preserved_speed: float = maxf(original_planar.length(), current_run_speed)
	var launch_direction: Vector3 = (
		away_from_wall * jump_away_speed + original_along_wall.normalized() * 0.5
	).normalized()
	if launch_direction.length_squared() < 0.0001:
		launch_direction = away_from_wall
	var launch: Vector3 = launch_direction * preserved_speed
	player.start_jump(Player.JumpKind.WALL, launch)

	end_wall_movement(false)
	lockout_timer = regrab_delay
	player.jump_buffer_timer = 0.0
	player.jumps_used = 1

	# Face directly away from the wall (perpendicular to its surface) on every wall kick.
	if away_from_wall.length_squared() > 0.0001:
		player.model_yaw_basis = Basis.looking_at(away_from_wall, player.up_direction)

	if player.animation_controller:
		player.animation_controller.play_wall_kick()


func end_wall_movement(with_regrab_delay: bool) -> void:
	if state == WallState.NONE:
		return

	set_state(WallState.NONE)
	side = 0

	if with_regrab_delay:
		lockout_timer = regrab_delay


func set_state(new_state: WallState) -> void:
	state = new_state
	is_wall_running = new_state == WallState.RUNNING
	is_wall_sliding = new_state == WallState.SLIDING
	is_wall_climbing = new_state == WallState.CLIMBING


func begin_climb(normal: Vector3) -> void:
	set_state(WallState.CLIMBING)
	wall_normal = normal
	side = 0


func update_side() -> void:
	var right: Vector3 = run_direction.cross(player.up_direction)
	side = 1 if right.dot(-wall_normal) > 0.0 else -1


func apply_gravity(delta: float) -> bool:
	match state:
		WallState.RUNNING:
			player.add_acceleration(Player.acceleration_toward(
				(player.velocity + player.pending_acceleration * delta).project(player.up_direction),
				Vector3.ZERO,
				VERTICAL_ACCELERATION,
				delta
			))
			return true

		WallState.SLIDING:
			player.add_acceleration(Player.acceleration_toward(
				player.velocity.project(player.up_direction),
				-player.up_direction * slide_speed,
				VERTICAL_ACCELERATION,
				delta
			))
			return true

	return false


func get_target_motion() -> Dictionary:
	if is_wall_running:
		return {
			"target_velocity": run_direction * current_run_speed - wall_normal * get_stick_speed(),
			"target_forward": run_direction
		}

	return {}


func update_facing(delta: float) -> void:
	if is_wall_sliding or is_wall_climbing:
		face_wall(delta, wall_normal, slide_turn_speed)


func face_wall(delta: float, normal: Vector3, turn_speed: float) -> void:
	var toward_wall: Vector3 = (-normal).slide(player.up_direction)
	if toward_wall.length_squared() < 0.0001:
		return

	var target_basis := Basis.looking_at(toward_wall.normalized(), player.up_direction)
	player.model_yaw_basis = Basis(
		player.model_yaw_basis
		.get_rotation_quaternion()
		.slerp(
			target_basis.get_rotation_quaternion(),
			clampf(turn_speed * delta, 0.0, 1.0)
		)
	)


func probe_wall(direction: Vector3) -> Dictionary:
	var center: Vector3 = player.get_body_center()
	var space_state = player.get_world_3d().direct_space_state

	var offsets: Array[float] = [
	0.0,
	player.get_capsule_radius() * 0.5,
	-player.get_capsule_radius() * 0.5,
	player.get_capsule_radius(),
	-player.get_capsule_radius(),
	player.get_capsule_radius() * 1.5,
	-player.get_capsule_radius() * 1.5,
	player.get_capsule_radius() * 2.0,
	-player.get_capsule_radius() * 2.0
	]

	for offset in offsets:
		var from: Vector3 = center + player.up_direction * offset

		var query := PhysicsRayQueryParameters3D.create(
			from,
			from + direction.normalized() * check_distance,
			player.collision_mask,
			[player.get_rid()]
		)

		var hit: Dictionary = space_state.intersect_ray(query)

		if hit.is_empty():
			continue

		var collider: Object = hit["collider"]

		if collider is CharacterBody3D or collider is RigidBody3D:
			if player.has_pole and player.pole.is_pole_collider(collider):
				continue

		var surface_normal: Vector3 = hit["normal"]
		var flat: Vector3 = surface_normal.slide(player.up_direction)

		if absf(surface_normal.dot(player.up_direction)) > 0.3:
			continue

		if flat.length_squared() < 0.0001:
			continue

		hit["normal"] = flat.normalized()
		return hit

	return {}


func measure_wall_gap(hit: Dictionary) -> float:
	var hit_position: Vector3 = hit["position"]
	var normal: Vector3 = hit["normal"]
	var distance: float = (player.get_body_center() - hit_position).dot(normal)
	return maxf(distance - player.get_capsule_radius() - run_wall_gap, 0.0)


func get_stick_speed() -> float:
	return STICK_SPEED + minf(gap * run_attach_gain, run_attach_max_speed)
