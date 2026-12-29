class_name TorpedoPickup
extends Node3D
## Carryable torpedo item that attaches to a player's CarrySlot Marker3D.

@export var carrier_peer_id: int = 0


func is_carried() -> bool:
	return carrier_peer_id > 0


## Attaches this torpedo visually to the target player's CarrySlot.
func attach_to_player(player: Node3D, peer_id: int) -> void:
	carrier_peer_id = peer_id

	var carry_slot := player.get_node_or_null("CarrySlot") as Marker3D
	var target_parent: Node = carry_slot if carry_slot else player

	if get_parent() != target_parent:
		if get_parent():
			get_parent().remove_child(self)
		target_parent.add_child(self)

	position = Vector3.ZERO
	rotation = Vector3.ZERO
