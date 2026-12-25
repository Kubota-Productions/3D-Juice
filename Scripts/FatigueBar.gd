class_name FatigueBar
extends Control

## A thin continuous 0..1 bar with a tick at the midpoint.
## Below the midpoint wall running still builds stamina; above it, it drains stamina.

@export var bar_size: Vector2 = Vector2(81.0, 4.0)
@export var midpoint: float = 0.5
@export var fill_color: Color = Color.WHITE
@export var over_color: Color = Color(1.0, 0.55, 0.15)
@export var back_color: Color = Color(1.0, 1.0, 1.0, 0.18)
@export var tick_color: Color = Color(1.0, 1.0, 1.0, 0.9)

var value: float = 0.0


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = bar_size


func set_value(new_value: float) -> void:
	new_value = clampf(new_value, 0.0, 1.0)
	if is_equal_approx(new_value, value):
		return
	value = new_value
	queue_redraw()


func _draw() -> void:
	var w: float = size.x
	var h: float = size.y
	draw_rect(Rect2(0.0, 0.0, w, h), back_color)

	var below: float = minf(value, midpoint)
	if below > 0.0:
		draw_rect(Rect2(0.0, 0.0, w * below, h), fill_color)
	if value > midpoint:
		draw_rect(Rect2(w * midpoint, 0.0, w * (value - midpoint), h), over_color)

	var tick_x: float = w * midpoint
	draw_rect(Rect2(tick_x - 0.5, -1.0, 1.0, h + 2.0), tick_color)
