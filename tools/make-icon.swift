// Renders the 1024x1024 app icon at build time so no binary file lives in the repo.
// Design: ink prompt chevron and vermilion underscore on paper background.
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let size = 1024
let cs = CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                          bytesPerRow: 0, space: cs,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { exit(1) }
let S = CGFloat(size)
// paper background
ctx.setFillColor(red: 0.980, green: 0.973, blue: 0.957, alpha: 1)
ctx.fill(CGRect(x: 0, y: 0, width: S, height: S))
// prompt chevron ">"
ctx.setStrokeColor(red: 0.110, green: 0.102, blue: 0.090, alpha: 1)
ctx.setLineWidth(S * 0.075)
ctx.setLineCap(.round)
ctx.setLineJoin(.round)
let chevron = CGMutablePath()
chevron.move(to: CGPoint(x: S * 0.30, y: S * 0.68))
chevron.addLine(to: CGPoint(x: S * 0.54, y: S * 0.50))
chevron.addLine(to: CGPoint(x: S * 0.30, y: S * 0.32))
ctx.addPath(chevron)
ctx.strokePath()
// vermilion underscore "_"
ctx.setStrokeColor(red: 0.780, green: 0.243, blue: 0.114, alpha: 1)
let underscore = CGMutablePath()
underscore.move(to: CGPoint(x: S * 0.60, y: S * 0.32))
underscore.addLine(to: CGPoint(x: S * 0.82, y: S * 0.32))
ctx.addPath(underscore)
ctx.strokePath()

guard let img = ctx.makeImage() else { exit(1) }
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon-1024.png"
let url = URL(fileURLWithPath: out)
guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { exit(1) }
CGImageDestinationAddImage(dest, img, nil)
guard CGImageDestinationFinalize(dest) else { exit(1) }
print("wrote \(out)")
