class_name PlayerWallMovement
extends PlayerMovementModule

enum WallState { NONE, RUNNING, SLIDING, CLIMBING }

var check_distance: float = 1.0
var run_speed: float = 6.0
var run_min_speed: float = 4.0
## Minimum planar speed needed to START a wall run.
var run_entry_min_speed: float = 10.0
var run_entry_speed_bonus: float = 0.5
var slide_speed: float = 1.0
var slide_turn_speed: float = 16.0
var jump_away_speed: float = 6.5
## Angle (degrees) off the wall that your speed is pointed in when you jump off a wall run.
var kick_angle_deg: float = 45.0
var jump_air_control: float = 2
var regrab_delay: float = 0.1

## How close (beyond the capsule radius) a wall ahead must be to switch onto it.
var corner_trigger_distance: float = 0.45
## After switching walls, how long before another switch can trigger.
var corner_cooldown_time: float = 0.35
## Bends sharper than this cost wall_corner_cost stamina; gentler ones are free.
var corner_free_angle_deg: float = 30.0

var run_wall_gap: float = 0.03
var run_attach_gain: float = 12.0
var run_attach_max_speed: float = 8.0
@export_flags_3d_physics var wall_detection_mask: int = 1

const RUN_MAX_APPROACH := 0.64
const SLIDE_MIN_APPROACH := 0.3
const STICK_SPEED := 5.0
const RUN_ACCELERATION := 40.0
const VERTICAL_ACCELERATION := 30.0
const WALL_SIDE_INPUT_MIN := 0.3
## The wall ahead must face the run direction at least this much (dot with -run_direction).
const CORNER_MIN_APPROACH := 0.08
## Ignore walls that are nearly flat with the current one.
const CORNER_SAME_WALL := 0.995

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
var corner_cooldown: float = 0.0
var _corner_denied := false


func update(delta: float) -> void:

	lockout_timer = maxf(lockout_timer - delta, 0.0)
	corner_cooldown = maxf(corner_cooldown - delta, 0.0)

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
	var planar: Vector3 = player.velocity.slide(player.up_direction)
	if planar.length() < run_entry_min_speed:
		return false

	# No stamina, no wall run.
	if not player.has_stamina(0.01):
		return false

	# Wall runs start automatically: look for a wall ahead of / beside the direction of travel.
	var travel_forward: Vector3 = planar.normalized()
	var travel_right: Vector3 = travel_forward.cross(player.up_direction).normalized()

	var center: Vector3 = player.get_body_center()
	var best: Dictionary = {}
	var best_distance: float = INF

	var candidates: Array[Dictionary] = [
		probe_wall(travel_forward),
		probe_wall(travel_right),
		probe_wall(-travel_right)
	]

	for hit in candidates:
		if hit.is_empty():
			continue

		var normal: Vector3 = hit["normal"]

		# Only shallow hits start a wall run; head-on hits do not.
		if absf(travel_forward.dot(normal)) > RUN_MAX_APPROACH:
			continue

		var distance: float = center.distance_to(hit["position"])
		if distance < best_distance:
			best = hit
			best_distance = distance

	if best.is_empty():
		return false

	var best_normal: Vector3 = best["normal"]

	# Keep movement direction based on player momentum.
	var planar_speed: float = planar.length()
	var along: Vector3 = planar.slide(best_normal)
	if along.length_squared() < 0.0001:
		return false

	# The wall must be on the side you are pressing: A for a left wall, D for a right wall.
	# Anything else just puts you into a wall slide.
	var wall_side: float = 1.0 if along.normalized().cross(player.up_direction).dot(-best_normal) > 0.0 else -1.0
	if player.move_input.x * wall_side < WALL_SIDE_INPUT_MIN:
		return _begin_slide(best_normal)

	set_state(WallState.RUNNING)
	player.velocity = player.velocity.slide(player.up_direction)
	wall_normal = best_normal
	gap = measure_wall_gap(best)
	run_direction = along.normalized()

	# Redirect the full incoming speed along the wall (no loss from the approach angle),
	# then add the entry bonus scaled by how parallel the approach was.
	var parallel_factor: float = clampf(along.length() / planar_speed, 0.0, 1.0)
	var entry_boost: float = run_entry_speed_bonus * parallel_factor * player.get_speed_gain_scale(planar_speed)
	current_run_speed = planar_speed + entry_boost
	player.velocity = run_direction * current_run_speed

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

	_begin_slide(normal)


func _begin_slide(normal: Vector3) -> bool:
	if not player.try_spend_stamina(player.wall_slide_cost):
		return false

	set_state(WallState.SLIDING)
	wall_normal = normal
	player.jump_phase = Player.JumpPhase.NONE
	player.jump_phase_timer = 0.0
	return true


## Running into a wall ahead while wall running: switch onto that wall instead of
## stalling against it. Costs stamina (Player.wall_corner_cost).
func try_corner_transition() -> bool:
	if corner_cooldown > 0.0:
		return false

	var up: Vector3 = player.up_direction

	# Look straight ahead and diagonally into the wall we are on, so bends that turn
	# only a little toward us are noticed as well as sharp corners.
	var directions: Array[Vector3] = [
		run_direction,
		(run_direction - wall_normal).normalized()
	]

	var hit: Dictionary = {}
	var best_ahead: float = INF
	for probe_direction in directions:
		var candidate: Dictionary = probe_wall(probe_direction)
		if candidate.is_empty():
			continue

		var candidate_normal: Vector3 = candidate["normal"]

		# Must be a different wall, and one that actually faces our path.
		if candidate_normal.dot(wall_normal) > CORNER_SAME_WALL:
			continue
		if run_direction.dot(candidate_normal) > -CORNER_MIN_APPROACH:
			continue

		var candidate_position: Vector3 = candidate["position"]
		var ahead: float = (candidate_position - player.get_body_center()).slide(up).dot(run_direction)
		if ahead > player.get_capsule_radius() + corner_trigger_distance:
			continue

		if ahead < best_ahead:
			best_ahead = ahead
			hit = candidate

	if hit.is_empty():
		_corner_denied = false
		return false

	var new_normal: Vector3 = hit["normal"]

	# Gentle bends are free; sharp corners cost stamina.
	var sharp: bool = new_normal.dot(wall_normal) < cos(deg_to_rad(corner_free_angle_deg))
	if sharp:
		if not player.has_stamina(player.wall_corner_cost):
			# Can't afford the corner: let go instead of grinding into the wall.
			if not _corner_denied:
				_corner_denied = true
				player.stamina_denied.emit()
			end_wall_movement(true)
			return true

		player.try_spend_stamina(player.wall_corner_cost)
	_corner_denied = false

	# New run direction: along the new wall, away from the one we just left.
	var along_new: Vector3 = new_normal.cross(up)
	if along_new.dot(wall_normal) < 0.0:
		along_new = -along_new

	wall_normal = new_normal
	run_direction = along_new.normalized()
	gap = measure_wall_gap(hit)
	update_side()

	# Carry the run speed onto the new wall instead of stalling.
	player.velocity = run_direction * current_run_speed
	corner_cooldown = corner_cooldown_time
	return true


func update_run(delta: float) -> void:
	if try_corner_transition():
		return

	var hit: Dictionary = probe_wall(-wall_normal)

	# Keep wall running while a move direction is held.
	var keep_going: bool = (
		player.move_input.length_squared() > 0.0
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
		# Wall kick costs stamina, but you can always jump off; if you can't fully
		# afford it, whatever stamina is left is spent.
		if not player.try_spend_stamina(player.wall_kick_cost):
			player.add_stamina(-player.stamina)

		start_wall_jump()
		return true

	return false


func start_wall_jump() -> void:
	kick_off(wall_normal)

func kick_off(normal: Vector3) -> void:
	var away_from_wall: Vector3 = normal.slide(player.up_direction).normalized()
	var along: Vector3 = player.velocity.slide(player.up_direction).slide(normal)
	var launch: Vector3

	if state == WallState.RUNNING and along.length_squared() > 0.0001:
		# Kicking off a wall run turns your speed kick_angle_deg away from the wall.
		var angle: float = deg_to_rad(kick_angle_deg)
		var launch_speed: float = maxf(along.length(), jump_away_speed)
		launch = (along.normalized() * cos(angle) + away_from_wall * sin(angle)) * launch_speed
	else:
		# Wall slide: fixed push away from the wall plus whatever you had along it.
		launch = along + normal * jump_away_speed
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
