class_name StaminaBar
extends Control

## A small white bar split into separate chunks. Each chunk fills up on its own,
## so partly recovered stamina shows as a partly filled chunk.

@export var chunks: int = 4
@export var chunk_size: Vector2 = Vector2(18.0, 5.0)
@export var gap: float = 3.0
@export var fill_color: Color = Color.WHITE
@export var back_color: Color = Color(1.0, 1.0, 1.0, 0.18)
@export var flash_color: Color = Color(1.0, 0.25, 0.25)
@export var flash_time: float = 0.25

var value: float = 4.0
var _flash_left: float = 0.0


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_update_size()


func _ready() -> void:
	set_process(false)
	_update_size()


func set_chunks(count: int) -> void:
	chunks = maxi(count, 1)
	_update_size()
	queue_redraw()


func set_value(new_value: float) -> void:
	if is_equal_approx(new_value, value):
		return

	value = new_value
	queue_redraw()


## Red flash for "you can't afford that".
func flash() -> void:
	_flash_left = flash_time
	set_process(true)
	queue_redraw()


func _process(delta: float) -> void:
	_flash_left = maxf(_flash_left - delta, 0.0)
	queue_redraw()

	if _flash_left <= 0.0:
		set_process(false)


func _update_size() -> void:
	var total_width: float = float(chunks) * chunk_size.x + float(maxi(chunks - 1, 0)) * gap
	custom_minimum_size = Vector2(total_width, chunk_size.y)
	size = custom_minimum_size


func _draw() -> void:
	var flash_amount: float = clampf(_flash_left / maxf(flash_time, 0.001), 0.0, 1.0)
	var back: Color = back_color.lerp(flash_color, flash_amount * 0.6)
	var fill: Color = fill_color.lerp(flash_color, flash_amount)

	for i in chunks:
		var origin := Vector2(float(i) * (chunk_size.x + gap), 0.0)
		draw_rect(Rect2(origin, chunk_size), back)

		var amount: float = clampf(value - float(i), 0.0, 1.0)
		if amount > 0.0:
			draw_rect(Rect2(origin, Vector2(chunk_size.x * amount, chunk_size.y)), fill)
