extends Resource
## Precompiled resources and path operations, never references to live Nodes.
@export var schema: int = 1
@export var source_key: String = ""
@export var module_id: String = ""
@export var records: Array[Dictionary] = []
@export var chunks: Array[Dictionary] = []
@export var bindings: Array[Dictionary] = []
@export var lights: Array[Dictionary] = []
@export var summary: Dictionary = {}
