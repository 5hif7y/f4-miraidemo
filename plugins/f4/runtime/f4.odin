package f4

import "core:fmt"
import "mirai:core"
import "mirai:std/base"
import port "project:plugins/f4/runtime/port"

@(storage,life="machine")
F4_Game :: struct {
	folder: [260]u8 `mirai:"text"`,
}

@(storage,life="world_host")
F4_Cache :: struct {
	initialized: bool,
	missing:     bool,
	folder:      string,
	vfs:         port.VFS,
	strings:     port.Strings_Table,
	esm:         port.Form_Store,
}

f4_cache_free :: proc(cache: ^F4_Cache) {
	port.esm_destroy(&cache.esm)
	port.strings_destroy(&cache.strings)
	port.vfs_destroy(&cache.vfs)
	delete(cache.folder)
	cache^ = {}
}

@(component,shared)
F4_Status :: struct {
	ready:        bool,
	missing:      bool,
	archive_count: i32,
	record_count:  i32,
	cell_count:    i32,
	ref_count:     i32,
	message:      [96]u8 `mirai:"text"`,
}

@(step="fixed")
f4_bootstrap :: proc(
	game_cfg: core.Ref(F4_Game),
	cache: ^F4_Cache,
	statuses: ^core.Table(F4_Status),
	time: core.Time,
) {
	if time.resimulating {return}

	if !cache.initialized {
		cache.initialized = true
		configured := ""
		if game_cfg.ptr != nil {
			configured = base.text_get(game_cfg.ptr.folder[:])
		}
		found := port.install_find(configured)
		if found == "" {
			cache.missing = true
		} else {
			cache.folder = found
			if vfs, vok := port.vfs_init(found); vok {
				cache.vfs = vfs
				cache.strings = port.strings_init()
				_ = port.strings_load_from_vfs(&cache.strings, &cache.vfs)
			}
			esm_path := fmt.tprintf("%s/Data/Fallout4.esm", found)
			if esm, eok := port.esm_load_file(esm_path); eok {
				cache.esm = esm
			}
		}
	}

	for &status in core.writable(statuses) {
		status.missing = cache.missing
		status.ready = !cache.missing && len(cache.esm.records) > 0
		status.archive_count = i32(len(cache.vfs.archives))
		status.record_count = i32(len(cache.esm.records))
		status.cell_count = i32(len(cache.esm.cells))
		status.ref_count = i32(len(cache.esm.refs))
		if cache.missing {
			base.text_set(status.message[:], "Fallout 4 install not found (set F4_Game.folder or F4_GAME)")
		} else if status.ready {
			base.text_set(status.message[:], "Fallout 4 data mounted read-only")
		}
	}
}
