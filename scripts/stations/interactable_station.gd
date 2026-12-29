class_name InteractableStation
extends Node3D
## Base class for networked interactable stations in Sink or Swim Together.
## Subclasses override `_on_server_interact(player)` to implement server-authoritative behavior.

@export var interaction_radius: float = 2.4

@onready var interaction_zone: Area3D = get_node_or_null("InteractionZone")


func _ready() -> void:
	add_to_group("interactable_stations")


## Public entry point called by a player pressing the interact key.
## Safely routes the request to the server/host authority.
func interact(player: Node3D) -> void:
	if not is_instance_valid(player):
		return

	var peer_id: int = player.get_multiplayer_authority()
	if multiplayer.is_server():
		_handle_server_interact(peer_id)
	else:
		_request_interact.rpc_id(1, peer_id)


## Returns true if the given player is within this station's interaction zone or radius.
func is_player_in_range(player: Node3D) -> bool:
	if not is_instance_valid(player):
		return false

# if self is Area3D and self.overlaps_body(player):
#     return true

	if interaction_zone and interaction_zone.overlaps_body(player):
		return true

	return global_position.distance_to(player.global_position) <= interaction_radius


@rpc("any_peer", "call_local", "reliable")
func _request_interact(peer_id: int) -> void:
	if not multiplayer.is_server():
		return

	# Ensure remote peers can only trigger interactions for their own peer ID.
	var sender_id: int = multiplayer.get_remote_sender_id()
	if sender_id != 0 and sender_id != peer_id:
		return

	_handle_server_interact(peer_id)


func _handle_server_interact(peer_id: int) -> void:
	if _is_game_over():
		return

	var player := _find_player_by_peer_id(peer_id)
	if not is_instance_valid(player):
		return

	# Server-side proximity check with a small network latency margin.
	if global_position.distance_to(player.global_position) > interaction_radius + 1.0:
		return

	_on_server_interact(player)


func _is_game_over() -> bool:
	var hull_mgr := get_tree().get_first_node_in_group("hull_manager")
	return hull_mgr != null and hull_mgr.get("is_game_over") == true


## Override in subclasses to handle the validated interaction on the server.
func _on_server_interact(_player: Node3D) -> void:
	pass


func _find_player_by_peer_id(peer_id: int) -> Node3D:
	var scene_root := get_tree().current_scene
	if not scene_root:
		return null

	var players_container := scene_root.get_node_or_null("Players")
	if not players_container:
		return null

	return players_container.get_node_or_null(str(peer_id)) as Node3D
