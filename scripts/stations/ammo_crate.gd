extends InteractableStation
## Station that supplies carryable torpedoes to players with an empty CarrySlot.

const ITEM_TYPE_TORPEDO: String = "torpedo"


func _on_server_interact(player: Node3D) -> void:
	if not player.has_method("is_carrying_item") or not player.has_method("set_carried_item_rpc"):
		return

	if player.is_carrying_item():
		return

	# Sync the new carried torpedo to all peers (including the host).
	player.set_carried_item_rpc.rpc(ITEM_TYPE_TORPEDO)
	print("[AmmoCrate] Gave torpedo to player %s" % player.name)
