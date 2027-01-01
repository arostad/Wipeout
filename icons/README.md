# Wipeout icon pack

Approved design: concept 4. Light is flat `#FE5000` on the top half, fading to `#D23E00` at the bottom, with a white USB glyph. Dark is `#303033` fading to `#000000`, with an orange `#FE5000` USB glyph. Both variants share the same USB geometry.

## Sources

| File | Role |
| --- | --- |
| `source/Wipeout-light.svg` | Light master, large glyph |
| `source/Wipeout-light-small.svg` | Light master for 16–64 px |
| `source/Wipeout-dark.svg` | Dark master, large glyph |
| `source/Wipeout-dark-small.svg` | Dark master for 16–64 px |
| `source/Wipeout-profile-light.svg` | Light profile photo source |
| `source/Wipeout-profile-dark.svg` | Dark profile photo source |

## Generated files

| File | Role |
| --- | --- |
| `Wipeout-light-1024.png`, `Wipeout-dark-1024.png` | Full-bleed 1024 px masters |
| `Wipeout-light-2048.png`, `Wipeout-dark-2048.png` | Full-bleed 2048 px masters |
| `Wipeout-light-1024-squircle.png`, `Wipeout-dark-1024-squircle.png` | Pre-masked squircles |
| `profile/Wipeout-profile-light-2048.png` | Light Grok Bot profile photo |
| `profile/Wipeout-profile-dark-2048.png` | Dark Grok Bot profile photo |
| `social-preview.png` | GitHub social preview, 1280×640 |
| `AppIcon.icon/` | Layered Icon Composer bundle for macOS 26+ |
| `../icon/app.png` | README header icon, pre-masked, 1024 px |
| `../icon/AppIcon.iconset/` | Classic iconset built from the light variant, pre-masked with transparency outside the squircle |
| `../icon/runtime/` | In-app squircles, plus Apple-grid Dock plates for Light and Dark (`AppIcon-*-dock.png`: 1024 canvas, 824 body, 100 px margin, drop shadow) |

## Regenerate

```bash
python3 -m pip install pillow
# Debian/Ubuntu: sudo apt-get install librsvg2-bin
python3 icons/generate.py
```

The GitHub Actions macOS build compiles `icons/AppIcon.icon` with Xcode 26 `actool` into `Assets.car`, and still builds `AppIcon.icns` from the light iconset as the fallback for older macOS. Layer images are chosen only through `image-name-specializations`, so the dark and tinted variants are compiled in.
