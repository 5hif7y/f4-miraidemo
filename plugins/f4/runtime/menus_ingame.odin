package f4

import "core:fmt"
import "core:math"
import "core:strings"
import mixer "mirai:audio"
import "mirai:core"
import "mirai:std/base"
import port "project:plugins/f4/runtime/port"

F4_INGAME_UI_HEX :: "f4000000000000000000000000000004"

F4_Modal_Kind :: enum i32 {
	None      = 0,
	Container = 1,
	Dialogue  = 2,
	Terminal  = 3,
	Lockpick  = 4,
	LevelUp   = 5,
	Favorites = 6,
	Wait      = 7,
}

F4_Modal_Action :: enum u8 {
	None,
	Close,
	TakeAll,
	Left0,
	Left1,
	Left2,
	Left3,
	Left4,
	Right0,
	Right1,
	Right2,
	Right3,
	Right4,
	Opt0,
	Opt1,
	Opt2,
	Opt3,
	Opt4,
	Opt5,
}

@(storage,life="transient",shared)
F4_Modal :: struct {
	open:        bool,
	kind:        i32, // F4_Modal_Kind
	is_barter:   bool,
	action:      F4_Modal_Action,
	left_count:  i32,
	right_count: i32,
	progress:    f32,
	title:       [64]u8  `mirai:"text"`,
	subtitle:    [96]u8  `mirai:"text"`,
	left_hdr:    [48]u8  `mirai:"text"`,
	right_hdr:   [48]u8  `mirai:"text"`,
	left0:       [64]u8  `mirai:"text"`,
	left1:       [64]u8  `mirai:"text"`,
	left2:       [64]u8  `mirai:"text"`,
	left3:       [64]u8  `mirai:"text"`,
	left4:       [64]u8  `mirai:"text"`,
	right0:      [64]u8  `mirai:"text"`,
	right1:      [64]u8  `mirai:"text"`,
	right2:      [64]u8  `mirai:"text"`,
	right3:      [64]u8  `mirai:"text"`,
	right4:      [64]u8  `mirai:"text"`,
	body0:       [192]u8 `mirai:"text"`,
	body1:       [160]u8 `mirai:"text"`,
	opt0:        [64]u8  `mirai:"text"`,
	opt1:        [64]u8  `mirai:"text"`,
	opt2:        [64]u8  `mirai:"text"`,
	opt3:        [64]u8  `mirai:"text"`,
	opt4:        [64]u8  `mirai:"text"`,
	opt5:        [64]u8  `mirai:"text"`,
	status:      [96]u8  `mirai:"text"`,
}

F4_Modal_State :: struct {
	// Container / Barter
	cont_ref_id:   u32,
	cont_base_id:  u32,
	cont_label:    string,
	is_barter:     bool,
	// Dialogue
	dlg_npc_ref:   u32,
	dlg_npc_base:  u32,
	dlg_npc_name:  string,
	dlg_persuaded: bool,
	// Terminal + Hacking
	term_ref_id:   u32,
	term_base_id:  u32,
	term_locked:   bool,
	term_attempts: i32,
	term_secret:   i32,
	term_words:    [6]string,
	term_selected: i32,
	// Lockpicking
	lock_ref_id:   u32,
	lock_level:    u8,
	lock_label:    string,
	lock_angle:    f32, // -90 .. +90
	lock_sweet:    f32, // -75 .. +75
	lock_fails:    i32,
	// Favorites
	fav_indices:   [6]i32,
	// Wait
	wait_hours:    i32,
}

@(private="file")
g_hack_words :: [6]string{"VAULT", "LASER", "RAIDS", "STEEL", "RADAR", "POWER"}

@(private="package")
modal_state_free :: proc(st: ^F4_Modal_State) {
	delete(st.cont_label)
	delete(st.dlg_npc_name)
	delete(st.lock_label)
	st^ = {}
}

// Populates & caches the concrete item list for a CONT or NPC_ (CNTO + LVLI) for Quick-Loot and Transfer.
@(private="package")
modal_get_or_populate_container :: proc(cache: ^F4_Cache, ref_form_id, base_form_id: u32) -> ^[dynamic]F4_Inv_Entry {
	if cache == nil || ref_form_id == 0 {return nil}
	if existing, ok := &cache.container_loot[ref_form_id]; ok {
		return existing
	}

	items := make([dynamic]F4_Inv_Entry, 0, 8)
	if rec, rok := port.esm_find_by_id(&cache.esm, base_form_id); rok {
		scratch := make([dynamic]u8, 0, 4096, context.temp_allocator)
		if raw_ents, eok := port.esm_decode_container_items(&cache.esm, rec, &scratch, context.temp_allocator); eok {
			resolved := make([dynamic]port.Container_Entry, 0, 16, context.temp_allocator)
			seed := ref_form_id ~ 0x9e3779b9
			for ent in raw_ents {
				if erec, ok := port.esm_find_by_id(&cache.esm, ent.item_id); ok && erec.kind == port.TAG_LVLI {
					for _ in 0 ..< min(ent.count, 3) {
						port.esm_resolve_lvli(&cache.esm, ent.item_id, max(cache.rpg.level, 1), &seed, &resolved)
					}
				} else {
					append(&resolved, ent)
				}
			}
			for ent in resolved {
				if ent.item_id == FO4_CAPS_ID {
					append(&items, F4_Inv_Entry{
						form_id = FO4_CAPS_ID,
						kind    = port.TAG_MISC,
						name    = strings.clone("Bottlecap"),
						count   = max(ent.count, 1),
						value   = 1,
					})
					continue
				}
				irec, iok := port.esm_find_by_id(&cache.esm, ent.item_id)
				if !iok {continue}
				if irec.kind != port.TAG_WEAP && irec.kind != port.TAG_ARMO && irec.kind != port.TAG_ALCH && irec.kind != port.TAG_MISC && irec.kind != port.TAG_AMMO {
					continue
				}
				st, _ := port.esm_decode_item_stats(&cache.esm, irec, &scratch)
				nm := irec.edid
				if irec.full_id != 0 {
					if s, sok := port.strings_lookup(&cache.strings, irec.full_id); sok && s != "" {nm = s}
				} else if irec.full_text != "" {
					nm = irec.full_text
				}
				append(&items, F4_Inv_Entry{
					form_id      = ent.item_id,
					kind         = irec.kind,
					name         = strings.clone(nm),
					count        = max(ent.count, 1),
					weight       = st.weight,
					value        = max(st.value, 5),
					damage       = st.damage,
					armor_rating = st.armor_rating,
					ammo_id      = st.ammo_id,
				})
				if len(items) >= 12 {break}
			}
		}
	}

	// Ensure merchants/barterable NPCs always carry useful wasteland supplies if their CNTO was empty
	if len(items) == 0 {
		if rec, rok := port.esm_find_by_id(&cache.esm, base_form_id); rok && rec.kind == port.TAG_NPC {
			append(&items, F4_Inv_Entry{form_id = FO4_STIMPAK_ID, kind = port.TAG_ALCH, name = strings.clone("Stimpak"), count = 3, weight = 0.1, value = 48})
			append(&items, F4_Inv_Entry{form_id = FO4_RADAWAY_ID, kind = port.TAG_ALCH, name = strings.clone("RadAway"), count = 2, weight = 0.1, value = 60})
			append(&items, F4_Inv_Entry{form_id = FO4_AMMO10MM_ID, kind = port.TAG_AMMO, name = strings.clone("10mm Round"), count = 24, weight = 0.0, value = 2})
		}
	}

	cache.container_loot[ref_form_id] = items
	return &cache.container_loot[ref_form_id]
}

@(private="package")
modal_open_container :: proc(cache: ^F4_Cache, modal: ^F4_Modal, ref_id, base_id: u32, label: string, is_barter: bool) {
	if cache == nil || modal == nil {return}
	_ = modal_get_or_populate_container(cache, ref_id, base_id)
	delete(cache.modal_state.cont_label)
	cache.modal_state.cont_ref_id = ref_id
	cache.modal_state.cont_base_id = base_id
	cache.modal_state.cont_label = strings.clone(label)
	cache.modal_state.is_barter = is_barter
	modal.open = true
	modal.kind = i32(F4_Modal_Kind.Container)
	modal.is_barter = is_barter
	base.text_set(modal.status[:], is_barter ? "CLICK LEFT TO BUY, RIGHT TO SELL" : "CLICK LEFT TO TAKE, RIGHT TO STORE")
}

@(private="package")
modal_open_dialogue :: proc(cache: ^F4_Cache, modal: ^F4_Modal, npc_ref, npc_base: u32, npc_name: string) {
	if cache == nil || modal == nil {return}
	delete(cache.modal_state.dlg_npc_name)
	cache.modal_state.dlg_npc_ref = npc_ref
	cache.modal_state.dlg_npc_base = npc_base
	cache.modal_state.dlg_npc_name = strings.clone(npc_name)
	cache.modal_state.dlg_persuaded = false
	modal.open = true
	modal.kind = i32(F4_Modal_Kind.Dialogue)
	base.text_set(modal.body0[:], fmt.tprintf("%s: \"Rough days in the Commonwealth. What do you need?\"", npc_name))
	base.text_set(modal.status[:], "SELECT A DIALOGUE RESPONSE")
}

@(private="package")
modal_open_terminal :: proc(cache: ^F4_Cache, modal: ^F4_Modal, ref_id, base_id: u32, lock_level: u8) {
	if cache == nil || modal == nil {return}
	cache.modal_state.term_ref_id = ref_id
	cache.modal_state.term_base_id = base_id
	cache.modal_state.term_locked = lock_level > 0 && !cache.unlocked_refs[ref_id]
	cache.modal_state.term_attempts = 4
	cache.modal_state.term_secret = i32((ref_id ~ 0x5a5a) % 6)
	cache.modal_state.term_words = g_hack_words
	cache.modal_state.term_selected = -1
	modal.open = true
	modal.kind = i32(F4_Modal_Kind.Terminal)
	base.text_set(modal.status[:], cache.modal_state.term_locked ? "ROBCO SECURITY LOCKOUT — GUESS THE 5-LETTER PASSWORD" : "ROBCO INDUSTRIES UNIFIED OPERATING SYSTEM")
}

@(private="package")
modal_open_lockpick :: proc(cache: ^F4_Cache, modal: ^F4_Modal, ref_id: u32, lock_level: u8, label: string) {
	if cache == nil || modal == nil {return}
	delete(cache.modal_state.lock_label)
	cache.modal_state.lock_ref_id = ref_id
	cache.modal_state.lock_level = lock_level
	cache.modal_state.lock_label = strings.clone(label)
	cache.modal_state.lock_angle = 0.0
	cache.modal_state.lock_sweet = f32(i32((ref_id * 37) % 150) - 75)
	cache.modal_state.lock_fails = 0
	if cache.bobby_pins <= 0 {cache.bobby_pins = 12}
	modal.open = true
	modal.kind = i32(F4_Modal_Kind.Lockpick)
	modal.progress = 0.0
	base.text_set(modal.status[:], "ADJUST BOBBY PIN ANGLE AND TURN LOCK")
}

@(private="package")
modal_open_levelup :: proc(cache: ^F4_Cache, modal: ^F4_Modal) {
	if cache == nil || modal == nil {return}
	modal.open = true
	modal.kind = i32(F4_Modal_Kind.LevelUp)
	base.text_set(modal.status[:], fmt.tprintf("PERK POINTS AVAILABLE: %d", cache.rpg.perk_points))
}

@(private="package")
modal_open_favorites :: proc(cache: ^F4_Cache, modal: ^F4_Modal) {
	if cache == nil || modal == nil {return}
	modal.open = true
	modal.kind = i32(F4_Modal_Kind.Favorites)
	base.text_set(modal.status[:], "QUICK FAVORITES CROSS")
}

@(private="package")
modal_open_wait :: proc(cache: ^F4_Cache, modal: ^F4_Modal) {
	if cache == nil || modal == nil {return}
	if cache.modal_state.wait_hours < 1 || cache.modal_state.wait_hours > 24 {
		cache.modal_state.wait_hours = 6
	}
	modal.open = true
	modal.kind = i32(F4_Modal_Kind.Wait)
	base.text_set(modal.status[:], "CHOOSE HOURS TO WAIT / REST")
}

@(private="file")
hack_likeness :: proc(a, b: string) -> int {
	n := min(len(a), len(b))
	cnt := 0
	for i in 0 ..< n {
		if a[i] == b[i] {cnt += 1}
	}
	return cnt
}

@(private="file")
lock_tier_name :: proc(lv: u8) -> string {
	switch {
	case lv <= 25: return "NOVICE"
	case lv <= 50: return "ADVANCED"
	case lv <= 75: return "EXPERT"
	case:          return "MASTER"
	}
}

@(step="frame")
f4_modal_controller :: proc(
	cache: ^F4_Cache,
	modal: ^F4_Modal,
	hud: ^F4_HUD,
	m: ^mixer.Mixer,
) {
	if cache == nil || modal == nil || !modal.open {return}
	st := &cache.modal_state
	kind := F4_Modal_Kind(modal.kind)

	// Process modal button actions
	if modal.action != .None {
		act := modal.action
		modal.action = .None
		if m != nil && cache.sound_ui != {} {mixer.voice_play(m, cache.sound_ui)}

		if act == .Close {
			modal.open = false
			modal.kind = 0
			return
		}

		switch kind {
		case .None:
		case .Container:
			cont_items := modal_get_or_populate_container(cache, st.cont_ref_id, st.cont_base_id)
			if act == .TakeAll && cont_items != nil && !st.is_barter {
				taken := 0
				for it in cont_items^ {
					if rpg_add_item(cache, it.form_id, it.count, false) {taken += 1}
					delete(it.name)
				}
				clear(cont_items)
				base.text_set(modal.status[:], fmt.tprintf("TAKEN %d ITEMS", taken))
				modal.open = false
				modal.kind = 0
				return
			}
			if act >= .Left0 && act <= .Left4 && cont_items != nil {
				idx := int(act) - int(F4_Modal_Action.Left0)
				if idx >= 0 && idx < len(cont_items^) {
					it := cont_items^[idx]
					price := i32(max(it.value, 5))
					if st.is_barter {
						if cache.rpg.caps >= price {
							cache.rpg.caps -= price
							_ = rpg_add_item(cache, it.form_id, 1, false)
							cont_items^[idx].count -= 1
							if cont_items^[idx].count <= 0 {
								delete(cont_items^[idx].name)
								ordered_remove(cont_items, idx)
							}
							base.text_set(modal.status[:], fmt.tprintf("BOUGHT %s (-%d CAPS)", it.name, price))
						} else {
							base.text_set(modal.status[:], fmt.tprintf("NEED %d CAPS (HAVE %d)", price, cache.rpg.caps))
						}
					} else {
						_ = rpg_add_item(cache, it.form_id, it.count, false)
						base.text_set(modal.status[:], fmt.tprintf("TOOK %s (x%d)", it.name, it.count))
						delete(cont_items^[idx].name)
						ordered_remove(cont_items, idx)
					}
				}
			}
			if act >= .Right0 && act <= .Right4 && cont_items != nil {
				idx := int(act) - int(F4_Modal_Action.Right0)
				if idx >= 0 && idx < len(cache.rpg.items) {
					pit := cache.rpg.items[idx]
					if !pit.equipped {
						sell_val := i32(max(pit.value / 2, 2))
						append(cont_items, F4_Inv_Entry{
							form_id = pit.form_id,
							kind    = pit.kind,
							name    = strings.clone(pit.name),
							count   = 1,
							weight  = pit.weight,
							value   = pit.value,
						})
						nm := strings.clone(pit.name, context.temp_allocator)
						rpg_remove_item(cache, idx, 1)
						if st.is_barter {
							cache.rpg.caps += sell_val
							base.text_set(modal.status[:], fmt.tprintf("SOLD %s (+%d CAPS)", nm, sell_val))
						} else {
							base.text_set(modal.status[:], fmt.tprintf("STORED %s", nm))
						}
					} else {
						base.text_set(modal.status[:], "UNEQUIP ITEM BEFORE STORING/SELLING")
					}
				}
			}

		case .Dialogue:
			switch act {
			case .Opt0:
				base.text_set(modal.body0[:], fmt.tprintf("%s: \"Watch out near Corvega and Concord — Raiders have been swarming the roads.\"", st.dlg_npc_name))
				base.text_set(modal.status[:], "INTEL UPDATED")
			case .Opt1:
				if st.dlg_persuaded {
					base.text_set(modal.body0[:], fmt.tprintf("%s: \"I already gave you all the spare caps I had.\"", st.dlg_npc_name))
				} else {
					st.dlg_persuaded = true
					cha := rpg_av_max(&cache.rpg, .Charisma)
					if cha >= 5.0 {
						cache.rpg.caps += 25
						_ = rpg_add_xp(&cache.rpg, 15.0)
						base.text_set(modal.body0[:], fmt.tprintf("%s: \"Fair point. Here, take 25 caps for supplies.\"", st.dlg_npc_name))
						base.text_set(modal.status[:], "SPEECH CHECK PASSED (+25 CAPS, +15 XP)")
					} else {
						base.text_set(modal.body0[:], fmt.tprintf("%s: \"Nice try, pal. Earn your own caps.\"", st.dlg_npc_name))
						base.text_set(modal.status[:], "SPEECH CHECK FAILED (NEED CHA 5+)")
					}
				}
			case .Opt2:
				modal_open_container(cache, modal, st.dlg_npc_ref, st.dlg_npc_base, st.dlg_npc_name, is_barter = true)
				return
			case .Opt3:
				modal.open = false
				modal.kind = 0
				return
			case .None, .Close, .TakeAll, .Left0, .Left1, .Left2, .Left3, .Left4, .Right0, .Right1, .Right2, .Right3, .Right4, .Opt4, .Opt5:
			}

		case .Terminal:
			opt_idx := int(act) - int(F4_Modal_Action.Opt0)
			if opt_idx >= 0 && opt_idx < 6 {
				if st.term_locked {
					if st.term_attempts <= 0 {
						base.text_set(modal.status[:], "TERMINAL LOCKED OUT — EXIT AND RETRY")
					} else if opt_idx == int(st.term_secret) {
						st.term_locked = false
						cache.unlocked_refs[st.term_ref_id] = true
						_ = rpg_add_xp(&cache.rpg, 25.0)
						base.text_set(modal.status[:], "ACCESS GRANTED! (+25 XP)")
					} else {
						st.term_attempts -= 1
						like := hack_likeness(st.term_words[opt_idx], st.term_words[st.term_secret])
						base.text_set(modal.status[:], fmt.tprintf("> %s: ENTRY DENIED. LIKENESS=%d/5 (%d ATTEMPTS LEFT)",
							st.term_words[opt_idx], like, st.term_attempts))
					}
				} else {
					st.term_selected = i32(opt_idx)
				}
			}

		case .Lockpick:
			switch act {
			case .Opt0: st.lock_angle = clamp(st.lock_angle - 15.0, -90.0, 90.0)
			case .Opt1: st.lock_angle = clamp(st.lock_angle - 5.0, -90.0, 90.0)
			case .Opt3: st.lock_angle = clamp(st.lock_angle + 5.0, -90.0, 90.0)
			case .Opt4: st.lock_angle = clamp(st.lock_angle + 15.0, -90.0, 90.0)
			case .Opt2:
				tol := f32(22.0)
				if st.lock_level > 75 {tol = 10.0} else if st.lock_level > 50 {tol = 14.0} else if st.lock_level > 25 {tol = 18.0}
				for pk in cache.rpg.perks {tol += f32(pk.lock_tier) * 5.0}
				diff := abs(st.lock_angle - st.lock_sweet)
				modal.progress = clamp(1.0 - diff / 90.0, 0.05, 1.0)
				if diff <= tol {
					cache.unlocked_refs[st.lock_ref_id] = true
					_ = rpg_add_xp(&cache.rpg, 20.0)
					if hud != nil {base.text_set(hud.notification[:], fmt.tprintf("Unlocked %s (+20 XP)", st.lock_label))}
					modal.open = false
					modal.kind = 0
					return
				} else {
					st.lock_fails += 1
					if st.lock_fails >= 3 {
						st.lock_fails = 0
						cache.bobby_pins = max(cache.bobby_pins - 1, 0)
						base.text_set(modal.status[:], fmt.tprintf("BOBBY PIN BROKE! (%d LEFT)", cache.bobby_pins))
						if cache.bobby_pins == 0 {
							modal.open = false
							modal.kind = 0
							return
						}
					} else {
						hint := st.lock_angle < st.lock_sweet ? "TRY TURNING RIGHT (+)" : "TRY TURNING LEFT (-)"
						base.text_set(modal.status[:], fmt.tprintf("PIN STUCK (%.0f%% TURN) — %s", modal.progress * 100.0, hint))
					}
				}
			case .None, .Close, .TakeAll, .Left0, .Left1, .Left2, .Left3, .Left4, .Right0, .Right1, .Right2, .Right3, .Right4, .Opt5:
			}

		case .LevelUp:
			opt_idx := int(act) - int(F4_Modal_Action.Opt0)
			if opt_idx >= 0 && opt_idx < 6 {
				if cache.rpg.perk_points <= 0 {
					base.text_set(modal.status[:], "NO PERK POINTS AVAILABLE — GAIN XP TO LEVEL UP")
				} else {
					cache.rpg.perk_points -= 1
					switch opt_idx {
					case 0:
						cache.rpg.avs[.Strength].permanent += 1
						rpg_recalc_derived(&cache.rpg)
						base.text_set(modal.status[:], "STRENGTH +1 APPLIED!")
					case 1:
						cache.rpg.avs[.Perception].permanent += 1
						rpg_recalc_derived(&cache.rpg)
						base.text_set(modal.status[:], "PERCEPTION +1 APPLIED!")
					case 2:
						cache.rpg.avs[.Charisma].permanent += 1
						rpg_recalc_derived(&cache.rpg)
						base.text_set(modal.status[:], "CHARISMA +1 APPLIED!")
					case 3:
						rpg_grant_perk(&cache.rpg, 0x0004a0b6, "Rifleman", dmg_mult = 1.2)
						base.text_set(modal.status[:], "PERK ACQUIRED: RIFLEMAN (+20% DMG)")
					case 4:
						rpg_grant_perk(&cache.rpg, 0x0004a0d5, "Strong Back", carry_bonus = 50.0)
						base.text_set(modal.status[:], "PERK ACQUIRED: STRONG BACK (+50 CW)")
					case 5:
						rpg_grant_perk(&cache.rpg, 0x000523ff, "Locksmith & Hacker", lock_tier = 1, hack_tier = 1)
						base.text_set(modal.status[:], "PERK ACQUIRED: LOCKSMITH & HACKER (+1 TIER)")
					}
				}
			}

		case .Favorites:
			opt_idx := int(act) - int(F4_Modal_Action.Opt0)
			if opt_idx >= 0 && opt_idx < 6 {
				inv_i := int(st.fav_indices[opt_idx])
				if inv_i >= 0 && inv_i < len(cache.rpg.items) {
					msg := rpg_use_or_equip_item(cache, inv_i)
					if hud != nil {base.text_set(hud.notification[:], msg)}
					modal.open = false
					modal.kind = 0
					return
				}
			}

		case .Wait:
			switch act {
			case .Opt0: st.wait_hours = max(st.wait_hours - 1, 1)
			case .Opt1: st.wait_hours = min(st.wait_hours + 1, 24)
			case .Opt2: st.wait_hours = min(st.wait_hours + 6, 24)
			case .Opt3:
				if !cache.game_hour_init {cache.game_hour = 12.0; cache.game_hour_init = true}
				cache.game_hour = math.mod(cache.game_hour + f32(st.wait_hours), 24.0)
				cache.env_sync_accum = 99.0 // force immediate Sun/Sky refresh
				cache.rpg.avs[.Health].damage = 0
				cache.rpg.avs[.ActionPoints].damage = 0
				if hud != nil {base.text_set(hud.notification[:], fmt.tprintf("Waited %d hour(s) — HP/AP restored", st.wait_hours))}
				modal.open = false
				modal.kind = 0
				return
			case .None, .Close, .TakeAll, .Left0, .Left1, .Left2, .Left3, .Left4, .Right0, .Right1, .Right2, .Right3, .Right4, .Opt4, .Opt5:
			}
		}
	}

	// Refresh bound UI fields for the active modal page
	switch kind {
	case .None:
	case .Container:
		cont_items := modal_get_or_populate_container(cache, st.cont_ref_id, st.cont_base_id)
		base.text_set(modal.title[:], st.is_barter ? fmt.tprintf("BARTER — %s", strings.to_upper(st.cont_label, context.temp_allocator)) : fmt.tprintf("TRANSFER — %s", strings.to_upper(st.cont_label, context.temp_allocator)))
		base.text_set(modal.subtitle[:], fmt.tprintf("YOUR CAPS: %d   |   CARRY WEIGHT: %.1f / %.0f", cache.rpg.caps, cache.rpg.total_weight, rpg_av_max(&cache.rpg, .CarryWeight)))
		base.text_set(modal.left_hdr[:], st.is_barter ? "MERCHANT STOCK (BUY)" : "CONTAINER (TAKE)")
		base.text_set(modal.right_hdr[:], st.is_barter ? "YOUR INVENTORY (SELL)" : "YOUR INVENTORY (STORE)")

		lslots := [5]^[64]u8{&modal.left0, &modal.left1, &modal.left2, &modal.left3, &modal.left4}
		lcnt := 0
		if cont_items != nil {
			for i in 0 ..< min(len(cont_items^), 5) {
				it := cont_items^[i]
				if st.is_barter {
					base.text_set(lslots[i][:], fmt.tprintf("%s (x%d)  [%d CAPS]", it.name, it.count, max(it.value, 5)))
				} else {
					base.text_set(lslots[i][:], fmt.tprintf("%s (x%d)  WT %.1f", it.name, it.count, it.weight))
				}
				lcnt += 1
			}
		}
		modal.left_count = i32(lcnt)

		rslots := [5]^[64]u8{&modal.right0, &modal.right1, &modal.right2, &modal.right3, &modal.right4}
		rcnt := 0
		for i in 0 ..< min(len(cache.rpg.items), 5) {
			it := cache.rpg.items[i]
			eq := it.equipped ? "*" : ""
			if st.is_barter {
				base.text_set(rslots[i][:], fmt.tprintf("%s%s (x%d)  [+%d CAPS]", eq, it.name, it.count, max(it.value / 2, 2)))
			} else {
				base.text_set(rslots[i][:], fmt.tprintf("%s%s (x%d)", eq, it.name, it.count))
			}
			rcnt += 1
		}
		modal.right_count = i32(rcnt)

	case .Dialogue:
		base.text_set(modal.title[:], fmt.tprintf("DIALOGUE — %s", strings.to_upper(st.dlg_npc_name, context.temp_allocator)))
		base.text_set(modal.subtitle[:], fmt.tprintf("CHARISMA: %.0f   |   CAPS: %d", rpg_av_max(&cache.rpg, .Charisma), cache.rpg.caps))
		base.text_set(modal.opt0[:], "[UP] ANY NEWS AROUND HERE?")
		base.text_set(modal.opt1[:], "[LEFT] SPARE SOME SUPPLIES? (CHA CHECK)")
		base.text_set(modal.opt2[:], "[RIGHT] LET'S TRADE (BARTER)")
		base.text_set(modal.opt3[:], "[DOWN] GOODBYE")

	case .Terminal:
		base.text_set(modal.title[:], "ROBCO INDUSTRIES (TM) TERMLINK PROTOCOL")
		oslots := [6]^[64]u8{&modal.opt0, &modal.opt1, &modal.opt2, &modal.opt3, &modal.opt4, &modal.opt5}
		if st.term_locked {
			base.text_set(modal.subtitle[:], fmt.tprintf("ENTER PASSWORD NOW   —   %d ATTEMPT(S) LEFT", st.term_attempts))
			base.text_set(modal.body0[:], "0xF9A0  [!@#]  ROBCO SECURITY MEMORY DUMP  [?*&]")
			base.text_set(modal.body1[:], "SELECT A CANDIDATE PASSWORD BELOW TO TEST LIKENESS:")
			for i in 0 ..< 6 {base.text_set(oslots[i][:], fmt.tprintf("> %s", st.term_words[i]))}
			modal.left_count = 6
		} else {
			hdr := "ROBCO TERMLINK"
			wel := "WELCOME TO ROBCO INDUSTRIES UNIFIED OPERATING SYSTEM."
			cnt := 0
			if rec, rok := port.esm_find_by_id(&cache.esm, st.term_base_id); rok && rec.kind == port.TAG_TERM {
				scratch := make([dynamic]u8, 0, 4096, context.temp_allocator)
				if td, tok := port.esm_decode_term(&cache.esm, rec, &scratch, context.temp_allocator); tok {
					if td.header_id != 0 {
						if s, ok := port.strings_lookup(&cache.strings, td.header_id); ok && s != "" {hdr = s}
					} else if td.header_txt != "" {hdr = td.header_txt}
					if td.welcome_id != 0 {
						if s, ok := port.strings_lookup(&cache.strings, td.welcome_id); ok && s != "" {wel = s}
					} else if td.welcome_txt != "" {wel = td.welcome_txt}
					for i in 0 ..< min(int(td.item_count), 6) {
						tstr := fmt.tprintf("ENTRY #%d", i + 1)
						if td.items[i].title_id != 0 {
							if s, ok := port.strings_lookup(&cache.strings, td.items[i].title_id); ok && s != "" {tstr = s}
						} else if td.items[i].title_txt != "" {tstr = td.items[i].title_txt}
						base.text_set(oslots[i][:], fmt.tprintf("> %s", tstr))
						if int(st.term_selected) == i {
							bstr := "ACCESS GRANTED."
							if td.items[i].body_id != 0 {
								if s, ok := port.strings_lookup(&cache.strings, td.items[i].body_id); ok && s != "" {bstr = s}
							} else if td.items[i].body_txt != "" {bstr = td.items[i].body_txt}
							wel = bstr
						}
						cnt += 1
					}
				}
			}
			base.text_set(modal.subtitle[:], hdr)
			base.text_set(modal.body0[:], wel)
			base.text_set(modal.body1[:], cnt > 0 ? "SELECT AN ENTRY:" : "NO FURTHER ENTRIES IN LOCAL MEMORY.")
			modal.left_count = i32(cnt)
		}

	case .Lockpick:
		base.text_set(modal.title[:], fmt.tprintf("LOCKPICKING — %s (%s)", strings.to_upper(st.lock_label, context.temp_allocator), lock_tier_name(st.lock_level)))
		base.text_set(modal.subtitle[:], fmt.tprintf("BOBBY PINS: %d   |   PIN ANGLE: %.0f DEG", cache.bobby_pins, st.lock_angle))
		base.text_set(modal.body0[:], "FIND THE SWEET SPOT BETWEEN -90 AND +90 DEGREES, THEN PRESS [TURN LOCK].")
		base.text_set(modal.body1[:], fmt.tprintf("CYLINDER ROTATION: %.0f%%", modal.progress * 100.0))

	case .LevelUp:
		base.text_set(modal.title[:], fmt.tprintf("LEVEL-UP & PERK CHART — LV %d", cache.rpg.level))
		base.text_set(modal.subtitle[:], fmt.tprintf("PERK POINTS: %d   |   S:%.0f P:%.0f E:%.0f C:%.0f I:%.0f A:%.0f L:%.0f",
			cache.rpg.perk_points,
			rpg_av_max(&cache.rpg, .Strength), rpg_av_max(&cache.rpg, .Perception), rpg_av_max(&cache.rpg, .Endurance),
			rpg_av_max(&cache.rpg, .Charisma), rpg_av_max(&cache.rpg, .Intelligence), rpg_av_max(&cache.rpg, .Agility), rpg_av_max(&cache.rpg, .Luck)))
		base.text_set(modal.body0[:], "SPEND A PERK POINT TO UPGRADE S.P.E.C.I.A.L. OR UNLOCK A PERK:")
		base.text_set(modal.opt0[:], "[SPECIAL] +1 STRENGTH (+10 CW, +10% MELEE)")
		base.text_set(modal.opt1[:], "[SPECIAL] +1 PERCEPTION (+V.A.T.S. ACCURACY)")
		base.text_set(modal.opt2[:], "[SPECIAL] +1 CHARISMA (+SPEECH & BARTER)")
		base.text_set(modal.opt3[:], "[PERK] RIFLEMAN (+20% WEAPON DAMAGE)")
		base.text_set(modal.opt4[:], "[PERK] STRONG BACK (+50 CARRY WEIGHT)")
		base.text_set(modal.opt5[:], "[PERK] LOCKSMITH & HACKER (+1 TIER)")

	case .Favorites:
		base.text_set(modal.title[:], "FAVORITES QUICK CROSS")
		base.text_set(modal.subtitle[:], fmt.tprintf("EQUIPPED: %s", cache.equipped_weapon_name != "" ? cache.equipped_weapon_name : "Unarmed"))
		oslots := [6]^[64]u8{&modal.opt0, &modal.opt1, &modal.opt2, &modal.opt3, &modal.opt4, &modal.opt5}
		cnt := 0
		for &fi in st.fav_indices {fi = -1}
		for it, idx in cache.rpg.items {
			if cnt >= 6 {break}
			if it.kind == port.TAG_WEAP || it.form_id == FO4_STIMPAK_ID || it.form_id == FO4_RADAWAY_ID {
				st.fav_indices[cnt] = i32(idx)
				eq := it.equipped ? "*" : ""
				base.text_set(oslots[cnt][:], fmt.tprintf("[%d] %s%s (x%d)", cnt + 1, eq, it.name, it.count))
				cnt += 1
			}
		}
		modal.left_count = i32(cnt)

	case .Wait:
		gh := cache.game_hour_init ? cache.game_hour : f32(12.0)
		target_h := math.mod(gh + f32(st.wait_hours), 24.0)
		base.text_set(modal.title[:], "WAIT / REST")
		base.text_set(modal.subtitle[:], fmt.tprintf("CURRENT TIME: %02d:00  ->  TARGET: %02d:00", int(gh) % 24, int(target_h) % 24))
		base.text_set(modal.body0[:], fmt.tprintf("WAIT FOR %d HOUR(S)? (ADVANCES SUN/WEATHER & RESTORES HP/AP)", st.wait_hours))
		modal.progress = f32(st.wait_hours) / 24.0
	}
}
