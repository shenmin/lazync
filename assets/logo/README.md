# Lazync logo assets

The Lazync mark is a forward-leaning capital **L** whose foot flows into a
double wave. The two streams represent the client and self-hosted server, while
water remains the metaphor for data flowing between endpoints. The light-theme
mark uses deep azure (`#0A5DC8 → #0A82CF`) with a cyan crest
(`#1B92DF → #39C5EC`).

The wordmark is original hand-drawn monoline lettering (not derived from any
typeface, so there is nothing to license). Its geometry — uniform stroke,
round caps, circle-based bowls — is defined directly as SVG paths.

| File | Use for |
| --- | --- |
| `lazync-logo.svg` | Primary transparent horizontal lockup, on light backgrounds |
| `lazync-logo-dark.svg` | Transparent horizontal lockup, on dark backgrounds |
| `lazync-mark.svg` | Symbol only (avatars, small spaces), transparent background |
| `lazync-mark-mono.svg` | Single-color symbol; inherits `currentColor` when inlined |
| `lazync-icon.svg` | App icon / favicon source, 512×512 rounded square |
| `lazync-logo.png`, `lazync-logo-dark.png` | Raster design references with baked-in backgrounds |
| `png/lazync-logo-client.png` | Pre-rendered 180×53 Windows client header lockup |

Transparent PNG exports generated from the SVG sources are stored in `png/`.
The export does not overwrite the raster design references. Regenerate the
exports on Windows with:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\export_logo_png.ps1
```

Guidelines:

- Keep clear space around the lockup of at least the height of the wordmark's `z`.
- Do not stretch, recolor, outline, or add effects; use the mono variant where
  the gradient cannot be reproduced.
- For sizes below 24 px use the app icon (rounded square), not the lockup.
- For the Windows client `.ico` / PNG favicons, rasterize `lazync-icon.svg`
  at 16, 32, 48, 256 px.

Embed in a README:

```html
<img src="assets/logo/lazync-logo.svg" alt="Lazync" width="380">
```
