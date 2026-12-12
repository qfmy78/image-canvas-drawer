# Changelog

## 1.0.0

First release.

- Single-file executor script (`dist/image_canvas_drawer.lua`) built from `src/`.
- Image sources: HTTP(S) URL, `rbxassetid://`, executor workspace file.
- Two decoders: native `AssetService:CreateEditableImageAsync` and a built-in
  pure-Lua PNG decoder (all colour types, bit depths 1/2/4/8/16, all five
  filters, stored/fixed/dynamic deflate blocks, multi-IDAT).
- Canvas targeting: part-face projection through `WorldToViewportPoint`, or
  two-click manual rect, with on-screen outline and orientation fixes
  (rotate 90/180/270, flip X/Y, inset).
- Brush modes: per-cell clicks and per-run drag strokes.
- Image processing: box-filter downscale, luminance threshold, invert, Sobel
  edge mode, Floyd–Steinberg dithering, palette quantisation with automatic
  colour switching between runs.
- Input backends: real cursor (`mousemoveabs` + `mouse1down/up`),
  `VirtualInputManager`, relative move + click fallback.
- Draggable panel, progress/ETA, preview dots through the `Drawing` library,
  hotkeys (`RightShift`, `P`, `V`), config persistence, headless API.
- Test suite: PNG fixtures vs an independent Python decoder, image math unit
  tests, and a Roblox-API mock end-to-end test that verifies every click lands
  on the planned cell.
