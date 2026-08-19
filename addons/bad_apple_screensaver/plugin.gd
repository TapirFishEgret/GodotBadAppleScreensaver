@tool
extends EditorPlugin

var screensaver_instance


func _enter_tree() -> void:
	# 实例化屏保节点
	screensaver_instance = preload("res://addons/bad_apple_screensaver/bad_apple_screensaver.tscn").instantiate()
	
	# 挂载到整个 Godot 编辑器的根 Control 节点
	var base_control := EditorInterface.get_base_control()
	base_control.add_child(screensaver_instance)
	
	# 编辑器使用的初始化
	screensaver_instance.init_screensaver()


func _exit_tree() -> void:
	# 禁用插件时安全销毁，避免常驻后台
	if is_instance_valid(screensaver_instance):
		screensaver_instance.queue_free()
		screensaver_instance = null
