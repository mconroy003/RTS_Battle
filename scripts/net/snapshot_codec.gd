class_name SnapshotCodec
extends RefCounted
## Packs the host's game state into small binary chunks for clients, and applies them to a
## client's mirror Simulation.
##
## - Every chunk fits in one network packet (under ~1100 bytes), so nothing is fragmented.
## - Each chunk stands alone: a header (time, gold, countries), units, or shots. Unit and
##   shot chunks cover a range of ids, so a client knows which units are gone (absent
##   from a chunk that covers their id) without needing every chunk to arrive.
## - Values are quantized: positions to 16 bits over the map, health to 16 bits, angles
##   and animation timers to 8 bits.
## - Units that haven't changed for a few snapshots send a 5-byte "still here" record.
##   A full keyframe goes out every second, so anything a client missed is corrected.

const MAX_CHUNK := 1100
const KEYFRAME_EVERY := 15  # snapshots (15 Hz -> once a second)
const SAME_AFTER := 3  # identical snapshots before a unit is sent as "still here"

enum Kind { HEADER, UNITS, SHOTS }
const FLAG_MOVING := 1
const FLAG_CARRIED := 2
const FLAG_SAME := 4

const ID_MAX := 0xFFFFFFFF
const SHOT_KINDS := ["arrow", "cannon", "heal"]

var seq := 0
var _last := {}  # unit id -> [packed record, times sent unchanged]


## Host: encode the current state as a list of chunks to send.
func encode(sim: Simulation) -> Array[PackedByteArray]:
	seq += 1
	var keyframe := seq % KEYFRAME_EVERY == 0
	var chunks: Array[PackedByteArray] = [_header(sim)]
	# Units, already in ascending id order (ids only grow and are appended).
	var buf := _start(Kind.UNITS)
	var count := 0
	var lo := 0
	var seen := {}
	for u in sim.units:
		seen[u.id] = true
		var rec := _unit_record(sim, u)
		var prev: Array = _last.get(u.id, [PackedByteArray(), 0])
		var same: bool = prev[0] == rec
		var times: int = prev[1] + 1 if same else 0
		_last[u.id] = [rec, times]
		var short: bool = same and times >= SAME_AFTER and not keyframe
		var size := 5 if short else rec.size()
		if count > 0 and buf.get_size() + size > MAX_CHUNK:
			chunks.append(_finish_range(buf, lo, u.id - 1, count))
			lo = u.id
			buf = _start(Kind.UNITS)
			count = 0
		if short:
			buf.put_u32(u.id)
			buf.put_u8(FLAG_SAME)
		else:
			buf.put_data(rec)
		count += 1
	chunks.append(_finish_range(buf, lo, ID_MAX, count))
	for id in _last.keys():
		if not seen.has(id):
			_last.erase(id)
	# Shots, also in id order.
	buf = _start(Kind.SHOTS)
	count = 0
	lo = 0
	for s in sim.shots:
		if count > 0 and buf.get_size() + 19 > MAX_CHUNK:
			chunks.append(_finish_range(buf, lo, s.id - 1, count))
			lo = s.id
			buf = _start(Kind.SHOTS)
			count = 0
		buf.put_u32(s.id)
		_put_pos(buf, sim, s.from)
		_put_pos(buf, sim, s.last)
		buf.put_u16(clampi(int(s.t * 1000.0), 0, 65535))
		buf.put_u16(clampi(int(s.dur * 1000.0), 0, 65535))
		buf.put_u8(SHOT_KINDS.find(s.kind))
		count += 1
	chunks.append(_finish_range(buf, lo, ID_MAX, count))
	return chunks


func _start(kind: Kind) -> StreamPeerBuffer:
	var b := StreamPeerBuffer.new()
	b.put_u8(kind)
	b.put_u32(seq)
	return b


## Unit/shot chunk: [kind, seq] [lo, hi, count] [records]
func _finish_range(body: StreamPeerBuffer, lo: int, hi: int, count: int) -> PackedByteArray:
	var head := StreamPeerBuffer.new()
	var data := body.data_array
	head.put_data(data.slice(0, 5))
	head.put_u32(lo)
	head.put_u32(hi)
	head.put_u16(count)
	head.put_data(data.slice(5))
	return head.data_array


func _unit_record(sim: Simulation, u: SimUnit) -> PackedByteArray:
	var b := StreamPeerBuffer.new()
	b.put_u32(u.id)
	var flags := (FLAG_MOVING if u.moving else 0) | (FLAG_CARRIED if u.carrier != 0 else 0)
	b.put_u8(flags)
	b.put_8(u.owner)
	b.put_u8(UnitTypes.ORDER.find(u.type))
	_put_pos(b, sim, u.pos)
	b.put_u16(clampi(int(u.hp / u.stats.hp * 65535.0), 0, 65535))
	b.put_u8(int(fposmod(u.facing, TAU) / TAU * 255.0))
	b.put_u8(clampi(int(u.swing / 0.25 * 255.0), 0, 255))
	b.put_u8(clampi(int(u.flash / 0.15 * 255.0), 0, 255))
	b.put_8(clampi(u.last_hit_by, -1, 127))
	if u.carrier != 0:
		b.put_u32(u.carrier)
	return b.data_array


func _header(sim: Simulation) -> PackedByteArray:
	var b := _start(Kind.HEADER)
	b.put_float(sim.time)
	b.put_8(clampi(sim.winner, -128, 127))
	b.put_u8(sim.players.size())
	for p in sim.players:
		b.put_8(p)
		b.put_float(sim.gold.get(p, 0.0))
		for kind in Simulation.RESEARCH_ORDER:
			b.put_u8(sim.research_level(p, kind))
		var r: Dictionary = sim.researching.get(p, {})
		b.put_u8(Simulation.RESEARCH_ORDER.find(r.kind) if not r.is_empty() else 255)
		b.put_u16(clampi(int(r.get("t", 0.0) * 100.0), 0, 65535))
	b.put_u8(sim.zones.size())
	for z in sim.zones:
		b.put_8(z.owner)
		b.put_8(z.capturer)
		b.put_8(z.capture_alliance)
		b.put_u8(clampi(int(z.progress * 255.0), 0, 255))
		_put_pos(b, sim, z.rally)
		_put_pos(b, sim, z.sea_rally)
		b.put_u8(z.queue.size())
		for item in z.queue:
			b.put_u8(UnitTypes.ORDER.find(item.type))
			b.put_u16(clampi(int(item.t * 1000.0), 0, 65535))
	return b.data_array


static func _put_pos(b: StreamPeerBuffer, sim: Simulation, p: Vector2) -> void:
	b.put_u16(clampi(int(p.x / sim.map_size.x * 65535.0), 0, 65535))
	b.put_u16(clampi(int(p.y / sim.map_size.y * 65535.0), 0, 65535))


static func _get_pos(b: StreamPeerBuffer, sim: Simulation) -> Vector2:
	var x := b.get_u16() / 65535.0 * sim.map_size.x
	var y := b.get_u16() / 65535.0 * sim.map_size.y
	return Vector2(x, y)


# ---------------------------------------------------------------- client side

## Apply one chunk to a client's mirror. Returns the ids of units whose state it updated.
## (Late packets are already dropped by the unreliable-ordered network channel.)
static func apply(sim: Simulation, bytes: PackedByteArray) -> Array[int]:
	var touched: Array[int] = []
	if bytes.size() < 5:
		return touched
	var b := StreamPeerBuffer.new()
	b.data_array = bytes
	var kind := b.get_u8()
	var chunk_seq := b.get_u32()
	match kind:
		Kind.HEADER:
			if chunk_seq < sim.get_meta("net_header_seq", 0):
				return touched
			sim.set_meta("net_header_seq", chunk_seq)
			_apply_header(sim, b)
		Kind.UNITS:
			_apply_units(sim, b, touched)
		Kind.SHOTS:
			_apply_shots(sim, b)
	return touched


static func _apply_header(sim: Simulation, b: StreamPeerBuffer) -> void:
	sim.time = b.get_float()
	sim.turn = int(sim.time / sim.turn_time())
	var w := b.get_8()
	var n := b.get_u8()
	for i in n:
		var p := b.get_8()
		sim.gold[p] = b.get_float()
		var levels := {}
		for kind in Simulation.RESEARCH_ORDER:
			levels[kind] = b.get_u8()
		sim.research[p] = levels
		var kind_i := b.get_u8()
		var t := b.get_u16() / 100.0
		if kind_i < Simulation.RESEARCH_ORDER.size():
			sim.researching[p] = {"kind": Simulation.RESEARCH_ORDER[kind_i], "t": t}
		else:
			sim.researching.erase(p)
	var zn := b.get_u8()
	for i in mini(zn, sim.zones.size()):
		var z := sim.zones[i]
		var new_owner := b.get_8()
		var capturer := b.get_8()
		var cap_al := b.get_8()
		var progress := b.get_u8() / 255.0
		if sim._got_snapshot and new_owner != z.owner:
			sim.zone_captured.emit(z, new_owner)
		elif sim._got_snapshot and z.progress == 0.0 and progress > 0.0 and z.owner != Simulation.NEUTRAL:
			sim.zone_under_attack.emit(z, capturer)
		z.owner = new_owner
		z.capturer = capturer
		z.capture_alliance = cap_al
		z.progress = progress
		z.rally = _get_pos(b, sim)
		z.sea_rally = _get_pos(b, sim)
		z.queue.clear()
		for q in b.get_u8():
			var type: String = UnitTypes.ORDER[b.get_u8()]
			z.queue.append({"type": type, "t": b.get_u16() / 1000.0})
	sim._got_snapshot = true
	if w != sim.winner and w != Simulation.NO_WINNER:
		sim.winner = w
		sim.game_over.emit(w)


static func _apply_units(sim: Simulation, b: StreamPeerBuffer, touched: Array[int]) -> void:
	var lo := b.get_u32()
	var hi := b.get_u32()
	var count := b.get_u16()
	var seen := {}
	var carriers := {}
	for i in count:
		var id := b.get_u32()
		var flags := b.get_u8()
		seen[id] = true
		var u: SimUnit = sim._by_id.get(id)
		if flags & FLAG_SAME:
			if u != null:
				u.moving = false
				u.swing = 0.0
				u.flash = 0.0
				touched.append(id)
			continue
		var owner := b.get_8()
		var type: String = UnitTypes.ORDER[b.get_u8()]
		var pos := _get_pos(b, sim)
		var hp_frac := b.get_u16() / 65535.0
		var facing := b.get_u8() / 255.0 * TAU
		var swing := b.get_u8() / 255.0 * 0.25
		var flash := b.get_u8() / 255.0 * 0.15
		var last_hit := b.get_8()
		var carrier := b.get_u32() if flags & FLAG_CARRIED else 0
		if u == null:
			u = sim._add_unit(owner, type, pos, id)
		u.pos = pos
		u.hp = maxf(0.001, hp_frac * u.stats.hp)
		u.facing = facing
		u.moving = flags & FLAG_MOVING != 0
		u.swing = swing
		u.flash = flash
		u.last_hit_by = last_hit
		carriers[id] = carrier
		touched.append(id)
	# Boarding / landing: keep boats' cargo lists in step with their passengers.
	for id in carriers:
		var u: SimUnit = sim._by_id.get(id)
		if u.carrier != carriers[id]:
			var old: SimUnit = sim._by_id.get(u.carrier)
			if old != null:
				old.cargo.erase(id)
			u.carrier = carriers[id]
			var boat: SimUnit = sim._by_id.get(u.carrier)
			if boat != null and not boat.cargo.has(id):
				boat.cargo.append(id)
	# Units in this id range that the host no longer has are gone.
	for u in sim.units:
		if u.id >= lo and u.id <= hi and not seen.has(u.id):
			u.hp = 0.0
	sim._remove_dead()


static func _apply_shots(sim: Simulation, b: StreamPeerBuffer) -> void:
	var lo := b.get_u32()
	var hi := b.get_u32()
	var count := b.get_u16()
	var kept: Array[Dictionary] = []
	for s in sim.shots:
		if s.id < lo or s.id > hi:
			kept.append(s)
	for i in count:
		var s := {"id": b.get_u32(), "from": _get_pos(b, sim), "last": _get_pos(b, sim)}
		s.t = b.get_u16() / 1000.0
		s.dur = b.get_u16() / 1000.0
		s.kind = SHOT_KINDS[clampi(b.get_u8(), 0, SHOT_KINDS.size() - 1)]
		kept.append(s)
	sim.shots = kept
