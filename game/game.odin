package game

import "mirai:core"
import inp "mirai:engine/input"
import save "mirai:engine/save"
import "mirai:std/base"
import f4 "project:plugins/f4/runtime"

SAVE_SLOT :: "quick"

@(actions)
Action :: enum u8 {
	Fire,
	Aim,
	Reload,
	Interact,
	PipBoy,
	Vats,
	CameraToggle,
	F4_Sprint,
	F4_Jump,
	F4_Crouch,
	Bash,
	Grenade,
	VatsNextPart,
	VatsExec,
	VatsCrit,
	OpenWait,
	OpenFavorites,
	OpenPerkChart,
	QuickSave,
	QuickLoad,
}

action_defaults :: proc "contextless" () -> [Action]inp.Action_Bindings {
	return {
		.Fire          = inp.button(.Mouse_Left, .Right_Trigger),
		.Aim           = inp.button(.Mouse_Right, .Left_Trigger),
		.Reload        = inp.action_default(.Button, inp.binding_key(.R)),
		.Interact      = inp.action_default(.Button, inp.binding_key(.E)),
		.PipBoy        = inp.action_default(.Button, inp.binding_key(.Tab)),
		.Vats          = inp.action_default(.Button, inp.binding_key(.Q)),
		.CameraToggle  = inp.action_default(.Button, inp.binding_key(.V)),
		.F4_Sprint     = inp.action_default(.Button, inp.binding_key(.Left_Shift)),
		.F4_Jump       = inp.action_default(.Button, inp.binding_key(.Space)),
		.F4_Crouch     = inp.action_default(.Button, inp.binding_key(.Left_Control)),
		.Bash          = inp.action_default(.Button, inp.binding_key(.F)),
		.Grenade       = inp.action_default(.Button, inp.binding_key(.G)),
		.VatsNextPart  = inp.action_default(.Button, inp.binding_key(.Right)),
		.VatsExec      = inp.action_default(.Button, inp.binding_key(.Enter)),
		.VatsCrit      = inp.action_default(.Button, inp.binding_key(.X)),
		.OpenWait      = inp.action_default(.Button, inp.binding_key(.T)),
		.OpenFavorites = inp.action_default(.Button, inp.binding_key(.B)),
		.OpenPerkChart = inp.action_default(.Button, inp.binding_key(.L)),
		.QuickSave     = inp.action_default(.Button, inp.binding_key(.F5)),
		.QuickLoad     = inp.action_default(.Button, inp.binding_key(.F9)),
	}
}

@(step="frame")
game_input_and_saves :: proc(
	actions: inp.Frame_Input_Of(Action),
	queue: ^f4.F4_Action_Queue,
	statuses: ^core.Table(f4.F4_Status),
	hud: ^f4.F4_HUD,
	network: core.Ref(core.Network),
	saves: ^save.Save_Requests,
	results: core.Ref(save.Save_Results),
) {
	if queue != nil {
		if inp.pressed(actions, .Fire)          {queue.fire = true}
		queue.fire_held = inp.down(actions, .Fire)
		queue.aim_held  = inp.down(actions, .Aim)
		queue.sprint_held = inp.down(actions, .F4_Sprint)
		if inp.pressed(actions, .Reload)        {queue.reload = true}
		if inp.pressed(actions, .Interact)      {queue.interact = true}
		if inp.pressed(actions, .PipBoy)        {queue.pipboy = true}
		if inp.pressed(actions, .Vats)          {queue.vats = true}
		if inp.pressed(actions, .CameraToggle)  {queue.camera_toggle = true}
		if inp.pressed(actions, .F4_Jump)       {queue.jump = true}
		if inp.pressed(actions, .F4_Crouch)     {queue.crouch = true}
		if inp.pressed(actions, .Bash)          {queue.bash = true}
		if inp.pressed(actions, .Grenade)       {queue.grenade = true}
		if inp.pressed(actions, .VatsNextPart)  {queue.vats_next_part = true}
		if inp.pressed(actions, .VatsExec)      {queue.vats_exec = true}
		if inp.pressed(actions, .VatsCrit)      {queue.vats_crit = true}
		if inp.pressed(actions, .OpenWait)      {queue.open_wait = true}
		if inp.pressed(actions, .OpenFavorites) {queue.open_favorites = true}
		if inp.pressed(actions, .OpenPerkChart) {queue.open_perk_chart = true}
	}

	if network.ptr != nil && network.role != .Standalone {return}
	if saves != nil {
		if inp.pressed(actions, .QuickSave) {save.request_save(saves, SAVE_SLOT)}
		if inp.pressed(actions, .QuickLoad) {save.request_load(saves, SAVE_SLOT)}
	}
	if results.ptr != nil {
		for res in results.items {
			msg := res.error != .None ? "Save slot error" : (res.op == .Save ? "QuickSaved" : "QuickLoaded")
			if hud != nil {base.text_set(hud.notification[:], msg)}
			for &st in core.writable(statuses) {
				base.text_set(st.message[:], msg)
			}
		}
	}
}
