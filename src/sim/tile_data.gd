class_name HexTileData
extends RefCounted

## Single hex tile state in the simulation grid.

enum TerrainType {
	GROUND = 0,
	WATER = 1,
	MOUNTAIN = 2,
}

var id: int = 0
var col: int = 0
var row: int = 0
var terrain: int = TerrainType.GROUND
var resource: int = 0
var owner_id: int = -1
var last_event_summary: String = ""


func _init(tile_id: int = 0, tile_col: int = 0, tile_row: int = 0) -> void:
	id = tile_id
	col = tile_col
	row = tile_row


func is_passable() -> bool:
	return terrain == TerrainType.GROUND


func terrain_name() -> String:
	match terrain:
		TerrainType.GROUND:
			return "Ground"
		TerrainType.WATER:
			return "Water"
		TerrainType.MOUNTAIN:
			return "Mountain"
		_:
			return "Unknown"
