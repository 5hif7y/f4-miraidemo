# Game installation (read-only in place)

`f4-miraidemo` ships zero copyrighted game assets. All game data is loaded in read-only mode from
your local *Fallout 4* installation.

## Detection order

The `f4` plugin locates the installation directory in the following order:

1. Machine setting `F4_Game.folder` (when non-empty).
2. `F4_GAME` environment variable (useful for headless tests and CI).
3. Local symlink or junction `Fallout 4/` inside the project folder.
4. Standard Steam library paths (`~/.local/share/Steam/steamapps/common/Fallout 4` on Linux,
   Steam registry + `libraryfolders.vdf` on Windows) and GOG install paths.

A directory is accepted when `Data/Fallout4.esm` is present. The install directory is never
modified.
