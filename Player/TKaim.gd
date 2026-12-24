extends FABRIK3D
class_name ArmPointIK

## Put this script on the CCDIK3D node that drives the right arm.
##
## Each frame it picks the power target the player could use right now
## (telekinesis objects, tk platforms, interactables, and the combat target
## while charging) and aims the IK target at it. The modifier's influence is
## faded in and out, the way a head look-at is, so the arm lifts when there is
## something to use a power on and relaxes back to the animation when there
## isn't.
##
## Reach distances and group names come from the player's own controllers, so
## the arm only points at things the powers can actually reach.

@export_group("IK")
## The Node3D your CCDIK3D uses as its target. If left empty the script tries
## to read it from the CCDIK3D's first setting.
@export var ik_target: Node3D
## First bone of the arm chain (the shoulder / upper arm). If left empty the
## script tries to read it from the CCDIK3D's first setting, and falls back to
## the body centre.
@export var shoulder_bone: StringName = &""
## How far from the shoulder the IK target sits along the aim direction. Keep
## it longer than the arm so the arm extends and points instead of curling up
## to touch the target.
@export var point_distance: float = 2.0

@export_group("Targeting")
## How far (degrees) from the camera's forward direction a target can be and
## still get pointed at. A target directly under the reticle always counts.
@export var view_cone_deg: float = 12.0
## Extra cone width for the target already being pointed at, so the arm
## doesn't flick between two nearby objects.
@export var sticky_bonus_deg: float = 5.0
## Targets further than this (degrees) from the way the character model faces
## are ignored, so the arm never has to cross or bend backwards through the body.
@export var body_angle_limit_deg: float = 120.0
## Objects bigger than this (metres) are pointed at where the reticle hits
## them rather than at their centre (platforms, big props).
@export var large_object_size: float = 3.0
@export var require_line_of_sight: bool = true
## Point at the head being charged while the combat button is held.
@export var include_combat_target: bool = true
@export_subgroup("Extra Groups")
## Any additional groups the arm should point at.
@export var extra_groups: Array[StringName] = []
@export var extra_group_reach: float = 10.0

@export_group("Blend")
@export_range(0.0, 1.0) var max_influence: float = 1.0
@export var blend_in_time: float = 0.12
@export var blend_out_time: float = 0.25
## Smoothing of the aim direction while pointing.
@export var aim_smoothing_time: float = 0.08
## Keeps pointing this long after the target is lost (stops flicker).
@export var lose_grace_time: float = 0.2

@export_group("Suppress While")
@export var suppress_on_ledge_or_pole: bool = true
@export var suppress_while_sliding: bool = true
@export var suppress_on_walls: bool = true
@export var suppress_while_slamming: bool = true

@export_group("Debug")
@export var debug_log: bool = false

var _player: Player
var _camera: Camera3D
var _tk: TelekinesisController
var _ih: InteractionHighlightController
var _combat: CombatController

var _shoulder_idx: int = -1
var _shoulder_resolved: bool = false
var _warned_no_player: bool = false
var _warned_no_target: bool = false

var _current_node: Node3D = null
var _goal_point: Vector3 = Vector3.ZERO
var _has_goal: bool = false
var _lost_time: float = 0.0
var _smoothed_dir: Vector3 = Vector3.ZERO

var _aim_cache: Dictionary = {}


func _ready() -> void:
	# Run on the same tick the skeleton updates its modifiers on.
	var skel: Skeleton3D = get_skeleton()
	var use_physics: bool = (
		skel != null
		and skel.modifier_callback_mode_process == Skeleton3D.MODIFIER_CALLBACK_MODE_PROCESS_PHYSICS
	)
	set_physics_process(use_physics)
	set_process(not use_physics)


func _process(delta: float) -> void:
	_update(delta)


func _physics_process(delta: float) -> void:
	_update(delta)


# --------------------------------------------------------------------------
# Main update
# --------------------------------------------------------------------------

func _update(delta: float) -> void:
	if not _resolve():
		return

	var free: bool = _arm_is_free()
	var found: Dictionary = _find_target() if free else {}

	if not found.is_empty():
		var node: Node3D = found["node"]
		if debug_log and node != _current_node:
			print("ArmPointIK: pointing at ", node.name)
		_current_node = node
		_goal_point = found["point"]
		_lost_time = 0.0
		_has_goal = true
	elif _has_goal:
		_lost_time += delta
		if not free or _lost_time > lose_grace_time:
			_has_goal = false
			_current_node = null
			if debug_log:
				print("ArmPointIK: released")
		elif is_instance_valid(_current_node):
			_goal_point = _aim_point(_current_node)

	var pointing: bool = _has_goal
	var target_influence: float = max_influence if pointing else 0.0
	var blend_time: float = blend_in_time if pointing else blend_out_time
	var blend_weight: float = 1.0 - exp(-delta / maxf(blend_time, 0.001))
	influence = lerpf(influence, target_influence, blend_weight)

	if not pointing and influence < 0.002:
		influence = 0.0
		_smoothed_dir = Vector3.ZERO
		return

	var origin: Vector3 = _get_shoulder_position()
	var to_goal: Vector3 = _goal_point - origin
	if to_goal.length_squared() > 0.0001:
		var desired: Vector3 = to_goal.normalized()
		if _smoothed_dir == Vector3.ZERO:
			_smoothed_dir = desired
		else:
			var aim_weight: float = 1.0 - exp(-delta / maxf(aim_smoothing_time, 0.001))
			_smoothed_dir = _smoothed_dir.slerp(desired, aim_weight).normalized()

	if _smoothed_dir != Vector3.ZERO:
		ik_target.global_position = origin + _smoothed_dir * point_distance


func _resolve() -> bool:
	if _player == null:
		var node: Node = get_parent()
		while node != null and not (node is Player):
			node = node.get_parent()
		_player = node as Player

		if _player == null:
			if not _warned_no_player:
				_warned_no_player = true
				push_warning("ArmPointIK: couldn't find a Player above this node -- arm pointing disabled.")
			return false

	_camera = _player.camera_3d
	_tk = _player.telekinesis_controller
	_ih = _player.interaction_highlight_controller
	_combat = _player.combat_controller

	if _camera == null:
		return false

	if ik_target == null:
		_resolve_ik_target()
	if ik_target == null:
		if not _warned_no_target:
			_warned_no_target = true
			push_warning("ArmPointIK: 'ik_target' isn't assigned and couldn't be read from the CCDIK3D -- assign the node your CCDIK3D targets.")
		return false

	if not _shoulder_resolved:
		_resolve_shoulder()

	return true


func _resolve_ik_target() -> void:
	if has_method("get_setting_count") and has_method("get_target_node"):
		if int(call("get_setting_count")) > 0:
			var path: NodePath = call("get_target_node", 0)
			if not path.is_empty():
				ik_target = get_node_or_null(path) as Node3D


func _resolve_shoulder() -> void:
	_shoulder_resolved = true

	var skel: Skeleton3D = get_skeleton()
	if skel == null:
		return

	var bone_name: String = String(shoulder_bone)
	if bone_name.is_empty() and has_method("get_setting_count") and has_method("get_root_bone_name"):
		if int(call("get_setting_count")) > 0:
			bone_name = String(call("get_root_bone_name", 0))

	if bone_name.is_empty():
		return

	_shoulder_idx = skel.find_bone(bone_name)
	if _shoulder_idx == -1:
		push_warning("ArmPointIK: shoulder bone '%s' not found -- aiming from the body centre instead." % bone_name)


func _get_shoulder_position() -> Vector3:
	var skel: Skeleton3D = get_skeleton()
	if skel != null and _shoulder_idx >= 0:
		return skel.global_transform * skel.get_bone_global_pose(_shoulder_idx).origin
	return _player.get_body_center()


func _arm_is_free() -> bool:
	var p: Player = _player

	if p.is_in_vehicle or p.movement_locked:
		return false
	if suppress_on_ledge_or_pole and (
		p.is_ledge_hanging or p.is_ledge_climbing or p.is_on_pole or p.is_pole_topping_out
	):
		return false
	if suppress_while_sliding and p.is_sliding:
		return false
	if suppress_on_walls and (p.is_wall_running or p.is_wall_sliding or p.is_wall_climbing):
		return false
	if suppress_while_slamming and p.is_slamming:
		return false

	return true


# --------------------------------------------------------------------------
# Target selection
# --------------------------------------------------------------------------

## Returns {"node": Node3D, "point": Vector3}, or {} when there's nothing to point at.
func _find_target() -> Dictionary:
	# 1. The head being charged takes priority.
	if include_combat_target and _combat != null and _combat.is_button_held:
		var head_ref: Variant = _combat.current_target
		if is_instance_valid(head_ref):
			var head: Node3D = head_ref
			var head_point: Vector3 = _aim_point(head)
			if _within_body_limit(head_point):
				return {"node": head, "point": head_point}

	var entries: Array = _group_entries()
	if entries.is_empty():
		return {}

	var max_reach: float = 0.0
	for entry in entries:
		max_reach = maxf(max_reach, float(entry[1]))

	var cam_pos: Vector3 = _camera.global_position
	var cam_forward: Vector3 = -_camera.global_transform.basis.z
	var space: PhysicsDirectSpaceState3D = _player.get_world_3d().direct_space_state
	var excluded: Array[RID] = _excluded_rids()

	# 2. Whatever is directly under the reticle (same ray the powers use).
	var query := PhysicsRayQueryParameters3D.create(cam_pos, cam_pos + cam_forward * max_reach)
	query.exclude = excluded
	query.collide_with_areas = true
	var hit: Dictionary = space.intersect_ray(query)

	if not hit.is_empty():
		var collider: Object = hit["collider"]
		var candidate: Dictionary = _resolve_candidate(collider, entries)
		if not candidate.is_empty():
			var hit_node: Node3D = candidate["node"]
			var hit_position: Vector3 = hit["position"]
			if cam_pos.distance_to(hit_position) <= float(candidate["reach"]):
				var hit_point: Vector3 = _aim_point(hit_node, hit_position)
				if _within_body_limit(hit_point):
					return {"node": hit_node, "point": hit_point}

	# 3. Otherwise the closest-to-centre target inside the view cone.
	var best: Dictionary = {}
	var best_angle: float = INF

	for entry in entries:
		var group: String = entry[0]
		var group_reach: float = float(entry[1])

		for member in get_tree().get_nodes_in_group(group):
			var node := member as Node3D
			if node == null or not node.is_inside_tree() or _is_held(node):
				continue

			var point: Vector3 = _aim_point(node)
			var to_point: Vector3 = point - cam_pos
			var distance: float = to_point.length()
			if distance < 0.25 or distance > group_reach:
				continue

			var angle: float = rad_to_deg(cam_forward.angle_to(to_point / distance))
			var allowed: float = view_cone_deg
			if node == _current_node:
				allowed += sticky_bonus_deg
			if angle > allowed or angle >= best_angle:
				continue

			if not _within_body_limit(point):
				continue
			if require_line_of_sight and not _has_line_of_sight(space, cam_pos, point, node, excluded):
				continue

			best_angle = angle
			best = {"node": node, "point": point}

	return best


## [group, reach] pairs, taken from the controllers that actually use them.
func _group_entries() -> Array:
	var entries: Array = []

	if _tk != null:
		if not String(_tk.pickup_group).is_empty():
			entries.append([String(_tk.pickup_group), _tk.reach])
		if not String(_tk.platform_group).is_empty():
			entries.append([String(_tk.platform_group), _tk.platform_reach])

	if _ih != null and not String(_ih.target_group).is_empty():
		entries.append([String(_ih.target_group), _ih.reach])

	for group in extra_groups:
		entries.append([String(group), extra_group_reach])

	return entries


## Walks up from a physics collider to the node that's in one of the groups.
func _resolve_candidate(collider: Object, entries: Array) -> Dictionary:
	var node := collider as Node

	while node != null:
		for entry in entries:
			var group: String = entry[0]
			if node.is_in_group(group) and node is Node3D:
				return {"node": node as Node3D, "reach": float(entry[1])}
		node = node.get_parent()

	return {}


func _excluded_rids() -> Array[RID]:
	var rids: Array[RID] = [_player.get_rid()]

	if _tk != null:
		for data in _tk.held_objects:
			if is_instance_valid(data.object):
				rids.append(data.object.get_rid())

	return rids


func _is_held(node: Node) -> bool:
	if _tk == null:
		return false

	for data in _tk.held_objects:
		if data.object == node:
			return true

	return false


func _has_line_of_sight(
	space: PhysicsDirectSpaceState3D,
	from: Vector3,
	to: Vector3,
	node: Node3D,
	excluded: Array[RID]
) -> bool:
	var query := PhysicsRayQueryParameters3D.create(from, to)
	query.exclude = excluded

	var hit: Dictionary = space.intersect_ray(query)
	if hit.is_empty():
		return true

	var collider := hit["collider"] as Node
	while collider != null:
		if collider == node:
			return true
		collider = collider.get_parent()

	return false


func _within_body_limit(point: Vector3) -> bool:
	if body_angle_limit_deg >= 180.0 or _player.character_model == null:
		return true

	var to_point: Vector3 = point - _player.get_body_center()
	if to_point.length_squared() < 0.0001:
		return true

	var forward: Vector3 = (-_player.character_model.global_basis.z).normalized()
	return rad_to_deg(forward.angle_to(to_point.normalized())) <= body_angle_limit_deg


# --------------------------------------------------------------------------
# Aim points
# --------------------------------------------------------------------------

## Where to point at a node: an "AimPoint" child if it has one, the hit point
## for big objects, otherwise the centre of its collision shapes.
func _aim_point(node: Node3D, ray_hit: Variant = null) -> Vector3:
	var info: Dictionary = _aim_info(node)

	var marker: Variant = info["marker"]
	if is_instance_valid(marker):
		return (marker as Node3D).global_position

	if ray_hit != null and float(info["size"]) > large_object_size:
		return ray_hit as Vector3

	var center: Vector3 = info["center"]
	return node.global_transform * center


## Measured once per node: centre (in the node's local space, so it follows
## moving objects), largest world-space dimension, and the AimPoint marker.
func _aim_info(node: Node3D) -> Dictionary:
	var id: int = node.get_instance_id()
	if _aim_cache.has(id):
		return _aim_cache[id]

	if _aim_cache.size() > 128:
		_aim_cache.clear()

	var info: Dictionary = {
		"center": Vector3.ZERO,
		"size": 0.0,
		"marker": node.find_child("AimPoint", true, false)
	}

	var to_local: Transform3D = node.global_transform.affine_inverse()
	var bounds := AABB()
	var has_bounds: bool = false

	var shapes: Array[CollisionShape3D] = []
	_collect_shapes(node, shapes)

	for shape_node in shapes:
		if shape_node.disabled or shape_node.shape == null:
			continue

		var box: AABB = (
			to_local * shape_node.global_transform * shape_node.shape.get_debug_mesh().get_aabb()
		).abs()
		bounds = bounds.merge(box) if has_bounds else box
		has_bounds = true

	if not has_bounds:
		var visual: GeometryInstance3D = _find_geometry(node)
		if visual != null:
			bounds = (to_local * visual.global_transform * visual.get_aabb()).abs()
			has_bounds = true

	if has_bounds:
		var world_scale: Vector3 = node.global_transform.basis.get_scale().abs()
		var world_size: Vector3 = bounds.size * world_scale
		info["center"] = bounds.get_center()
		info["size"] = maxf(world_size.x, maxf(world_size.y, world_size.z))

	_aim_cache[id] = info
	return info


func _collect_shapes(node: Node, out: Array[CollisionShape3D]) -> void:
	for child in node.get_children():
		if child is CollisionShape3D:
			out.append(child)
		_collect_shapes(child, out)


func _find_geometry(node: Node) -> GeometryInstance3D:
	if node is GeometryInstance3D:
		return node as GeometryInstance3D

	for child in node.get_children():
		var found: GeometryInstance3D = _find_geometry(child)
		if found:
			return found

	return null
