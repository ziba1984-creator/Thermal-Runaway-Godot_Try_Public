extends SceneTree
## 回帰テスト: godot --headless --path . -s res://tools/test_sim.gd
const Single := preload("res://sim.gd")
const Pack := preload("res://pack_sim.gd")
const Params := preload("res://cell_parameters.gd")
const Layout := preload("res://pack_layout.gd")
var failures := 0
var checks := 0


func check(ok: bool, description: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(description)


func _init() -> void:
	_test_vent_pressure()
	_test_closed_ejecta()
	_test_heat_transfer()
	_test_parameters()
	_test_rapid_release()
	_test_fast_integration()
	_test_heated_single_fast()
	_test_can_rupture()
	_test_pack_rupture()
	_test_layouts()
	print("Simulation tests: %d checks, %d failures" % [checks, failures])
	quit(1 if failures else 0)


func _test_vent_pressure() -> void:
	var p := Params.new()
	p.opening_mpa = 1.0
	var s := Single.new(p)
	s.solvent = 0.0
	for pressure in [1.09e6, 1.11e6]:
		s.n_gas = pressure * Single.V_FREE / (Single.R_GAS * s.t_avg)
		s._update_vent(0.001)
		check(s.vent_open == (pressure > 1.101325e6), "single: opening pressure must be gauge, not absolute")
	s.n_gas = 0.5 * Single.P_ATM * Single.V_FREE / (Single.R_GAS * s.t_avg)
	s._update_vent(0.01)
	check(absf(s.pressure - Single.P_ATM) < 1e-6 and s.n_dot_out == 0.0, "open vent must admit air below ambient pressure")
	var pack := Pack.new(p)
	pack.cell_solvent.fill(0.0)
	pack.p_pack = 150000.0
	for pressure in [1.14e6, 1.16e6]:
		pack.cell_ngas[0] = pressure * Single.V_FREE / (Single.R_GAS * Single.T_AMB)
		pack._cell_vent(0, 0.0, 0.001)
		check((pack.cell_vent[0] == 1) == (pressure > 1.15e6), "pack: use the cell-to-pack pressure difference")
	var wide := Params.new()
	wide.vent_area_mm2 = 50.0
	var narrow := Single.new()
	var large := Single.new(wide)
	narrow.vent_open = true
	large.vent_open = true
	check(absf(large._vent_flow(2e6, 500.0) / narrow._vent_flow(2e6, 500.0) - 2.0) < 1e-6, "vent area must control flow")


func _test_closed_ejecta() -> void:
	var s := Pack.new()
	s.trigger(3)
	s.advance(0.02, 10000)
	check(s.cell_vent[3] == 0 and s.ejecta_mass == 0.0 and s.cell_ejecta_rate[3] == 0.0, "closed cells cannot eject solids")
	check(s.cell_ejecta_pending[3] > 0.0, "retain pending solids until the vent opens")
	var pending := 0.0
	var t_pack_before := 0.0
	var dt := 0.0
	while s.t < 3.0 and s.cell_vent[3] == 0:
		pending = s.cell_ejecta_pending[3]
		t_pack_before = s.t_pack
		dt = s.dt_limit()
		s._step(dt)
	check(s.cell_vent[3] == 1 and s.ejecta_mass > 0.0, "release retained solids after opening")
	# 溜めた噴出物は時定数で出す。開弁ステップで一括放出してパック内ガスを跳ねさせない。
	var max_release := (pending + Pack.EJECTA_MASS * 0.01) * (1.0 - exp(-dt / Pack.EJECTA_TAU))
	check(s.ejecta_mass <= max_release, "retained solids must not be dumped in a single step (%.1f g > %.1f g)" % [s.ejecta_mass * 1000.0, max_release * 1000.0])
	check(s.t_pack - t_pack_before < 50.0, "vent opening must not spike pack gas temperature (%.0f K)" % (s.t_pack - t_pack_before))
	check(s.ejecta_mass <= Pack.EJECTA_MASS, "cannot eject more than the available solid inventory")


func inert_pack() -> RefCounted:
	var s := Pack.new()
	s.c_sei.fill(0.0)
	s.c_ne.fill(0.0)
	s.alpha.fill(1.0)
	s.c_e.fill(0.0)
	s.soc.fill(0.0)
	s.cell_soc.fill(0.0)
	s.cell_soc_prev.fill(0.0)
	s.cell_solvent.fill(0.0)
	for z in Pack.NZ:
		for r in 2:
			s.temp[s.idx(3, z, r)] = 400.0
	return s


func cell_heat(s: RefCounted, c: int) -> float:
	var e := 0.0
	for z in Pack.NZ:
		for r in 2:
			e += s._cap[r] * (s.temp[s.idx(c, z, r)] - Single.T_AMB)
	return e


func _test_heat_transfer() -> void:
	var a := inert_pack()
	var b := inert_pack()
	b.cell_ngas[3] = 0.01
	a._step(0.01)
	b._step(0.01)
	var removed := cell_heat(a, 3) - cell_heat(b, 3)
	var expected: float = b.cell_ndot[3] * 0.01 * Single.CP_GAS_MOL * (b.cell_tjet[3] - Single.T_AMB)
	check(removed > 0.0 and absf(removed - expected) < 1e-5, "gas enthalpy must be debited from the source cell")
	# 同じ放出ステップで、供給側から引いた量が隣接セルに届くこと。
	# 刻みを20倍変えても、次ステップへの熱の持越しは発生しない。
	for dt in [0.02, 0.001]:
		a = inert_pack()
		b = inert_pack()
		a.cell_ngas[3] = 0.01
		b.cell_ngas[3] = 0.01
		a.impinge_nb = 0.0
		b.impinge_nb = 0.3
		a._step(dt)
		b._step(dt)
		var received := 0.0
		var allocated := 0.0
		for c in b.ncell:
			if c != 3:
				received += cell_heat(b, c) - cell_heat(a, c)
		for e in b._eimp:
			allocated += e
		check(allocated > 0.0 and absf(received - allocated) < 1e-5, "jet transfer must conserve joules within the same step")
	var limited := inert_pack()
	var available := cell_heat(limited, 3)
	var taken: float = limited._remove_heat(3, available * 10.0, Single.T_AMB)
	check(absf(taken - available) < 1e-5 and absf(cell_heat(limited, 3)) < 1e-5, "return only the heat actually removed when energy-limited")


func _test_parameters() -> void:
	var p := Params.new(true)
	check(p.isc_temp_c == 170.0 and Params.new().isc_temp_c == 200.0, "keep original single/pack temperature defaults")
	p.release99_s = 0.0
	p.vent_area_mm2 = -1.0
	p.opening_mpa = NAN
	var s := Single.new(p)
	check(s.parameters.release99_s > 0.0 and s.parameters.vent_area_mm2 > 0.0 and is_finite(s.parameters.opening_mpa), "sanitize invalid parameters")
	p.electrical_wh = 1.0
	check(s.parameters.electrical_wh != p.electrical_wh, "simulation settings must be isolated snapshots")


func remaining_energy(s: RefCounted, k: int, electrical: float) -> float:
	return Single.H_SEI * Single.W_C * s.c_sei[k] + Single.H_NE * Single.W_C * s.c_ne[k] + Single.H_PE * Single.W_P * (1.0 - s.alpha[k]) + Single.H_E * Single.W_E * s.c_e[k] + electrical * s.soc[k]


func _test_rapid_release() -> void:
	var p := Params.new()
	p.use_rapid_preset()
	for s in [Single.new(p), Pack.new(p)]:
		var initial := remaining_energy(s, 0, s._e_isc_vol)
		var released := 0.0
		# 不均等な刻みでも合計0.1秒で99%。温度依存反応との二重加算なし。
		for dt in [0.001, 0.009, 0.02, 0.07]:
			released += Single.release_remaining(s, 0, dt, s._gk, s._e_isc_vol).x
		check(absf(remaining_energy(s, 0, s._e_isc_vol) / initial - 0.01) < 1e-7, "99% of remaining chemical and electrical energy must release in 0.1 seconds")
		check(absf(released / initial - 0.99) < 1e-6, "rapid release must conserve the configured inventory")
	# 急速設定は開始温度に達するまで従来の反応を変更しない。
	var normal := Params.new()
	p.heat_fraction = normal.heat_fraction
	p.opening_mpa = normal.opening_mpa
	var a := Single.new(normal)
	var b := Single.new(p)
	a.advance(5.0, 10000)
	b.advance(5.0, 10000)
	check(not b.rapid_active and absf(a.t_avg - b.t_avg) < 1e-8 and absf(a.pressure - b.pressure) < 1e-6, "preserve pre-runaway heating and vent behavior")
	# 1ノードだけが開始温度に達しても、対象セルの全体を放出させる。
	b.temp[0] = p.isc_temp_c + 273.15
	b.advance(0.1, 100000)
	check(b.rapid_active and b.soc_avg < 0.01001, "single: rapid mode must cover the entire cell")
	var pack := Pack.new(p)
	pack.temp[pack.idx(3, 2, 0)] = p.isc_temp_c + 273.15
	pack.advance(0.1, 100000)
	check(pack.cell_rapid[3] == 1 and pack.cell_soc[3] < 0.01001 and pack.cell_rapid[0] == 0, "pack: activate only the triggered cell, but release its full inventory")


func _test_fast_integration() -> void:
	var p := Params.new(true)
	p.use_rapid_preset()
	var s := Pack.new(p)
	s.trigger(3)
	s.advance(0.02, 100000)
	check(s.runaway_count == 0 and not s.cell_rapid[3], "rapid mode must not report runaway before the configured temperature")
	while s.t < 8.0:
		s.advance(0.05, 100000)
		var valid := is_finite(s.p_pack) and is_finite(s.t_pack) and s.t_pack > 0.0
		for T in s.temp:
			valid = valid and is_finite(T) and T > 0.0
		if not valid:
			check(false, "fast integration must remain finite and above absolute zero")
			return
	check(s.cell_rapid[3] == 1 and s.cell_soc[3] < 0.01 and s.mass_out > 0.0, "fast preset must ignite and vent in an integrated nail test")
	print("Fast pack at %.2fs: runaway=%d, peak current T=%.1fC, pack P=%.1fkPaG" % [s.t, s.runaway_count, s.t_max - 273.15, (s.p_pack - Single.P_ATM) / 1000.0])


func _test_heated_single_fast() -> void:
	var p := Params.new()
	p.use_rapid_preset()
	var s := Single.new(p)
	while s.t < 800.0 and not s.rapid_active:
		s.advance(0.05, 100000)
	check(s.rapid_active and s.vent_open, "heated single cell must open its vent and enter rapid mode")
	if not s.rapid_active:
		return
	s.advance(maxf(s.rapid_started_at + p.release99_s - s.t, 0.0), 100000)
	check(absf(s.soc_avg - 0.01) < 0.00001, "heated cell must discharge 99% in the selected time")
	var end := s.t + 2.0
	while s.t < end:
		s.advance(0.02, 100000)
		var valid := is_finite(s.pressure) and s.pressure >= Single.P_ATM - 1e-6
		for T in s.temp:
			valid = valid and is_finite(T) and T > 0.0
		if not valid:
			check(false, "single fast release must remain stable during venting")
			return
	check(s.mass_vented > 0.0, "fast single cell must eject gas")
	check(s.ruptured and s.peak_p - Single.P_ATM < 2.0 * p.burst_mpa * 1e6, "can rupture must bound the vented pressure (peak %.1f MPa)" % (s.peak_p / 1e6))
	print("Fast single: onset=%.3fs, peak=%.1fC, vented=%.1fg" % [s.rapid_started_at, s.peak_t - 273.15, s.mass_vented * 1000.0])


func set_pressure(s: RefCounted, pressure: float) -> void:
	s.n_gas = pressure * Single.V_FREE / (Single.R_GAS * s.t_avg)


func _test_can_rupture() -> void:
	check(Params.steel_strength_factor(20.0) == 1.0 and Params.steel_strength_factor(400.0) == 1.0, "steel keeps full strength up to 400 C")
	check(absf(Params.steel_strength_factor(650.0) - 0.35) < 1e-9 and Params.steel_strength_factor(1300.0) == 0.0, "interpolate EN 1993-1-2 reduction factors")
	var p := Params.new()
	check(absf(p.burst_pa(1600.0) - p.burst_mpa * 1e6 * Params.STEEL_STRENGTH_MIN) < 1e-6, "burst pressure keeps a numerical floor")
	# 缶壁 600 °C（段 j=4）では破裂差圧が 7 × 0.47 = 3.29 MPa に下がり、その段で破れる
	for pressure in [3.0e6, 3.5e6]:
		var s := Single.new(p)
		s.solvent = 0.0
		for j in Single.NZ:
			s.temp[j * Single.NR + Single.NR - 1] = 500.0
		s.temp[4 * Single.NR + Single.NR - 1] = 873.15
		s._refresh_temperature()
		set_pressure(s, pressure + Single.P_ATM)
		s._update_vent(1e-6)
		check(s.ruptured == (pressure > 3.29e6), "rupture must use the hot-wall burst pressure (%.1f MPaG)" % (pressure / 1e6))
		if s.ruptured:
			check(s.rupture_j == 4 and s.rupture_area == p.rupture_area_mm2 and s.has_event("rupture"), "rupture at the hottest wall segment with the initial area")
	var off := Params.new()
	off.burst_enabled = false
	var closed := Single.new(off)
	closed.solvent = 0.0
	set_pressure(closed, 50e6)
	closed._update_vent(1e-6)
	check(not closed.ruptured and closed.vent_open, "disabled rupture keeps the original vent-only model")
	# 排気後も破裂差圧を超えていれば広がり、缶の断面積で頭打ち
	var g := Single.new(p)
	g.solvent = 0.0
	g.ruptured = true
	g.rupture_area = p.rupture_area_mm2
	g.burst_now = 1e6
	g.pressure = Single.P_ATM + 1.5e6
	g._grow_rupture()
	check(absf(g.rupture_area - p.rupture_area_mm2 * 1.5) < 1e-9, "grow rupture in proportion to the pressure excess")
	for i in 20:
		g.pressure = Single.P_ATM + 50e6
		g._grow_rupture()
	check(g.rupture_area == Single.RUPTURE_AREA_MAX_MM2, "rupture area is limited to the can cross-section")
	check(absf(g.rupture_share() - 1.0) < 1e-12, "all flow leaves through the rupture while the vent is closed")


func _test_pack_rupture() -> void:
	var s := Pack.new()
	s.cell_solvent.fill(0.0)
	s.p_pack = 200000.0
	s.temp[s.idx(0, 3, 1)] = 873.15
	for pressure in [3.0e6, 3.5e6]:
		s.cell_ngas[0] = (pressure + s.p_pack) * Single.V_FREE / (Single.R_GAS * Single.T_AMB)
		s._cell_vent(0, 0.0, 1e-6)
		check((s.cell_rupture[0] == 1) == (pressure > 3.29e6), "pack: rupture uses the cell-to-pack difference and hot wall")
	check(s.cell_rupture_z[0] == 3 and s.cell_side_share[0] > 0.7, "pack: rupture position and flow share")
	# 側面噴流は隣接セルの同じ高さの外周ノードへ。断熱シートで減る。
	var received := {}
	for case in ["none", "side", "sheet"]:
		var b := inert_pack()
		b.impinge_nb = 0.0
		b.impinge_side = 0.0 if case == "none" else 0.5
		b.insulation = case == "sheet"
		b.cell_ngas[3] = 0.01
		b.cell_rupture[3] = 1
		b.cell_rupture_z[3] = 3
		b.cell_rupture_area[3] = 100.0
		b._step(0.01)
		received[case] = b.temp[b.idx(4, 3, 1)]
	check(received.side > received.none + 1e-3, "side jet must heat the neighbour at the rupture height")
	check(received.sheet < received.side and received.sheet > received.none, "insulation sheets intercept most of the side jet")


func _test_layouts() -> void:
	# 14直列は従来の配置・筐体のまま
	var l14 := Layout.make("14s")
	var p14 := Pack.new(null, l14)
	check(p14.ncell == 14 and p14.cell_xz(0).is_equal_approx(Vector2(-0.144, 0.024)) and p14.cell_xz(7).is_equal_approx(Vector2(0.144, -0.024)), "14s keeps the original cell positions")
	check(l14.v_pack == 2.9e-3 and l14.wall_c == 1400.0 and p14.g_contact == 3.0, "14s keeps the original enclosure and aluminium holder")
	var l28 := Layout.make("28s")
	var p28 := Pack.new(null, l28)
	check(p28.ncell == 28 and l28.rows == 4 and l28.cols == 7 and l28.holder == "clamp", "28s is a 4x7 pack with clamp holders")
	check(l28.busbars.size() == 27 and p28.g_contact == l28.contact_options[0][1], "28s is a single series string with the air-gap holder by default")
	# S字の直列：隣どうしのセルだけをバスバーでつなぐ（上面だけで配線できる）
	var adjacent := true
	for bar in l28.busbars:
		adjacent = adjacent and absf(p28.cell_xz(bar[0]).distance_to(p28.cell_xz(bar[1])) - Layout.PITCH) < 1e-6
	check(adjacent, "every busbar joins neighbouring cells")
	var inverse := true
	for c in l28.ncell:
		var rc: Vector2i = l28.row_col(c)
		inverse = inverse and l28.cell_at(rc.x, rc.y) == c
	check(inverse, "row_col and cell_at are inverse")
	var sum := Vector2.ZERO
	for c in l28.ncell:
		sum += p28.cell_xz(c)
	check(sum.length() < 1e-6, "28s cell positions are centred on the pack")
	check(p28.nb_of[l28.default_nail].size() == 8 and p28.nb_of[0].size() == 3, "interior cells have 8 neighbours, corners 3")
	# 28セルを通しで計算しても破綻しない
	p28.trigger(l28.default_nail)
	while p28.t < 30.0:
		p28.advance(0.5, 100000)
	var valid := is_finite(p28.p_pack) and is_finite(p28.t_pack)
	for T in p28.temp:
		valid = valid and is_finite(T) and T > 0.0
	check(valid and p28.cell_runaway_t[l28.default_nail] >= 0.0, "28s nail test stays finite")
