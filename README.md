# Aseprite Sprite Generator — Aseprite Extension

A pixel art sprite generation extension for [Aseprite](https://www.aseprite.org/) that connects directly to a local Stable Diffusion Python server. Generate game sprites from text prompts without sending any data to the cloud.

**Version:** 1.0.5 | **Part of:** Aseprite Sprite Generator

---

## Requirements

- Aseprite v1.2.10 or newer
- **Aseprite Sprite Generator Python Server** running locally on `http://127.0.0.1:5000` (backend repo: `Aseprite-Sprite-Generator`, start it with `Start Server.bat`)

---

## Installation

1. Start the backend server and wait for **Server ready!**.
2. Install the extension, either way:
   - Double-click the packed `AsepriteSpriteGenerator.aseprite-extension` (built by `Pack Extension.bat` in the backend repo) and click **Install**.
   - Or in Aseprite: **Edit > Preferences > Extensions > Add Extension** and select the `.aseprite-extension` file.
3. Restart Aseprite.

## Usage

1. Open **File > Aseprite Sprite Generator**.
2. Check that the status shows **Ready** (use **Refresh Status** otherwise).
3. Enter a prompt, pick size/colors, then click **Generate**. The result is placed in a new frame or layer.

---

## Features

### 🖊️ Prompt
- **Positive Prompt** — text field for your generation prompt
- **Negative Prompt** — text field to exclude unwanted elements
- **Quick Preset** — dropdown with 4 built-in example prompts (cyberpunk girl, knight, slime, isometric house)

### 🖼️ Canvas Output
- **Sprite Size** — choose output resolution: Tiny (32×32), Small (64×64), Medium (128×128), Large (256×256)
- **Color Depth** — set number of colors for pixel art quantization
- **Remove Background** — toggle automatic background removal via BiRefNet

### 🎲 Seed
- **Seed Value** — enter a specific seed or `-1` for random
- **Reset (-1)** — reset seed to random
- **Reuse Last Seed** — reapply the seed from the previous generation
- **Last Seed display** — shows the seed used in the last generation

### ⚙️ Model Settings (Sub-dialog)
- **Checkpoint** — select SD / SDXL model from server list
- **Render Quality** — Fast (512×512) / High (1024×1024) / Ultra (1536×1536)
- **LoRA Model** — select LoRA from server list
- **LoRA Strength** — slider from 0.00 to 2.00
- **Refresh Lists** — reload models and LoRAs from the server

### 🔬 Advanced Settings (Sub-dialog)
- **CFG Scale** — control how strictly the model follows the prompt
- **Steps** — inference steps slider (1–100)
- **BG Remove Threshold** — control background segmentation strictness (0.10–0.90)
- **Enable Pixel Snapping** — align generated pixel art to grid cells
- **Pixel Size Override** — manual pixel cell size (`0` for auto-detect)
- **Canvas Target** — output to New Frame or New Layer

### 📋 Profiles (Sub-dialog)
- **Load Profile** — load a saved settings preset
- **Save Current As...** — save current settings as a named profile
- **Delete Selected** — delete a profile (Default profile is protected)
- **Saved Presets** — stored in `sprite_profiles.json` inside the installed extension folder

### 📡 Server Status
- **Status label** — real-time server state (Connecting / Ready / Generating... / Timeout / Error)
- **Generation Time** — displays time taken for the last generation
- **Refresh Status** — manually re-check server connection
- **Cancel** — cancel an in-progress generation request (with automatic timeout)

### 📁 Aseprite Integration
- Auto-places generated sprites into a **New Frame** or **New Layer**
- Auto-creates a new sprite canvas if none is open
- All canvas operations support **Undo** via `app.transaction`

---

## File Structure

```
aseprite-sprite-generator/
├── package.json             # Extension manifest (version, entry point)
├── main.lua                 # Registers the menu command (File > Aseprite Sprite Generator)
├── local-ui-main.lua        # Main dialog UI and status management
└── libs/
    ├── api-service.lua      # HTTP request handler and bootstrap client
    ├── canvas-renderer.lua  # Atomic canvas layer/frame cel rendering
    ├── subdialogs.lua       # Modular settings sub-dialogs (Advanced, Model, Profiles)
    ├── http-client.lua      # Non-blocking async curl HTTP client
    ├── json.lua             # JSON encoder / decoder
    ├── base64.lua           # Base64 encoder / decoder for image data
    └── settings-store.lua   # Profile normalization, save / load (sprite_profiles.json)
```

---

## Changelog

See [CHANGELOG.md](./CHANGELOG.md)

## License

MIT. See [LICENSE](./LICENSE).
