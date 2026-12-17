// Draws the app icon: a ring gauge, three quarters full. Usage: swift scripts/make-icon.swift <out.png>
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let ctx = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.setFillColor(CGColor(red: 0.10, green: 0.13, blue: 0.18, alpha: 1))
ctx.addPath(CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 185, cornerHeight: 185, transform: nil))
ctx.fillPath()
let c = CGPoint(x: 512, y: 512)
ctx.setLineWidth(96)
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.18))
ctx.strokeEllipse(in: CGRect(x: 272, y: 272, width: 480, height: 480))
ctx.setLineCap(.round)
ctx.setStrokeColor(CGColor(red: 1, green: 0.62, blue: 0.20, alpha: 1))
ctx.addArc(center: c, radius: 240, startAngle: .pi / 2, endAngle: -.pi, clockwise: true)
ctx.strokePath()
ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
ctx.fillEllipse(in: CGRect(x: 452, y: 452, width: 120, height: 120))
let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
guard CGImageDestinationFinalize(dest) else { fatalError("could not write the icon") }
