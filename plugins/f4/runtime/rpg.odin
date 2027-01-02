package f4

import "core:fmt"
import "core:math"
import "core:strings"
import port "project:plugins/f4/runtime/port"

// Well-known Fallout 4 FormIDs (Fallout4.esm)
FO4_CAPS_ID      :: u32(0x0000_000f)
FO4_STIMPAK_ID   :: u32(0x0002_3736)
FO4_RADAWAY_ID   :: u32(0x0002_3742)
FO4_WATER_ID     :: u32(0x0003_66c0)
FO4_PISTOL10_ID  :: u32(0x0000_4822)
FO4_AMMO10MM_ID  :: u32(0x0001_f276)
FO4_VAULTSUIT_ID :: u32(0x0001_eed7)

Actor_Value_Id :: enum u8 {
	Strength,
	Perception,
	Endurance,
	Charisma,
	Intelligence,
	Agility,
	Luck,
	Health,
	ActionPoints,
	Rads,
	CarryWeight,
	DamageResist,
	EnergyResist,
	RadResist,
	Experience,
	LimbHead,
	LimbTorso,
	LimbLArm,
	LimbRArm,
	LimbLLeg,
	LimbRLeg,
}

Actor_Value_Slot :: struct {
	base:      f32,
	permanent: f32,
	temporary: f32,
	damage:    f32,
}

Active_Effect :: struct {
	mgef_id:        u32,
	av:             Actor_Value_Id,
	magnitude:      f32,
	remaining_s:    f32,
	is_restore:     bool,
	is_detrimental: bool,
	applied_temp:   bool,
	name:           string,
}

F4_Perk_Entry :: struct {
	form_id:     u32,
	name:        string,
	dmg_mult:    f32,
	carry_bonus: f32,
	lock_tier:   i32,
	hack_tier:   i32,
}

F4_Inv_Entry :: struct {
	form_id:      u32,
	kind:         port.FourCC,
	name:         string,
	count:        i32,
	weight:       f32,
	value:        u32,
	damage:       f32,
	armor_rating: f32,
	ammo_id:      u32,
	equipped:     bool,
}

F4_RPG_State :: struct {
	initialized:      bool,
	level:            i32,
	xp:               f32,
	xp_next:          f32,
	perk_points:      i32,
	caps:             i32,
	total_weight:     f32,
	avs:              [Actor_Value_Id]Actor_Value_Slot,
	effects:          [dynamic]Active_Effect,
	perks:            [dynamic]F4_Perk_Entry,
	items:            [dynamic]F4_Inv_Entry,
	ammo_counts:      map[u32]i32,
	looted_conts:     map[u32]bool,
	inv_filter:       i32, // 0=ALL, 1=WEAP, 2=ARMO, 3=ALCH, 4=MISC, 5=AMMO
	inv_page:         i32,
	visible_indices:  [6]i32, // maps UI button 0..5 -> index in rpg.items (-1 if empty)
}

@(private="package")
rpg_destroy :: proc(rpg: ^F4_RPG_State) {
	for ef in rpg.effects {delete(ef.name)}
	delete(rpg.effects)
	for pk in rpg.perks {delete(pk.name)}
	delete(rpg.perks)
	for it in rpg.items {delete(it.name)}
	delete(rpg.items)
	delete(rpg.ammo_counts)
	delete(rpg.looted_conts)
	rpg^ = {}
}

@(private="package")
rpg_av_max :: proc(rpg: ^F4_RPG_State, id: Actor_Value_Id) -> f32 {
	s := rpg.avs[id]
	return s.base + s.permanent + s.temporary
}

@(private="package")
rpg_av_current :: proc(rpg: ^F4_RPG_State, id: Actor_Value_Id) -> f32 {
	s := rpg.avs[id]
	mx := s.base + s.permanent + s.temporary
	if id == .Health {
		rads := clamp(rpg_av_max(rpg, .Rads), 0.0, 950.0)
		eff_max := max(mx * (1.0 - rads / 1000.0), 1.0)
		return clamp(eff_max - s.damage, 0.0, eff_max)
	}
	return max(mx - s.damage, 0.0)
}

@(private="package")
rpg_recalc_derived :: proc(rpg: ^F4_RPG_State) {
	end_v := max(rpg_av_max(rpg, .Endurance), 1.0)
	agi_v := max(rpg_av_max(rpg, .Agility), 1.0)
	str_v := max(rpg_av_max(rpg, .Strength), 1.0)
	lv := f32(max(rpg.level, 1))

	carry_perk := f32(0)
	for pk in rpg.perks {carry_perk += pk.carry_bonus}

	// Authentic Fallout 4 derived ActorValue formulas
	rpg.avs[.Health].base = 80.0 + end_v * 5.0 + (lv - 1.0) * (2.5 + end_v * 0.5)
	rpg.avs[.ActionPoints].base = 60.0 + agi_v * 10.0
	rpg.avs[.CarryWeight].base = 200.0 + str_v * 10.0 + carry_perk

	// Recompute total weight and equipped armor DR
	tot_w := f32(0)
	tot_dr := f32(0)
	for it in rpg.items {
		tot_w += it.weight * f32(max(it.count, 0))
		if it.equipped && it.kind == port.TAG_ARMO {
			tot_dr += it.armor_rating
		}
	}
	rpg.total_weight = tot_w
	rpg.avs[.DamageResist].base = tot_dr
	rpg.avs[.EnergyResist].base = tot_dr * 0.65
	rpg.xp_next = f32(75 * max(rpg.level, 1) + 125)
}

@(private="package")
rpg_damage_multiplier :: proc(rpg: ^F4_RPG_State) -> f32 {
	m := f32(1.0)
	for pk in rpg.perks {
		if pk.dmg_mult > 0 {m *= pk.dmg_mult}
	}
	return m
}

@(private="package")
rpg_add_xp :: proc(rpg: ^F4_RPG_State, amount: f32) -> (leveled_up: bool) {
	if amount <= 0 {return false}
	rpg.xp += amount
	rpg.avs[.Experience].base = rpg.xp
	for rpg.xp >= rpg.xp_next && rpg.xp_next > 0 {
		rpg.xp -= rpg.xp_next
		rpg.level += 1
		rpg.perk_points += 1
		leveled_up = true
		rpg_recalc_derived(rpg)
		// Full heal on level-up (authentic Fallout 4 behavior)
		rpg.avs[.Health].damage = 0
	}
	return leveled_up
}

@(private="package")
rpg_grant_perk :: proc(rpg: ^F4_RPG_State, form_id: u32, name: string, dmg_mult: f32 = 1.0, carry_bonus: f32 = 0.0, lock_tier: i32 = 0, hack_tier: i32 = 0) {
	for pk in rpg.perks {
		if pk.form_id != 0 && pk.form_id == form_id {return}
	}
	append(&rpg.perks, F4_Perk_Entry{
		form_id     = form_id,
		name        = strings.clone(name),
		dmg_mult    = dmg_mult,
		carry_bonus = carry_bonus,
		lock_tier   = lock_tier,
		hack_tier   = hack_tier,
	})
	rpg_recalc_derived(rpg)
}

@(private="file")
rpg_lookup_name :: proc(cache: ^F4_Cache, rec: port.Form_Record) -> string {
	if rec.full_id != 0 {
		if s, ok := port.strings_lookup(&cache.strings, rec.full_id); ok && s != "" {return s}
	}
	if rec.full_text != "" {return rec.full_text}
	if rec.edid != "" {return rec.edid}
	return "Item"
}

@(private="package")
rpg_add_item :: proc(cache: ^F4_Cache, form_id: u32, count: i32, equipped := false) -> bool {
	if cache == nil || form_id == 0 || count <= 0 {return false}
	rpg := &cache.rpg

	if form_id == FO4_CAPS_ID {
		rpg.caps += count
		return true
	}

	rec, rok := port.esm_find_by_id(&cache.esm, form_id)
	if !rok {return false}
	if rec.kind != port.TAG_WEAP && rec.kind != port.TAG_ARMO && rec.kind != port.TAG_ALCH && rec.kind != port.TAG_MISC && rec.kind != port.TAG_AMMO {
		return false
	}

	if rec.kind == port.TAG_AMMO {
		rpg.ammo_counts[form_id] = rpg.ammo_counts[form_id] + count
	}

	// Stack if already present
	for &it in rpg.items {
		if it.form_id == form_id {
			it.count += count
			if equipped {it.equipped = true}
			rpg_recalc_derived(rpg)
			return true
		}
	}

	scratch := make([dynamic]u8, 0, 2048, context.temp_allocator)
	st, _ := port.esm_decode_item_stats(&cache.esm, rec, &scratch)
	nm := rpg_lookup_name(cache, rec)
	if nm == "" {nm = rec.edid}

	append(&rpg.items, F4_Inv_Entry{
		form_id      = form_id,
		kind         = rec.kind,
		name         = strings.clone(nm),
		count        = count,
		weight       = st.weight,
		value        = st.value,
		damage       = st.damage,
		armor_rating = st.armor_rating,
		ammo_id      = st.ammo_id,
		equipped     = equipped,
	})
	rpg_recalc_derived(rpg)
	return true
}

@(private="package")
rpg_remove_item :: proc(cache: ^F4_Cache, idx: int, count: i32 = 1) -> bool {
	rpg := &cache.rpg
	if idx < 0 || idx >= len(rpg.items) || count <= 0 {return false}
	it := &rpg.items[idx]
	if it.kind == port.TAG_AMMO {
		rpg.ammo_counts[it.form_id] = max(rpg.ammo_counts[it.form_id] - count, 0)
	}
	it.count -= count
	if it.count <= 0 {
		delete(it.name)
		ordered_remove(&rpg.items, idx)
	}
	rpg_recalc_derived(rpg)
	return true
}

@(private="package")
rpg_init_for_world :: proc(cache: ^F4_Cache) {
	if cache == nil {return}
	rpg := &cache.rpg
	rpg_destroy(rpg)
	rpg.initialized = true
	rpg.level = cache.has_fos && cache.fos.player_level > 0 ? i32(cache.fos.player_level) : 1
	rpg.caps = 50

	// Authentic Fallout 4 S.P.E.C.I.A.L. base attributes (28 points total)
	rpg.avs[.Strength].base = 5
	rpg.avs[.Perception].base = 5
	rpg.avs[.Endurance].base = 4
	rpg.avs[.Charisma].base = 6
	rpg.avs[.Intelligence].base = 6
	rpg.avs[.Agility].base = 5
	rpg.avs[.Luck].base = 4
	for limb in ([?]Actor_Value_Id{.LimbHead, .LimbTorso, .LimbLArm, .LimbRArm, .LimbLLeg, .LimbRLeg}) {
		rpg.avs[limb].base = 100.0
	}

	// Populate inventory from real .fos PlayerRef ChangeForms + active equipped state
	equipped_set := make(map[u32]bool, 32, context.temp_allocator)
	if cache.has_fos {
		for fid in cache.fos.actor_state_ref_ids {
			equipped_set[fid] = true
		}
		if cache.equipped_weapon_id != 0 {
			equipped_set[cache.equipped_weapon_id] = true
		}
		for fid in cache.fos.actor_state_ref_ids {
			if rec, rok := port.esm_find_by_id(&cache.esm, fid); rok {
				if rec.kind == port.TAG_WEAP || rec.kind == port.TAG_ARMO {
					rpg_add_item(cache, fid, 1, equipped = true)
				}
			}
		}
		equipped_armo_cnt := 0
		for fid in cache.fos.player_ref_ids {
			if rec, rok := port.esm_find_by_id(&cache.esm, fid); rok {
				switch rec.kind {
				case port.TAG_WEAP:
					rpg_add_item(cache, fid, 1, equipped = equipped_set[fid])
				case port.TAG_ARMO:
					eq := equipped_set[fid]
					if !eq && equipped_armo_cnt < 9 {
						low_ed := strings.to_lower(rec.edid, context.temp_allocator)
						if !strings.contains(low_ed, "supermutant") && !strings.contains(low_ed, "powerarmor") &&
							!strings.contains(low_ed, "ring") && !strings.contains(low_ed, "glasses") &&
							!strings.contains(low_ed, "raidermod") && !strings.contains(low_ed, "pipboy") &&
							rec.arma_ids[0] != 0 {
							eq = true
							equipped_armo_cnt += 1
						}
					}
					rpg_add_item(cache, fid, 1, equipped = eq)
				case port.TAG_ALCH:
					rpg_add_item(cache, fid, 2, equipped = false)
				case port.TAG_AMMO:
					rpg_add_item(cache, fid, 24, equipped = false)
				case port.TAG_MISC:
					rpg_add_item(cache, fid, 1, equipped = false)
				}
			}
		}
	}

	// Ensure essential consumables and starter loadout when starting a New Game or sparse save
	has_weap := false
	has_stimpak := false
	for it in rpg.items {
		if it.kind == port.TAG_WEAP {has_weap = true}
		if it.form_id == FO4_STIMPAK_ID {has_stimpak = true}
	}
	if !has_weap {
		rpg_add_item(cache, FO4_PISTOL10_ID, 1, equipped = true)
		rpg_add_item(cache, FO4_AMMO10MM_ID, 36, equipped = false)
		rpg_add_item(cache, FO4_VAULTSUIT_ID, 1, equipped = true)
	}
	if !has_stimpak {
		rpg_add_item(cache, FO4_STIMPAK_ID, 4, equipped = false)
		rpg_add_item(cache, FO4_RADAWAY_ID, 2, equipped = false)
		rpg_add_item(cache, FO4_WATER_ID, 3, equipped = false)
	}

	// Ensure equipped weapon has matching ammo in reserve
	for it in rpg.items {
		if it.equipped && it.kind == port.TAG_WEAP && it.ammo_id != 0 {
			if rpg.ammo_counts[it.ammo_id] == 0 {
				rpg_add_item(cache, it.ammo_id, 36, equipped = false)
			}
			break
		}
	}

	rpg_recalc_derived(rpg)
	fmt.printfln("[f4] RPG initialized: lv=%d HP=%.0f AP=%.0f CW=%.0f DR=%.0f items=%d caps=%d",
		rpg.level, rpg_av_max(rpg, .Health), rpg_av_max(rpg, .ActionPoints),
		rpg_av_max(rpg, .CarryWeight), rpg_av_max(rpg, .DamageResist), len(rpg.items), rpg.caps)
}

@(private="file")
infer_mgef_av :: proc(edid: string, primary_av: u32) -> (av: Actor_Value_Id, is_restore: bool) {
	low := strings.to_lower(edid, context.temp_allocator)
	if strings.contains(low, "rad") && (strings.contains(low, "cure") || strings.contains(low, "away") || strings.contains(low, "restore")) {
		return .Rads, true
	}
	if strings.contains(low, "rad") {return .Rads, false}
	if strings.contains(low, "ap") || strings.contains(low, "actionpoint") || strings.contains(low, "stamina") {
		return .ActionPoints, true
	}
	if strings.contains(low, "strength") {return .Strength, false}
	if strings.contains(low, "perception") {return .Perception, false}
	if strings.contains(low, "endurance") {return .Endurance, false}
	if strings.contains(low, "charisma") {return .Charisma, false}
	if strings.contains(low, "intelligence") {return .Intelligence, false}
	if strings.contains(low, "agility") {return .Agility, false}
	if strings.contains(low, "luck") {return .Luck, false}
	if strings.contains(low, "carry") {return .CarryWeight, false}
	if strings.contains(low, "resist") || strings.contains(low, "armor") {return .DamageResist, false}
	_ = primary_av
	return .Health, true
}

// Consumes an ALCH item, decoding its real ESM EFID/EFIT + MGEF effects into ActiveEffects.
@(private="package")
rpg_consume_alch :: proc(cache: ^F4_Cache, idx: int) -> string {
	rpg := &cache.rpg
	if idx < 0 || idx >= len(rpg.items) {return ""}
	it := rpg.items[idx]
	if it.kind != port.TAG_ALCH {return ""}
	item_name := strings.clone(it.name, context.temp_allocator)

	applied := 0
	if rec, rok := port.esm_find_by_id(&cache.esm, it.form_id); rok {
		scratch := make([dynamic]u8, 0, 2048, context.temp_allocator)
		if effs, eok := port.esm_decode_alch_effects(&cache.esm, rec, &scratch, context.temp_allocator); eok {
			for ef in effs {
				mrec, mok := port.esm_find_by_id(&cache.esm, ef.mgef_id)
				if !mok {continue}
				minfo, _ := port.esm_decode_mgef(&cache.esm, mrec, &scratch)
				av, is_rest := infer_mgef_av(mrec.edid, minfo.primary_av)
				mag := ef.magnitude > 0 ? ef.magnitude : 25.0
				dur := f32(ef.duration)
				if dur <= 1.0 {
					// Instant effect
					if av == .Health {
						if minfo.is_detrimental {
							rpg.avs[.Health].damage += mag
						} else {
							rpg.avs[.Health].damage = max(rpg.avs[.Health].damage - mag, 0)
						}
					} else if av == .Rads {
						if is_rest {
							rpg.avs[.Rads].base = max(rpg.avs[.Rads].base - mag, 0)
						} else {
							rpg.avs[.Rads].base = min(rpg.avs[.Rads].base + mag, 950.0)
						}
					} else if av == .ActionPoints {
						rpg.avs[.ActionPoints].damage = max(rpg.avs[.ActionPoints].damage - mag, 0)
					}
				} else {
					ae := Active_Effect{
						mgef_id        = ef.mgef_id,
						av             = av,
						magnitude      = mag,
						remaining_s    = dur,
						is_restore     = is_rest,
						is_detrimental = minfo.is_detrimental,
						name           = strings.clone(mrec.edid),
					}
					if !is_rest && av != .Health && av != .Rads && av != .ActionPoints {
						rpg.avs[av].temporary += minfo.is_detrimental ? -mag : mag
						ae.applied_temp = true
					}
					append(&rpg.effects, ae)
				}
				applied += 1
			}
		}
	}
	if applied == 0 {
		// Fallback for Stimpak/RadAway if MGEF decode had 0 entries
		if it.form_id == FO4_RADAWAY_ID {
			rpg.avs[.Rads].base = max(rpg.avs[.Rads].base - 300.0, 0)
		} else {
			rpg.avs[.Health].damage = max(rpg.avs[.Health].damage - 35.0, 0)
		}
	}

	rpg_remove_item(cache, idx, 1)
	rpg_recalc_derived(rpg)
	return fmt.tprintf("USED %s", strings.to_upper(item_name, context.temp_allocator))
}

@(private="package")
rpg_tick_effects :: proc(rpg: ^F4_RPG_State, dt: f32) {
	if !rpg.initialized || len(rpg.effects) == 0 {return}
	dirty := false
	for i := len(rpg.effects) - 1; i >= 0; i -= 1 {
		ef := &rpg.effects[i]
		step := min(dt, ef.remaining_s)
		ef.remaining_s -= step

		if ef.av == .Health {
			if ef.is_detrimental {
				rpg.avs[.Health].damage += ef.magnitude * step
			} else {
				rpg.avs[.Health].damage = max(rpg.avs[.Health].damage - ef.magnitude * step, 0)
			}
		} else if ef.av == .Rads {
			if ef.is_restore {
				rpg.avs[.Rads].base = max(rpg.avs[.Rads].base - ef.magnitude * step, 0)
			} else {
				rpg.avs[.Rads].base = min(rpg.avs[.Rads].base + ef.magnitude * step, 950.0)
			}
		} else if ef.av == .ActionPoints {
			rpg.avs[.ActionPoints].damage = max(rpg.avs[.ActionPoints].damage - ef.magnitude * step, 0)
		}

		if ef.remaining_s <= 0 {
			if ef.applied_temp {
				rpg.avs[ef.av].temporary -= ef.is_detrimental ? -ef.magnitude : ef.magnitude
				dirty = true
			}
			delete(ef.name)
			unordered_remove(&rpg.effects, i)
		}
	}
	if dirty {rpg_recalc_derived(rpg)}
}

// Live equip / unequip or consume an inventory item from Pip-Boy INV.
@(private="package")
rpg_use_or_equip_item :: proc(cache: ^F4_Cache, idx: int) -> string {
	rpg := &cache.rpg
	if idx < 0 || idx >= len(rpg.items) {return ""}
	it := &rpg.items[idx]

	switch it.kind {
	case port.TAG_ALCH:
		return rpg_consume_alch(cache, idx)
	case port.TAG_WEAP:
		was_eq := it.equipped
		for &other in rpg.items {
			if other.kind == port.TAG_WEAP {other.equipped = false}
		}
		if !was_eq {
			it.equipped = true
			cache.equipped_weapon_id = it.form_id
			cache.weapon_drawn = true
			delete(cache.equipped_weapon_name)
			cache.equipped_weapon_name = strings.clone(it.name)
			f4_sync_equipped_weapon_anims_for_id(cache, it.form_id)
			cache.player_visual_built = false // rebuild 3D weapon mesh immediately
			return fmt.tprintf("EQUIPPED %s", strings.to_upper(it.name, context.temp_allocator))
		} else {
			cache.equipped_weapon_id = 0
			cache.weapon_drawn = false
			delete(cache.equipped_weapon_name)
			cache.equipped_weapon_name = ""
			cache.player_visual_built = false
			return fmt.tprintf("UNEQUIPPED %s", strings.to_upper(it.name, context.temp_allocator))
		}
	case port.TAG_ARMO:
		it.equipped = !it.equipped
		rpg_recalc_derived(rpg)
		cache.player_visual_built = false // rebuild 3D armor meshes immediately
		verb := it.equipped ? "EQUIPPED" : "UNEQUIPPED"
		return fmt.tprintf("%s %s (DR %.0f)", verb, strings.to_upper(it.name, context.temp_allocator), rpg_av_max(rpg, .DamageResist))
	}
	return fmt.tprintf("INSPECTED %s (WT %.1f / VAL %d)", strings.to_upper(it.name, context.temp_allocator), it.weight, it.value)
}

// Loots a CONT or dead NPC_ record (resolving CNTO + LVLI) into the player's BGSInventoryList.
@(private="package")
rpg_loot_container :: proc(cache: ^F4_Cache, ref_form_id, base_form_id: u32, label: string) -> string {
	rpg := &cache.rpg
	if rpg.looted_conts[ref_form_id] {
		return fmt.tprintf("%s (Empty)", label)
	}
	rpg.looted_conts[ref_form_id] = true

	rec, rok := port.esm_find_by_id(&cache.esm, base_form_id)
	if !rok {return fmt.tprintf("%s (Empty)", label)}

	scratch := make([dynamic]u8, 0, 4096, context.temp_allocator)
	raw_entries, eok := port.esm_decode_container_items(&cache.esm, rec, &scratch, context.temp_allocator)
	if !eok || len(raw_entries) == 0 {
		return fmt.tprintf("%s (Empty)", label)
	}

	resolved := make([dynamic]port.Container_Entry, 0, 16, context.temp_allocator)
	seed := ref_form_id ~ 0x9e3779b9
	for ent in raw_entries {
		if erec, ok := port.esm_find_by_id(&cache.esm, ent.item_id); ok && erec.kind == port.TAG_LVLI {
			for _ in 0 ..< min(ent.count, 4) {
				port.esm_resolve_lvli(&cache.esm, ent.item_id, rpg.level, &seed, &resolved)
			}
		} else {
			append(&resolved, ent)
		}
	}

	added_items := 0
	added_caps := i32(0)
	for ent in resolved {
		if ent.item_id == FO4_CAPS_ID {
			rpg.caps += ent.count
			added_caps += ent.count
			added_items += 1
		} else if rpg_add_item(cache, ent.item_id, ent.count, false) {
			added_items += 1
		}
	}
	if added_items == 0 {
		return fmt.tprintf("%s (Empty)", label)
	}
	if added_caps > 0 {
		return fmt.tprintf("Looted %s: +%d items (+%d Caps)", label, added_items, added_caps)
	}
	return fmt.tprintf("Looted %s: +%d items", label, added_items)
}

@(private="package")
rpg_use_stimpak :: proc(cache: ^F4_Cache) -> string {
	for it, idx in cache.rpg.items {
		if it.form_id == FO4_STIMPAK_ID {
			return rpg_consume_alch(cache, idx)
		}
	}
	return "NO STIMPAKS IN INVENTORY"
}
