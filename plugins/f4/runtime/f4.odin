package f4

import "mirai:core"
import "mirai:std/base"

@(storage,life="machine")
F4_Game :: struct {
    folder: [260]u8 `mirai:"text"`,
}

@(component,shared)
F4_Status :: struct {
    ready:   bool,
    message: [96]u8 `mirai:"text"`,
}

@(step="fixed")
f4_bootstrap :: proc(statuses:^core.Table(F4_Status)) {
    for &status in core.writable(statuses) {
        if !status.ready && status.message[0] == 0 {
            base.text_set(status.message[:], "f4 plugin ready (install detection pending)")
        }
    }
}
