extends Node2D

@onready var turtle_scene = preload("res://Turtle.tscn")
var ros_node: RosNode
var spawn_srv: RosService
var kill_srv: RosService
var reset_srv: RosService
var clear_srv: RosService

var turtles = {}

func _ready():
	if not rclgd.ok():
		rclgd.init()
		
	ros_node = RosNode.new()
	ros_node.init("turtlesim")
	
	spawn_srv = ros_node.create_service("/spawn", "turtlesim/srv/Spawn", _on_spawn)
	kill_srv = ros_node.create_service("/kill", "turtlesim/srv/Kill", _on_kill)
	reset_srv = ros_node.create_service("/reset", "std_srvs/srv/Empty", _on_reset)
	clear_srv = ros_node.create_service("/clear", "std_srvs/srv/Empty", _on_clear)
	
	ros_node.declare_parameter("background_r", 69)
	ros_node.declare_parameter("background_g", 77)
	ros_node.declare_parameter("background_b", 162)
	ros_node.parameter_changed.connect(_on_parameter_changed)
	
	# Check for background color parameters
	_update_background_color()
	
	# Spawn default turtle
	spawn_turtle("turtle1", Vector2(250, 250), 0)

func _update_background_color():
	var r = ros_node.get_parameter("background_r")
	var g = ros_node.get_parameter("background_g")
	var b = ros_node.get_parameter("background_b")
	
	if typeof(r) == TYPE_NIL: r = 69
	if typeof(g) == TYPE_NIL: g = 77
	if typeof(b) == TYPE_NIL: b = 162
	
	$Background.color = Color8(int(r), int(g), int(b))

func _on_parameter_changed(name: String, value: Variant):
	if name.begins_with("background_"):
		_update_background_color()

func _process(_delta):
	# Periodically check parameters if needed, or implement a parameter callback if rclgd supports it
	pass

func spawn_turtle(name: String, pos: Vector2, theta: float):
	if turtles.has(name):
		return false
		
	var turtle = turtle_scene.instantiate()
	turtles[name] = turtle
	# Use call_deferred to safely modify the scene tree from a potential background thread
	call_deferred("add_child", turtle)
	turtle.call_deferred("set_position", pos)
	turtle.call_deferred("set_rotation", theta)
	turtle.call_deferred("setup", name)
	return true

func _on_spawn(req: RosMsg, res: RosMsg):
	var name = req.name
	if name == "":
		name = "turtle" + str(turtles.size() + 1)
	
	var success = spawn_turtle(name, Vector2(req.x * 50.0, 500.0 - req.y * 50.0), req.theta)
	if success:
		res.name = name
	return success


func _on_kill(req: RosMsg, res: RosMsg):
	if turtles.has(req.name):
		turtles[req.name].queue_free()
		turtles.erase(req.name)
		return true
	return false

func _on_reset(req: RosMsg, res: RosMsg):
	for name in turtles.keys():
		turtles[name].queue_free()
	turtles.clear()
	spawn_turtle("turtle1", Vector2(250, 250), 0)
	return true

func _on_clear(req: RosMsg, res: RosMsg):
	# The original Turtlesim clears all current pen drawings.
	var lines = get_tree().get_nodes_in_group("turtle_lines")
	for line in lines:
		if is_instance_valid(line):
			line.clear_points()
			
	# Re-add current positions for active turtles with pen down
	for name in turtles.keys():
		if is_instance_valid(turtles[name]):
			if turtles[name].is_pen_down and turtles[name].line_node:
				turtles[name].line_node.add_point(turtles[name].position)
	return true
