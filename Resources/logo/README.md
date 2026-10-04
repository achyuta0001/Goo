# Goo's mark

Two drops of goo: a big one, and a small one beside it, up and to the right,
not touching. The big one is Goo; the small one is the part of it that goes
out into the world. In the app it drifts off to point at things, circles while
Goo thinks, and comes back. Drawn as Liquid Glass: each drop bends the
background through it, is tinted blue where it is thick, and has a bright rim
on the side facing the light.

Every file here is generated. Change `Scripts/makelogo.swift`, then:

```sh
swift Scripts/makelogo.swift Resources/logo
```

| file | what it is |
|---|---|
| `goo-logo-<px>.png` | The app icon at 16–1024 px, on Apple's icon grid (an 824-of-1024 continuous-corner body with its shadow in the margin). `Scripts/bundle.sh` builds `Goo.icns` from these. |
| `goo-mark-1024.png` | The mark alone, in colour, on transparent. |
| `goo-mark-template-1024.png` | The mark alone in black, for template images: the menu bar and favicon. It looks like a black glyph on white and is meant to be tinted. |
| `goo-logo-sizes.png` | Contact sheet: every size at native pixels on light and dark, plus the template glyph at 16 pt @1x/@2x. |

Small sizes are drawn, not resampled. At 32 px and below the drops get bigger
and the gap between them wider, so they cannot close into one lump, and the
glass detail (refraction, rim) is dropped for a plain lit blue.

The in-app mark is the same two drops: `Sources/GooCore/GooShape.swift` draws
them (and the bridge between them when they touch), `OrbChoreography.swift`
moves them for each orb state, and `GooMark.swift` is the glyph for the notch
strip and menu bar. `Goo --orbfilm <file>` renders the motion as a contact
sheet.

## The layered icon (macOS 26+)

`Resources/Goo.icon` is the Icon Composer version: the two drops as two SVG
layers in `Assets/` (`big.svg`, `small.svg`) over the blue-black gradient,
marked as glass, so the system draws the Liquid Glass itself and makes the
Dark, Clear and Tinted looks. It is hand-written, not generated. The geometry
is the large-size `drops(px:)` from `makelogo.swift`, scaled to a 1024 canvas
that is the icon body. Open it in Icon Composer (inside Xcode) to edit.
`Scripts/bundle.sh` compiles it with `actool` into `Assets.car`; the `.icns`
above stays the macOS 14–15 icon.
