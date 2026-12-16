class_name ConstructionContext
extends RefCounted
var controller: BuildController
var tasks: TaskDirector
var art: ArtCatalog
var camera: WorldCamera
## The composition root owns this world-space layer and assigns it explicitly.
var preview_mount: Node2D
var catalog_button: Button
var undo_button: Button
var apply_button: Button
var pan_button: Button
var obstacles: Callable
var task_bounds: Callable
var dismiss_map_popup: Callable
var allow_tool: Callable
var hide_restricted_tools := false
var prices_visible := true
