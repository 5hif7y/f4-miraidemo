package f4_port

import "core:fmt"
import "core:os"
import "core:strings"

GAME_FOLDER_NAME :: "Fallout 4"

// Returns true when folder holds a readable Fallout 4 installation (Data/Fallout4.esm).
install_valid :: proc(folder: string) -> bool {
	if folder == "" {return false}
	return os.exists(fmt.tprintf("%s/Data/Fallout4.esm", folder))
}

// Locates a Fallout 4 installation in read-only mode without modifying any files.
// Checks: configured folder, F4_GAME env var, local "Fallout 4/" symlink, Steam libraries, GOG.
install_find :: proc(configured: string = "", allocator := context.allocator) -> string {
	if install_valid(configured) {return strings.clone(configured, allocator)}

	if env := os.get_env("F4_GAME", context.temp_allocator); install_valid(env) {
		return strings.clone(env, allocator)
	}

	if install_valid(GAME_FOLDER_NAME) {
		return strings.clone(GAME_FOLDER_NAME, allocator)
	}

	for lib in steam_libraries() {
		candidate := fmt.tprintf("%s/steamapps/common/%s", lib, GAME_FOLDER_NAME)
		if install_valid(candidate) {return strings.clone(candidate, allocator)}
	}

	for candidate in gog_folders() {
		if install_valid(candidate) {return strings.clone(candidate, allocator)}
	}

	return ""
}

steam_libraries :: proc() -> []string {
	libs := make([dynamic]string, context.temp_allocator)
	steam := steam_root()
	if steam == "" {return libs[:]}
	append(&libs, steam)

	vdf, err := os.read_entire_file_from_path(
		fmt.tprintf("%s/steamapps/libraryfolders.vdf", steam),
		context.temp_allocator,
	)
	if err != nil {return libs[:]}

	for line in strings.split_lines(string(vdf), context.temp_allocator) {
		t := strings.trim_space(line)
		if !strings.has_prefix(t, `"path"`) {continue}
		rest := strings.trim_space(t[len(`"path"`):])
		if len(rest) < 2 || rest[0] != '"' || rest[len(rest)-1] != '"' {continue}
		p, _ := strings.replace_all(rest[1:len(rest)-1], `\\`, `\`, context.temp_allocator)
		if p != "" && p != steam {append(&libs, p)}
	}
	return libs[:]
}
