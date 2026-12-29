package game

import "mirai:core"
import inp "mirai:engine/input"

@(actions)
Action :: enum u8 {
    Fire,
    Reload,
    Interact,
    PipBoy,
    Vats,
    QuickSave,
    QuickLoad,
}

action_defaults :: proc "contextless" () -> [Action]inp.Action_Bindings {
    return {
        .Fire      = inp.button(.Mouse_Left, .Right_Trigger),
        .Reload    = inp.action_default(.Button, inp.binding_key(.R)),
        .Interact  = inp.action_default(.Button, inp.binding_key(.E)),
        .PipBoy    = inp.action_default(.Button, inp.binding_key(.Tab)),
        .Vats      = inp.action_default(.Button, inp.binding_key(.Q)),
        .QuickSave = inp.action_default(.Button, inp.binding_key(.F5)),
        .QuickLoad = inp.action_default(.Button, inp.binding_key(.F9)),
    }
}

@(step="fixed")
game_tick :: proc(time: core.Time) {
    _ = time
}
