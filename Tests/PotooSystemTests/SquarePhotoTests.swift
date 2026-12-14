#if canImport(ImageIO)
import CoreGraphics
import Foundation
import ImageIO
import PotooInterface
@testable import PotooSystem
import Testing
import UniformTypeIdentifiers

struct SquarePhotoTests {
    private func png(width: Int, height: Int, color: (Int, Int) -> (UInt8, UInt8, UInt8)) throws -> Data {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        for y in 0..<height {
            for x in 0..<width {
                let (red, green, blue) = color(x, y)
                let offset = y * context.bytesPerRow + x * 4
                pixels[offset] = red
                pixels[offset + 1] = green
                pixels[offset + 2] = blue
                pixels[offset + 3] = 255
            }
        }
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func pixel(of jpeg: Data, x: Int, y: Int) throws -> (red: Int, blue: Int) {
        let source = try #require(CGImageSourceCreateWithData(jpeg as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        let offset = (image.height - 1 - y) * context.bytesPerRow + x * 4
        return (Int(pixels[offset]), Int(pixels[offset + 2]))
    }

    @Test func aWidePhotoBecomesItsMiddleSquareAsASmallJPEG() throws {
        let wide = try png(width: 900, height: 300) { x, _ in x < 450 ? (255, 0, 0) : (0, 0, 255) }
        let jpeg = try #require(SquarePhoto.jpeg(from: wide))
        let source = try #require(CGImageSourceCreateWithData(jpeg as CFData, nil))
        #expect(CGImageSourceGetType(source) as String? == UTType.jpeg.identifier)
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(image.width == PlayerPhoto.side && image.height == PlayerPhoto.side)
        #expect(jpeg.count < 40_000)
        let left = try pixel(of: jpeg, x: 20, y: 128)
        let right = try pixel(of: jpeg, x: 236, y: 128)
        #expect(left.red > 200 && left.blue < 60)
        #expect(right.blue > 200 && right.red < 60)
    }

    @Test func aTallPhotoKeepsItsMiddleAndASmallOneIsEnlarged() throws {
        let tall = try png(width: 300, height: 900) { _, y in y < 300 ? (0, 255, 0) : y < 600 ? (255, 0, 0) : (0, 255, 0) }
        let jpeg = try #require(SquarePhoto.jpeg(from: tall))
        let top = try pixel(of: jpeg, x: 128, y: 10)
        #expect(top.red > 200)
        let small = try png(width: 64, height: 32) { _, _ in (0, 0, 255) }
        let enlarged = try #require(SquarePhoto.jpeg(from: small))
        #expect(try pixel(of: enlarged, x: 100, y: 100).blue > 200)
    }

    @Test func somethingThatIsNotAnImageGivesNothing() {
        #expect(SquarePhoto.jpeg(from: Data("not an image".utf8)) == nil)
    }
}
#endif
