# Changelog — Aseprite Sprite Generator Extension

---

### [1.1.0] — 2026-12-27

#### Added
- **Prompt Helper**: builds a prompt from a type and a short description, with quality tags for Pony, Illustrious and NoobAI models.
- **Remove stray pixels** option, off by default.
- **Check** line: number of colors, transparent share, and whether the subject touches the edge.
- **Use sprite palette**: limits the image to the colors of the open sprite.
- **History**: the last 50 images with their settings and seed.
- **Images** option: make 1, 2, 4 or 8 images with one click. The seed is shown in each layer name.
- **Start Server** button, shown when the server is not running (after connecting once).
- Shows "Loading model..." while the server prepares the model.
- New installs use the model and LoRA recommended by the server, with 20 steps, CFG 7 and 32 colors.
- Added an animated loading bar in the main dialog while a generation is running (uses the dialog canvas API, Aseprite API v22+).
- Added Installation, Usage and License sections to `README.md`.
- The last used settings and profile are restored when the window opens (`last_settings.json`).
- Model and LoRA lists show the model type (Pony, Illustrious, ...). Matching LoRAs come first and mismatched ones are marked with `!`.
- Added the **Faster** option in Settings (on by default).
- Added **Lock seed**, and automatic reconnection when clicking Generate.
- Shows a warning when background removal fails instead of silently returning the original image.

#### Changed
- Bumped extension version to `1.1.0`.
- Redesigned the main window around profiles: selecting one loads it, with Save / Save As / Delete next to it.
- Merged the Model and Advanced dialogs into one Settings dialog; status is now a single line above Generate.
- Results are detected faster (0.1s polling instead of 0.5s).
- Rewrote `libs/json.lua`: control characters are escaped and invalid JSON is rejected.
- Requires Aseprite 1.3 (the `Timer` API); the earlier 1.2.10 requirement was wrong.
- Reworked `libs/http-client.lua` to run detached async requests and `libs/api-service.lua` to bootstrap the API connection.
- Refactored `libs/settings-store.lua` with `sprite_profiles.json` persistence.
- Refactored the extension UI into modular modules and rebranded the manifest and docs to Aseprite Sprite Generator.

#### Fixed
- New layers now get their name (`Sprite Gen <time> seed <seed>`) instead of "Layer".
- Changing the sprite size while waiting no longer breaks image placement.
- A damaged `sprite_profiles.json` is backed up instead of being overwritten by the next save.
- Cancelling a generation no longer leaves temp files behind.

#### Removed
- Removed the Snap to pixel grid option.
- Removed Quick Preset, Pixel Size Override, the Profiles dialog and the pre-`/bootstrap` server fallback.

---

### [1.0.5]

#### Added
- Added `bg_threshold` slider (BG Remove Threshold) in Advanced Settings dialog to control the strictness of background removal (0.10 - 0.90)
- Configured default value `remove_background_threshold = 0.5` in user profiles settings
- Added Enable Pixel Snapping checkbox and Pixel Size Override (0 for Auto) controls to the Advanced Settings dialog
- Configured default values for `pixel_snapping` (false) and `pixel_size_override` (0.0) in settings store


#### Changed
- Bumped extension version to `1.0.5` across config scripts, payload mappings, and UI templates

#### Removed
- Removed the Floyd-Steinberg dithering checkbox and its label separator from Advanced Settings UI

---

### [1.0.4]

#### Added
- `main.lua`: Register menu command in Aseprite (`File > Aseprite Sprite Generator`)
- `local-ui-main.lua`: Main dialog UI with canvas rendering
- `libs/http-client.lua`: HTTP client for communicating with Python server
- `libs/json.lua`: JSON encoder/decoder for Lua
- `libs/base64.lua`: Base64 decoder for receiving images from API
- `libs/api-service.lua`: Request handler bridge to the server
- `libs/settings-store.lua`: Save and load user settings
- `sprite_profiles.json`: Preset profiles for generation parameters

---
