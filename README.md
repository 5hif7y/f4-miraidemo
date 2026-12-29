# f4-miraidemo

An unofficial *Fallout 4* demo port built on the [Mirai](https://github.com/mirai-engine/mirai) engine.

**This repository contains no game content**: no `.ba2` archives, `.esm`/`.esp`/`.esl` plugins,
meshes, textures, audio, scripts, or executables from the game. At runtime, the `f4` plugin reads
data **read-only** from your own legitimate Steam or GOG installation of *Fallout 4*.

## Requirements

- A legitimate copy of *Fallout 4* installed locally (Steam or GOG).
- A checkout of [`mirai-engine/mirai`](https://github.com/mirai-engine/mirai) with its required
  toolchain (`./mirai doctor` reports any missing dependencies).

## Usage

```sh
git clone https://github.com/5hif7y/f4-miraidemo
cd f4-miraidemo
<path to mirai>/mirai play .
```

See [docs/install.md](docs/install.md) for how the game directory is detected and read in place.

## Layout

- `plugins/f4/runtime/port/`: standalone Odin readers for Fallout 4 data formats (BA2, ESM4, NIF,
  BGSM, DDS, PEX, FUZ/XWM) kept completely outside the Mirai core engine.
- `plugins/f4/runtime/`: Mirai runtime integration (cell streaming, rendering, physics, NPCs,
  combat, inventory, dialogue, HUD).
- `game/`: game loop, input actions, camera, and HUD bindings.
- `shaders/`: Slang material shaders tailored for the demo.
- `tests/scenarios/`: automated gameplay and rollback verification scenarios.

## Disclaimer

Fan project, not affiliated with Bethesda Game Studios or ZeniMax Media. *Fallout 4* and all of
its content belong to their respective owners. You must supply your own copy of the game.
