extends CharacterBody2D

var turtle_images = [
	"box-turtle.png", "diamondback.png", "electric.png", "fuerte.png",
	"groovy.png", "hydro.png", "indigo.png", "jade.png", "kinetic.png",
	"lunar.png", "melodic.png", "robot-turtle.png", "sea-turtle.png"
]

var turtle_name: String = "turtle1"
var ros_node: RosNode
var cmd_vel_sub: RosSubscriber
var pose_pub: RosPublisher
var color_pub: RosPublisher
var set_pen_srv: RosService
var teleport_abs_srv: RosService
var teleport_rel_srv: RosService


var linear_vel: float = 0.0
var angular_vel: float = 0.0
var last_command_time: float = 0.0

# Pen properties
var is_pen_down: bool = true
var pen_r: int = 255
var pen_g: int = 255
var pen_b: int = 255
var pen_width: int = 3
var line_node: Line2D

func setup(name: String):
	turtle_name = name
	
	if has_node("Sprite2D"):
		var random_image = turtle_images[randi() % turtle_images.size()]
		$Sprite2D.texture = load("res://assets/images/" + random_image)
	

	if not rclgd.ok():
		rclgd.init()
		
	ros_node = RosNode.new()
	ros_node.init(turtle_name)
	
	cmd_vel_sub = ros_node.create_subscriber("/" + turtle_name + "/cmd_vel", "geometry_msgs/msg/Twist", _on_cmd_vel)
	pose_pub = ros_node.create_publisher("/" + turtle_name + "/pose", "turtlesim/msg/Pose")
	color_pub = ros_node.create_publisher("/" + turtle_name + "/color_sensor", "turtlesim/msg/Color")
	set_pen_srv = ros_node.create_service("/" + turtle_name + "/set_pen", "turtlesim/srv/SetPen", _on_set_pen)
	teleport_abs_srv = ros_node.create_service("/" + turtle_name + "/teleport_absolute", "turtlesim/srv/TeleportAbsolute", _on_teleport_absolute)
	teleport_rel_srv = ros_node.create_service("/" + turtle_name + "/teleport_relative", "turtlesim/srv/TeleportRelative", _on_teleport_relative)
	
	# Create Line2D node dynamically and add it to the parent (World) so it doesn't move with the turtle
	call_deferred("_setup_line")

func _setup_line():
	line_node = Line2D.new()
	line_node.width = pen_width
	line_node.default_color = Color8(pen_r, pen_g, pen_b)
	# Add the line to the world, behind the turtles
	get_parent().add_child(line_node)
	get_parent().move_child(line_node, 1) # Put it just above the background
	
	# Add line to a group so the world can clear ALL lines, even orphaned ones
	line_node.add_to_group("turtle_lines")
	
	if is_pen_down:
		line_node.add_point(position)

func _on_set_pen(req: RosMsg, res: RosMsg):
	if int(req.off) != 0:
		is_pen_down = false
	else:
		is_pen_down = true
		pen_r = req.r
		pen_g = req.g
		pen_b = req.b
		pen_width = req.width
		
		# Start a new line to apply the new style
		_setup_line()
	return true

func _on_teleport_absolute(req: RosMsg, res: RosMsg):
	call_deferred("_do_teleport_absolute", req.x, req.y, req.theta)
	return true

func _do_teleport_absolute(x: float, y: float, theta: float):
	position = Vector2(x * 50.0, 500.0 - y * 50.0)
	rotation = theta
	if is_pen_down and line_node:
		line_node.add_point(position)

func _on_teleport_relative(req: RosMsg, res: RosMsg):
	call_deferred("_do_teleport_relative", req.linear, req.angular)
	return true

func _do_teleport_relative(linear: float, angular: float):
	rotation += angular
	var direction = Vector2.RIGHT.rotated(rotation)
	position += direction * linear * 50.0
	if is_pen_down and line_node:
		line_node.add_point(position)

func clear_lines():
	if line_node:
		line_node.clear_points()
		if is_pen_down:
			line_node.add_point(position)

func _on_cmd_vel(msg: RosMsg):
	linear_vel = msg.linear.x
	angular_vel = msg.angular.z
	last_command_time = float(Time.get_ticks_msec()) / 1000.0

func _physics_process(delta: float):
	# Check for command timeout (1.0 seconds) like original turtlesim
	var current_time = float(Time.get_ticks_msec()) / 1000.0
	if current_time - last_command_time > 1.0:
		linear_vel = 0.0
		angular_vel = 0.0
	
	# Rotate the turtle
	rotation += angular_vel * delta
	
	# Move the turtle in its local forward direction using strict kinematics
	var direction = Vector2.RIGHT.rotated(rotation)
	var new_position = position + direction * linear_vel * delta * 50.0 # Scaling factor for pixels
	
	# Strict clamping (Turtlesim style)
	var clamped_x = clamp(new_position.x, 0.0, 500.0)
	var clamped_y = clamp(new_position.y, 0.0, 500.0)
	
	if new_position.x != clamped_x or new_position.y != clamped_y:
		# Turtle hit the wall!
		#rclgd.warn_logger(ros_node.get_logger_name(), "Oh no! I hit the wall! (Clamping from [x=%f, y=%f])" % [new_position.x / 50.0, (500.0 - new_position.y) / 50.0])
		linear_vel = 0.0 # Stop trying to move into the wall
	
	var moved = position != Vector2(clamped_x, clamped_y)
	position = Vector2(clamped_x, clamped_y)
	
	# Correct sprite visual rotation (turtlesim images point "up", Godot expects "right")
	if has_node("Sprite2D"):
		$Sprite2D.global_rotation = rotation + PI / 2.0
	
	# Update drawn line
	if is_pen_down and line_node and moved:
		var last_point = line_node.points[line_node.points.size() - 1] if line_node.points.size() > 0 else Vector2.INF
		if position.distance_squared_to(last_point) > 4.0: # Only add point if moved enough
			line_node.add_point(position)
	
	_publish_pose()
	_publish_color()

func _publish_color():
	var msg = RosMsg.from_type("turtlesim/msg/Color")
	# Getting the exact viewport pixel underneath is complex in Godot without yielding frames,
	# so we simulate reading the background color underneath the turtle.
	var bg_color = Color8(69, 77, 162)
	var background_node = get_node_or_null("../Background")
	if background_node:
		bg_color = background_node.color
	
	msg.r = int(bg_color.r * 255.0)
	msg.g = int(bg_color.g * 255.0)
	msg.b = int(bg_color.b * 255.0)
	color_pub.publish(msg)

func _publish_pose():
	var msg = RosMsg.from_type("turtlesim/msg/Pose")
	msg.x = position.x / 50.0 # Standardize to some units
	msg.y = (500.0 - position.y) / 50.0 # Invert Y for ROS convention if needed
	msg.theta = rotation
	msg.linear_velocity = linear_vel
	msg.angular_velocity = angular_vel
	pose_pub.publish(msg)

func _notification(what):
	if what == NOTIFICATION_PREDELETE:
		if is_instance_valid(line_node):
			line_node.queue_free()
