# Parabola

The mark is one throw. A task leaves on the left, follows a parabola and lands on the right. The dot where it lands is the only thing in color. The curve is a true parabola, drawn as one exact quadratic Bézier.

## Files

1. `logo.svg` is the mark in full color on a transparent background. Use it on light backgrounds.
2. `logo-mono.svg` is the same mark in Ink only, for places that take one color.
3. `menubar-template.svg` is the menu bar icon, black on transparent in an 18 x 18 pt box. Load it as an `NSImage` and set `isTemplate = true`, and macOS draws it in the menu bar's own color in light and dark.
4. `app-icon.svg` is the app icon at 1024 x 1024 px. The mark sits on a Paper rounded square with the standard macOS margins, an 824 px body in a 1024 px canvas.
5. `app-icon-small.svg` is the same icon with a heavier line and a larger dot. It fills the 16 and 32 px slots, where the main drawing gets too thin to read.
6. `app-icon-1024.png` is `app-icon.svg` rendered at 1024 px.
7. `AppIcon.icns` holds all ten sizes. `build-icns.sh` rebuilds it and the 1024 px PNG from the two icon SVGs with `iconutil`.

## Colors

| Name | Hex | Used for |
|---|---|---|
| Paper | `#F2EDE3` | app icon background, the arc on dark backgrounds |
| Ink | `#1C1F24` | the arc, the mono mark |
| Cobalt | `#2357A5` | the landing dot |

Cobalt is taken from İznik tile blue and is the only accent. On a dark background draw the arc in Paper and keep the dot Cobalt.

## Geometry

In a 100 unit box the curve is y = a(x - 46.8)² + 16 with a = 56 / 36.8², from (10, 72) to (88, 86.2), with the apex at (46.8, 16). Large sizes use a stroke of 10.5 and a dot of radius 10.5. Small sizes use a stroke of 16 and a dot of radius 14. In the menu bar the mark is 14 pt wide, which gives a line of about 1.8 pt, close to the SF Symbols next to it.

On macOS 26 the Dock and Finder add their own glass edge and highlights when they draw the icon. The files stay flat. That effect is controlled with an Icon Composer `.icon` file, which needs Xcode's asset compiler, and `scripts/build-app.sh` does not use one.
