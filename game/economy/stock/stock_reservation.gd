class_name StockReservation
extends RefCounted
## A claim on stock, consumed or released exactly once by the owning inventory.
var id: int
var type: ResourceType
var amount: int
var active := true
## Ship meals and scheduled pickups are bound to an individual store.
var port: Port
