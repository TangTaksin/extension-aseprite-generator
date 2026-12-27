# Aseprite Sprite Generator: extension

The Aseprite window for [Aseprite Sprite Generator](https://github.com/TangTaksin/Aseprite-Sprite-Generator). It sends your prompt to the server on your own PC and places the result in your sprite.

<img src="panel.png" width="452" alt="The Aseprite Sprite Generator window in Aseprite">

**To install, use the zip from the [server releases](https://github.com/TangTaksin/Aseprite-Sprite-Generator/releases).** It contains both the server and this extension. This repository is only the extension's source code.

Requires Windows and Aseprite 1.3 or newer.

## Use

Open **File > Scripts > Aseprite Sprite Generator**, write a prompt and click **Generate**. If the server is not running, click **Start Server** or run `Start Server.bat`.

### Main window

- **Profile**: loads saved settings. **Save** overwrites the profile and **Save As...** makes a new one
- **Prompt / Negative**: what to draw and what to avoid
- **Prompt Helper...**: pick a type, describe the subject and get a full prompt with the quality tags of the selected model type. **Add Quality Tags** only adds what is missing. Items are the least reliable type: a LoRA made for characters may draw someone holding the item
- **Size** and **Colors**: size of the sprite and number of colors
- **Use sprite palette**: use only the colors of the open sprite's palette
- **Remove stray pixels**: remove single pixels that match none of their neighbors, keeping details such as eyes
- **Check**: number of colors, transparent share, and whether the subject touches the edge
- **Images**: how many images to make with one click (1, 2, 4 or 8). They are made one after another and appear as they finish. **Cancel** keeps the finished ones. The seed is in each layer name; with a fixed seed, each image adds 1 to it
- **Remove background**: makes the background transparent
- **Seed**: `-1` is random. **Lock seed** reuses the seed of the last image
- **History...**: the last 50 images. **Use Settings** restores the settings and seed, **Place Image** adds the image again. An image made with **Use sprite palette** needs the same palette open to come out the same

### Settings

- **Checkpoint** and **LoRA**: LoRAs marked `!` were made for another model type
- **LoRA Strength**
- **Quality**: size of the image before it is reduced to a sprite
- **Steps** and **CFG Scale**
- **Faster**: about 20% faster with a small change in the image
- **Place In**: new frame or new layer
- **BG Threshold**: how strictly the background is removed

Profiles are stored in `sprite_profiles.json` and the last session in `last_settings.json`, and past images in `history`, all in the installed extension folder.

## Development

Clone this repository next to `Aseprite-Sprite-Generator` and run `python tools/build_release.py --sync` there. It builds the package and updates the copy installed in Aseprite.

## License

[MIT](LICENSE), copyright TangTaksin.
