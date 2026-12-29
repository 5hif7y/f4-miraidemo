#+build windows
package f4_port

import "core:os"

steam_root :: proc() -> string {
	for candidate in ([]string{
		`C:\Program Files (x86)\Steam`,
		`C:\Program Files\Steam`,
	}) {
		if os.exists(candidate) {return candidate}
	}
	return ""
}

gog_folders :: proc() -> []string {
	out := make([dynamic]string, context.temp_allocator)
	for candidate in ([]string{
		`C:\GOG Games\Fallout 4`,
		`C:\Program Files (x86)\GOG Galaxy\Games\Fallout 4`,
	}) {
		if os.exists(candidate) {append(&out, candidate)}
	}
	return out[:]
}
