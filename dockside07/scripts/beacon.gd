extends Node3D
## Slowly rotating rooftop beacon on the central pylon. Pure transform animation.

@export var speed := 1.15

func _process(delta: float) -> void:
	rotate_y(speed * delta)
