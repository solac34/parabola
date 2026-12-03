#!/bin/sh
# Rebuilds AppIcon.icns and app-icon-1024.png from app-icon.svg and app-icon-small.svg.
#
#   design/brand/build-icns.sh
#
# The 16 and 32 px slots come from app-icon-small.svg, every other slot from app-icon.svg.
set -eu

here="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

cat > "$work/render.swift" <<'SWIFT'
import AppKit
let a = CommandLine.arguments
let px = Int(a[3])!
guard let img = NSImage(contentsOfFile: a[1]) else { fatalError("cannot read \(a[1])") }
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = NSSize(width: px, height: px)
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
NSGraphicsContext.current?.imageInterpolation = .high
img.draw(in: NSRect(x: 0, y: 0, width: px, height: px))
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: a[2]))
SWIFT
swiftc -O "$work/render.swift" -o "$work/render"

set="$work/AppIcon.iconset"
mkdir "$set"
r() { "$work/render" "$here/$1" "$set/$2" "$3"; }
r app-icon-small.svg icon_16x16.png 16
r app-icon-small.svg icon_16x16@2x.png 32
r app-icon-small.svg icon_32x32.png 32
r app-icon.svg icon_32x32@2x.png 64
r app-icon.svg icon_128x128.png 128
r app-icon.svg icon_128x128@2x.png 256
r app-icon.svg icon_256x256.png 256
r app-icon.svg icon_256x256@2x.png 512
r app-icon.svg icon_512x512.png 512
r app-icon.svg icon_512x512@2x.png 1024

iconutil -c icns "$set" -o "$here/AppIcon.icns"
cp "$set/icon_512x512@2x.png" "$here/app-icon-1024.png"
echo "$here/AppIcon.icns"
