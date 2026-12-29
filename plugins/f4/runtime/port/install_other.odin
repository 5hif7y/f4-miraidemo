#+build !windows
package f4_port

import "core:fmt"
import "core:os"

steam_root :: proc() -> string {
	home := os.get_env("HOME", context.temp_allocator)
	if home == "" {return ""}
	for suffix in ([]string{
		"/.local/share/Steam",
		"/.steam/steam",
		"/.steam/debian-installation",
		"/Library/Application Support/Steam",
	}) {
		path := fmt.tprintf("%s%s", home, suffix)
		if os.exists(path) {return path}
	}
	return ""
}

gog_folders :: proc() -> []string {
	return nil
}
