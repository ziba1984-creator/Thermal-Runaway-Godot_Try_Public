extends Node
## メニュー移動・Rによる再実行で保持する、セッション中の設定。
const Parameters := preload("res://cell_parameters.gd")

var single := Parameters.new()
var pack := Parameters.new(true)
