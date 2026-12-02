extends RefCounted
## パックのセル配置・直列接続・ホルダ・筐体の定義
##  - "14s": 2行×7列、14直列（従来のパック。胴を穴あき板で保持）
##  - "28s": 4行×7列、28直列。上下の樹脂ホルダでセルを挟み、バスバーはすべて上面
##    （正極端子 → 隣のセルの缶の縁＝負極）。セル間は約2 mmの空気層
## 直列順は S字: 行0（手前）を左→右、行1を右→左、… と折り返す。

const PITCH := 0.048        # セル中心間隔 m（直径46 mm、隙間2 mm）

var kind := "14s"
var rows := 2
var cols := 7
var ncell := 14
## "plate": 胴の下部を穴あき板で保持 / "clamp": 上下の樹脂ホルダで挟む
var holder := "plate"
## H キーで切り替えるセル間の熱結合 [表示名, W/K]（隣接1組あたり）。先頭が既定
var contact_options: Array = []
var default_nail := 3       # N キーで釘刺しするセル
# 筐体（パック内の空間と熱容量は内寸から見積もる）
var v_pack := 2.9e-3        # パック内のガス空間 m3
var wall_c := 1400.0        # 筐体の熱容量 J/K
var wall_area_in := 0.2     # 内面積 m2（パック内ガス↔筐体）
var wall_area_out := 0.25   # 外面積 m2（筐体↔外気）
var pack_vent_area := 2.0e-3  # パック圧力解放弁 φ50mm
var busbars: Array = []     # 直列接続 [正極側のセル, 負極側のセル]


static func make(layout_kind: String) -> RefCounted:
	var l: RefCounted = load("res://pack_layout.gd").new()
	l.kind = layout_kind
	match layout_kind:
		"28s":
			l.rows = 4
			l.holder = "clamp"
			# 平行円柱間（半径23 mm、中心間48 mm）の伝導形状係数 S = 2πL/acosh((s²−2r²)/2r²) ≈ 0.84 m
			# 空気 k≈0.04 W/mK → 0.035 W/K、熱伝導ポッティング k≈0.8 W/mK → 0.67 W/K
			l.contact_options = [["空気層（隙間2 mm）", 0.035], ["熱伝導ポッティング", 0.67]]
			l.default_nail = 10   # #11（2行目の中央。隣接セルが最も多い）
			# 内寸は14セル版の行方向を2倍にした分だけ広い（空間・壁の面積・熱容量を比例で見積もり）
			l.v_pack = 5.1e-3
			l.wall_c = 2080.0
			l.wall_area_in = 0.30
			l.wall_area_out = 0.37
		_:
			l.kind = "14s"
			l.rows = 2
			l.holder = "plate"
			l.contact_options = [["アルミ", 3.0], ["樹脂", 0.8]]
	l.ncell = l.rows * l.cols
	for c in l.ncell - 1:
		l.busbars.append([c, c + 1])
	return l


func row_col(c: int) -> Vector2i:
	var row := c / cols
	var k := c % cols
	return Vector2i(row, k if row % 2 == 0 else cols - 1 - k)


func cell_at(row: int, col: int) -> int:
	return row * cols + (col if row % 2 == 0 else cols - 1 - col)


## セル中心 (x, z) [m]。行0が手前（+z）
func xz(c: int) -> Vector2:
	var rc := row_col(c)
	return Vector2((rc.y - (cols - 1) * 0.5) * PITCH, ((rows - 1) * 0.5 - rc.x) * PITCH)


func label() -> String:
	return "%d直列・%d×%d" % [ncell, rows, cols]
