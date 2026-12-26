class_name PlayerSlide
extends PlayerMovementModule

## Minimum speed a slide starts at. Entering below this gives you a small boost.
var speed: float = 20.0
## The slide finishes when its speed drops below this.
var end_speed: float = 3.0
## When a slide on level/uphill ground drops below this speed it ends into a crouch.
var crouch_speed_threshold: float = 4.0
var acceleration: float = 40.0
var jump_speed: float = 10.0
var jump_height: float = 4.3
var jump_rise_time: float = 0.45
var jump_fall_time: float = 0.44
var jump_air_control: float = 0.1
var max_speed: float = 35.0
var slope_acceleration: float = 14.0
var slope_min_angle_deg: float = 8.0
var slope_full_angle_deg: float = 35.0
var floor_max_angle_deg: float = 75.0
var floor_snap_length: float = 0.5
var air_grace: float = 0.3
var from_steep_slopes: bool = true

## Planar speed needed to start a slide on the flat while holding Slide.
var min_enter_speed: float = 4.0
## On a slope you can start sliding at any speed, as long as you are heading
## downhill. 1 = straight downhill only, 0 = any direction along the slope.
var slope_entry_alignment: float = 0.3

## Seconds of near-frictionless sliding. The clock only runs while you are NOT
## going downhill, so slopes keep the slide in its free phase.
var free_time: float = 0.5
## Speed decay per second during the free phase (exponential).
var free_friction: float = 0.2
## Speed decay per second after the free phase.
var late_friction: float = 2.0

## Going downhill removes friction entirely once (steepness x alignment) reaches this value.
## Lower = even gentle slopes keep your speed; it fades in smoothly below it.
var downhill_free_threshold: float = 0.2

## How fast (rad/s) the slide direction can curve toward your move input. 0 = locked straight.
var steer_rate: float = 1.2

## Seconds of "slide time" added each time a slide ends. Sliding again soon after
## starts with the friction clock already running, so spamming Slide can't
## keep your speed up.
var reslide_penalty: float = 0.25
## Seconds of slide time shed per second spent out of a slide.
var heat_cooldown_rate: float = 0.5
## The start boost (up to `speed`) only applies when the slide time is at or below this.
var boost_heat_limit: float = 0.1
## The slide-jump speed floor (`jump_speed`) only applies at or below this.
var jump_floor_heat_limit: float = 0.6

const JUMP_GRACE := 0.15
const MIN_SPEED := 1.0
const MIN_HEADING_SPEED := 0.5
const UPHILL_ALIGNMENT := -0.1
const STEEP_UPHILL_LIMIT := -0.2
const STEEP_SLOPE_PUSH_THRESHOLD := 0.3
const STEEP_SLOPE_CLEARANCE := 0.25
const SLOPE_PROBE_DEPTH := 0.1
const SLOPE_PROBE_SPACING := 0.15
const SLOPE_PROBE_MATCH := 0.95

var is_active := false
var from_dive := false
var timer: float = 0.0
var direction: Vector3 = Vector3.ZERO
var jump_grace_timer: float = 0.0
var current_speed: float = 0.0
var elapsed: float = 0.0
var air_time: float = 0.0
var last_downhill: float = 0.0
## How aligned the slide is with the downhill direction (-1 = straight uphill). 0 on the flat.
var last_alignment: float = 0.0
## Slide time carried between slides (see Re-slide Fatigue).
var heat: float = 0.0

## True while Slide is held in the air (or just after landing), so the slide
## starts the moment you touch down.
var buffered := false

var default_floor_max_angle: float = 0.785398
var default_floor_snap_length: float = 0.1

var _air_velocity: Vector3 = Vector3.ZERO


func setup(target: Player) -> void:
	super(target)
	default_floor_max_angle = player.floor_max_angle
	default_floor_snap_length = player.floor_snap_length


# --------------------------------------------------------------------------
# Starting
# --------------------------------------------------------------------------

func _can_slide_now() -> bool:
	return not (
		player.movement_locked
		or player.is_ots_mode
		or player.slam.is_active
		or player.hover.is_active
		or player.ledge.is_active()
		or player.pole.is_active
		or player.wall.state != PlayerWallMovement.WallState.NONE
	)


## Works out whether a slide could start right now. Returns {} if not, or
## {"direction": Vector3, "speed": float}.
##
## Slides start when you are moving fast enough, OR heading downhill on a slope
## at any speed. If you drop onto a slope with no direction at all, you slide
## straight downhill.
func _evaluate_entry() -> Dictionary:
	if not player.is_on_floor():
		return {}

	var up: Vector3 = player.up_direction
	var entry_velocity: Vector3 = player.velocity.slide(up)

	# Landing kills fall speed before this runs, so use what we had just before.
	if buffered:
		var air_planar: Vector3 = _air_velocity.slide(up)
		if air_planar.length() > entry_velocity.length():
			entry_velocity = air_planar

	var entry_speed: float = entry_velocity.length()
	var heading: Vector3 = entry_velocity
	if entry_speed < MIN_HEADING_SPEED:
		heading = player.get_input_direction()

	var floor_normal: Vector3 = player.get_floor_normal()
	var angle: float = acos(clampf(floor_normal.dot(up), -1.0, 1.0))
	var downhill: Vector3 = floor_normal.slide(up)
	var on_slope: bool = (
		angle >= deg_to_rad(slope_min_angle_deg)
		and downhill.length_squared() > 0.0001
	)

	if on_slope:
		downhill = downhill.normalized()
		if heading.length_squared() < 0.0001 and buffered:
			heading = downhill

	if heading.length_squared() < 0.0001:
		return {}
	heading = heading.normalized()

	var fast_enough: bool = entry_speed >= min_enter_speed
	var heading_downhill: bool = on_slope and heading.dot(downhill) >= slope_entry_alignment
	if not fast_enough and not heading_downhill:
		return {}

	# Sliding into a slope (heading uphill) never earns the start boost.
	var uphill: bool = on_slope and heading.dot(downhill) < UPHILL_ALIGNMENT

	return {"direction": heading, "speed": entry_speed, "uphill": uphill}


func can_start() -> bool:
	return not is_active and _can_slide_now() and not _evaluate_entry().is_empty()


func start() -> void:
	var entry: Dictionary = _evaluate_entry()
	if entry.is_empty():
		return

	begin(entry["direction"], entry["speed"], _boost_ready() and not entry["uphill"])


func _boost_ready() -> bool:
	return heat <= boost_heat_limit


func begin(new_direction: Vector3, entry_speed: float = 0.0, allow_boost: bool = true) -> void:
	# Sliding from a crouch (e.g. you started going downhill): the slide takes over.
	if player.is_crouching:
		player._end_crouch(false)

	direction = new_direction
	is_active = true
	from_dive = false
	buffered = false
	timer = heat
	var start_speed: float = entry_speed
	if allow_boost:
		start_speed = maxf(start_speed, speed)
	current_speed = clampf(start_speed, 0.0, maxf(max_speed, entry_speed))
	elapsed = 0.0
	air_time = 0.0
	last_downhill = 0.0
	last_alignment = 0.0
	jump_grace_timer = 0.0
	player.landing_brake_timer = 0.0
	player.refresh_collision()


func end(allow_jump_grace: bool) -> void:
	if is_active:
		heat = timer + reslide_penalty
	is_active = false
	timer = 0.0
	jump_grace_timer = JUMP_GRACE if allow_jump_grace else 0.0
	player.refresh_collision()


func cancel() -> void:
	if is_active:
		heat = timer
	is_active = false
	buffered = false
	timer = 0.0
	jump_grace_timer = 0.0
	player.refresh_collision()


func finish(allow_jump_grace: bool) -> void:
	# Still holding crouch/slide when the slide runs out: settle into a crouch.
	var stay_low: bool = (
		player.is_on_floor()
		and InputMap.has_action(Player.CROUCH_ACTION)
		and player.crouch_slide_held()
	)

	if stay_low:
		player.is_running = false
		player.run_timer = 0.0
		player.start_crouch()

	end(allow_jump_grace)


# --------------------------------------------------------------------------
# Floor settings / steep slopes
# --------------------------------------------------------------------------

func apply_floor_settings() -> void:
	if is_active:
		player.floor_max_angle = maxf(default_floor_max_angle, deg_to_rad(floor_max_angle_deg))
		player.floor_snap_length = maxf(default_floor_snap_length, floor_snap_length)
	else:
		player.floor_max_angle = default_floor_max_angle
		player.floor_snap_length = default_floor_snap_length


func is_climbing_steep_slope() -> bool:
	if not player.is_on_floor():
		return false

	var floor_normal: Vector3 = player.get_floor_normal()
	var angle: float = acos(clampf(floor_normal.dot(player.up_direction), -1.0, 1.0))
	if angle <= default_floor_max_angle:
		return false

	var downhill: Vector3 = floor_normal.slide(player.up_direction)
	if downhill.length_squared() < 0.0001:
		return false

	return direction.dot(downhill.normalized()) < STEEP_UPHILL_LIMIT


func steer_in_crawlspace() -> void:
	var input_direction: Vector3 = player.get_input_direction()
	if input_direction.length_squared() < 0.0001:
		return

	direction = input_direction
	elapsed = 0.0


func get_slope_surface_normal(collision: KinematicCollision3D) -> Vector3:
	var space: PhysicsDirectSpaceState3D = player.get_world_3d().direct_space_state
	if not space:
		return Vector3.ZERO

	var contact: Vector3 = collision.get_position()
	var contact_normal: Vector3 = collision.get_normal()

	var up_slope: Vector3 = player.up_direction.slide(contact_normal)
	if up_slope.length_squared() < 0.0001:
		return Vector3.ZERO
	up_slope = up_slope.normalized()

	var samples: Array[Vector3] = [contact, contact + up_slope * SLOPE_PROBE_SPACING]
	var face_normal: Vector3 = Vector3.ZERO

	for point in samples:
		var query := PhysicsRayQueryParameters3D.create(
			point + contact_normal * SLOPE_PROBE_DEPTH,
			point - contact_normal * SLOPE_PROBE_DEPTH,
			player.collision_mask,
			[player.get_rid()]
		)
		var hit: Dictionary = space.intersect_ray(query)
		if hit.is_empty():
			return Vector3.ZERO

		var hit_normal: Vector3 = hit["normal"]
		if face_normal == Vector3.ZERO:
			face_normal = hit_normal
		elif hit_normal.dot(face_normal) < SLOPE_PROBE_MATCH:
			return Vector3.ZERO

	return face_normal


func try_steep_slope_slide() -> void:
	if not from_steep_slopes:
		return

	if is_active or player.movement_locked or player.is_ots_mode:
		return

	if player.wall.state != PlayerWallMovement.WallState.NONE:
		return

	if player.jump_phase == Player.JumpPhase.RISING:
		return

	var input_direction: Vector3 = player.get_input_direction()
	var needs_push: bool = player.is_on_floor()
	if needs_push and input_direction.length_squared() < 0.0001:
		return

	var steepest_walkable: float = default_floor_max_angle
	var steepest_gripped: float = deg_to_rad(floor_max_angle_deg)

	for i in player.get_slide_collision_count():
		var collision: KinematicCollision3D = player.get_slide_collision(i)
		var contact_normal: Vector3 = collision.get_normal()
		var contact_angle: float = acos(clampf(contact_normal.dot(player.up_direction), -1.0, 1.0))

		if contact_angle <= steepest_walkable or contact_angle > steepest_gripped:
			continue

		var normal: Vector3 = get_slope_surface_normal(collision)
		if normal == Vector3.ZERO:
			continue

		var angle: float = acos(clampf(normal.dot(player.up_direction), -1.0, 1.0))
		if angle <= steepest_walkable or angle > steepest_gripped:
			continue

		var contact_height: float = (collision.get_position() - player.global_position).dot(player.up_direction)
		if contact_height > Player.NORMAL_COLLISION_HEIGHT * 0.5:
			continue

		var downhill: Vector3 = normal.slide(player.up_direction)
		if downhill.length_squared() < 0.0001:
			continue
		downhill = downhill.normalized()

		if needs_push and input_direction.dot(downhill) > -STEEP_SLOPE_PUSH_THRESHOLD:
			continue

		if player.test_move(player.global_transform, downhill * STEEP_SLOPE_CLEARANCE):
			continue

		begin(downhill)
		return


# --------------------------------------------------------------------------
# Per-frame update
# --------------------------------------------------------------------------

func update(delta: float) -> void:
	jump_grace_timer = maxf(jump_grace_timer - delta, 0.0)

	if not is_active:
		heat = maxf(heat - heat_cooldown_rate * delta, 0.0)

	var held: bool = player.crouch_slide_held()
	var on_floor: bool = player.is_on_floor()

	if not on_floor:
		_air_velocity = player.velocity

	if not is_active:
		# Slide held in the air: start sliding as soon as you touch down.
		if not held:
			buffered = false
		elif not on_floor:
			buffered = true

		if held and on_floor and _can_slide_now():
			var entry: Dictionary = _evaluate_entry()
			if not entry.is_empty():
				begin(entry["direction"], entry["speed"], _boost_ready() and not entry["uphill"])

		if not is_active:
			if on_floor:
				buffered = false
			return

	elapsed += delta

	if on_floor:
		air_time = 0.0
	else:
		air_time += delta

	var lost_ground: bool = air_time > air_grace
	if player.movement_locked or lost_ground:
		end(false)
		return

	if not on_floor:
		player.coyote_timer = maxf(player.coyote_timer, delta)

	var released: bool = not held
	# Going downhill the slide keeps feeding itself, so only the low end_speed applies there.
	var slow_limit: float = end_speed
	if get_downhill_factor() <= 0.01:
		slow_limit = maxf(end_speed, crouch_speed_threshold)
	var too_slow: bool = current_speed < slow_limit
	var blocked: bool = (
		(elapsed > 0.1 and player.get_planar_speed() < MIN_SPEED)
		or is_climbing_steep_slope()
	)

	if player.is_ots_mode or blocked or released or too_slow:
		if player.can_stand_up():
			if player.is_ots_mode:
				end(false)
			elif blocked:
				finish(false)
			else:
				finish(true)
			return

		# No room to stand: keep crawling instead of popping up.
		if blocked:
			steer_in_crawlspace()

	var downhill: float = get_downhill_factor()

	if on_floor:
		last_downhill = downhill
		last_alignment = get_slope_alignment()
	else:
		downhill = last_downhill

	_steer(delta)

	# 0 = no help from the slope, 1 = clearly going downhill.
	var slope_support: float = clampf(downhill / downhill_free_threshold, 0.0, 1.0)

	if downhill > 0.0:
		# Gravity feeds the slide on the way down.
		current_speed = minf(
			current_speed + slope_acceleration * downhill * player.get_speed_gain_scale(current_speed) * delta,
			maxf(max_speed, current_speed)
		)

	if slope_support < 1.0:
		# The friction clock only runs while the slope is not carrying you.
		timer += delta * (1.0 - slope_support)

	heat = timer

	# Going downhill removes friction completely, so the same slope always speeds you up
	# no matter how long you have been sliding.
	var friction: float = late_friction if timer >= free_time else free_friction
	current_speed *= exp(-friction * (1.0 - slope_support) * delta)

	if not player.can_stand_up():
		current_speed = maxf(current_speed, end_speed)


func _steer(delta: float) -> void:
	if steer_rate <= 0.0 or not player.is_on_floor():
		return

	var input_direction: Vector3 = player.get_input_direction()
	if input_direction.length_squared() < 0.01:
		return

	input_direction = input_direction.slide(player.up_direction).normalized()
	var flat_direction: Vector3 = direction.slide(player.up_direction).normalized()
	# Steer toward the input, but never do a U-turn.
	if flat_direction.dot(input_direction) < -0.2:
		return

	var angle: float = flat_direction.angle_to(input_direction)
	if angle < 0.0001:
		return

	var side: float = signf(flat_direction.cross(input_direction).dot(player.up_direction))
	direction = flat_direction.rotated(player.up_direction, side * minf(angle, steer_rate * delta))


func get_speed() -> float:
	return current_speed


func get_jump_launch() -> Vector3:
	var floor_speed: float = 0.0
	if heat <= jump_floor_heat_limit and last_alignment >= UPHILL_ALIGNMENT:
		floor_speed = jump_speed
	return direction * maxf(floor_speed, current_speed)


func get_target_motion() -> Dictionary:
	return {
		"target_velocity": direction * current_speed,
		"target_forward": direction
	}


## Alignment (-1..1) between the slide direction and the downhill direction of the
## floor, 0 on the flat or in the air.
func get_slope_alignment() -> float:
	if not player.is_on_floor():
		return last_alignment

	var floor_normal: Vector3 = player.get_floor_normal()
	var angle: float = acos(clampf(floor_normal.dot(player.up_direction), -1.0, 1.0))
	if angle < deg_to_rad(slope_min_angle_deg):
		return 0.0

	var downhill: Vector3 = floor_normal.slide(player.up_direction)
	if downhill.length_squared() < 0.0001:
		return 0.0

	return direction.dot(downhill.normalized())


func get_downhill_factor() -> float:
	if not player.is_on_floor():
		return 0.0

	var floor_normal: Vector3 = player.get_floor_normal()
	var angle: float = acos(clampf(floor_normal.dot(player.up_direction), -1.0, 1.0))

	if angle < deg_to_rad(slope_min_angle_deg):
		return 0.0

	var downhill: Vector3 = floor_normal.slide(player.up_direction)
	if downhill.length_squared() < 0.0001:
		return 0.0

	var alignment: float = direction.dot(downhill.normalized())
	if alignment <= 0.0:
		return 0.0

	var steepness: float = clampf(
		angle / maxf(deg_to_rad(slope_full_angle_deg), 0.001),
		0.0,
		1.0
	)
	return steepness * alignment
