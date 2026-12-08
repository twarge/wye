// Puts a simulator screenshot in the device's own bezel, as Simulator draws it,
// without Simulator: the bezel, the screen's rounded corners and the camera
// cutout all come from the device type's files in Xcode.
//
//   swift frame-device.swift <screenshot.png> "<device type>" <out.png>
//
// The device type is a name `xcrun simctl list devicetypes` gives, such as
// "iPhone 17 Pro". The output has a transparent surround, so it sits on a light
// or a dark page alike; the bezel is the same in both.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let arguments = CommandLine.arguments
guard arguments.count == 4 else {
    FileHandle.standardError.write(Data("usage: frame-device <screenshot.png> <device type> <out.png>\n".utf8))
    exit(2)
}
let screenshotURL = URL(fileURLWithPath: arguments[1])
let deviceName = arguments[2]
let outputURL = URL(fileURLWithPath: arguments[3])

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("frame-device: \(message)\n".utf8))
    exit(1)
}

// MARK: Where Xcode keeps the device and its chrome

let deviceTypeFolders = [
    "/Library/Developer/CoreSimulator/Profiles/DeviceTypes",
    "/Applications/Xcode.app/Contents/Developer/Platforms/iPhoneOS.platform/Library/Developer/CoreSimulator/Profiles/DeviceTypes",
]
guard let deviceResources = deviceTypeFolders
    .map({ URL(fileURLWithPath: $0).appending(path: "\(deviceName).simdevicetype/Contents/Resources") })
    .first(where: { FileManager.default.fileExists(atPath: $0.path) }) else { fail("no device type named \(deviceName)") }

func plist(_ url: URL) -> [String: Any] {
    guard let data = try? Data(contentsOf: url),
          let value = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    else { fail("cannot read \(url.path)") }
    return value
}

let profile = plist(deviceResources.appending(path: "profile.plist"))
let capabilities = plist(deviceResources.appending(path: "capabilities.plist"))
let screenScale = ((capabilities["capabilities"] as? [String: Any])?["main-screen-scale"] as? Double)
    ?? (capabilities["main-screen-scale"] as? Double) ?? 3
guard let chromeID = profile["chromeIdentifier"] as? String else { fail("\(deviceName) names no chrome") }

let chromeFolder = URL(fileURLWithPath: "/Library/Developer/DeviceKit/Chrome")
let chromeBundles = (try? FileManager.default.contentsOfDirectory(at: chromeFolder, includingPropertiesForKeys: nil)) ?? []
guard let chrome = chromeBundles.first(where: {
    (plist($0.appending(path: "Contents/Info.plist"))["CFBundleIdentifier"] as? String) == chromeID
})?.appending(path: "Contents/Resources") else { fail("no chrome bundle \(chromeID)") }

struct ChromeFile: Decodable {
    struct Images: Decodable { var composite: String }
    struct Input: Decodable {
        struct Offsets: Decodable { var normal: Point }
        struct Point: Decodable { var x: Double; var y: Double }
        var image: String?
        var onTop: Bool?
        var anchor: String?
        var offsets: Offsets?
    }
    var images: Images
    var inputs: [Input]?
}
guard let chromeData = try? Data(contentsOf: chrome.appending(path: "chrome.json")),
      let chromeFile = try? JSONDecoder().decode(ChromeFile.self, from: chromeData) else { fail("cannot read chrome.json") }

// MARK: Drawing

func pdf(_ url: URL) -> CGPDFPage? {
    CGPDFDocument(url as CFURL)?.page(at: 1)
}

func pdfSize(_ page: CGPDFPage) -> CGSize {
    page.getBoxRect(.mediaBox).size
}

/// Draws a PDF page into `rect`, given in pixels from the top left of a canvas `height` tall.
func draw(_ page: CGPDFPage, in rect: CGRect, on context: CGContext, height: CGFloat) {
    let box = page.getBoxRect(.mediaBox)
    context.saveGState()
    context.translateBy(x: rect.minX, y: height - rect.maxY)
    context.scaleBy(x: rect.width / box.width, y: rect.height / box.height)
    context.drawPDFPage(page)
    context.restoreGState()
}

func bitmap(_ width: Int, _ height: Int) -> CGContext {
    CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
              space: CGColorSpace(name: CGColorSpace.sRGB)!,
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}

guard let source = CGImageSourceCreateWithURL(screenshotURL as CFURL, nil),
      let screenshot = CGImageSourceCreateImageAtIndex(source, 0, nil) else { fail("cannot read the screenshot") }
guard let composite = pdf(chrome.appending(path: "\(chromeFile.images.composite).pdf")) else { fail("no composite") }

let screen = CGSize(width: screenshot.width, height: screenshot.height)
let body = CGSize(width: (pdfSize(composite).width * screenScale).rounded(),
                  height: (pdfSize(composite).height * screenScale).rounded())
guard body.width > screen.width, body.height > screen.height else {
    fail("the screenshot (\(Int(screen.width))x\(Int(screen.height))) is not this device's portrait screen")
}

// The buttons stand a little proud of the body; leave room for them.
let margin = (4 * screenScale).rounded()
let canvas = CGSize(width: body.width + 2 * margin, height: body.height)
let bodyRect = CGRect(x: margin, y: 0, width: body.width, height: body.height)
let screenRect = CGRect(x: bodyRect.minX + (body.width - screen.width) / 2,
                        y: (body.height - screen.height) / 2,
                        width: screen.width, height: screen.height)

let context = bitmap(Int(canvas.width), Int(canvas.height))

func drawButtons(onTop: Bool) {
    for input in chromeFile.inputs ?? [] where (input.onTop ?? false) == onTop {
        guard let name = input.image, let offset = input.offsets?.normal,
              let page = pdf(chrome.appending(path: "\(name).pdf")) else { continue }
        let size = CGSize(width: pdfSize(page).width * screenScale, height: pdfSize(page).height * screenScale)
        let x: CGFloat = switch input.anchor {
        case "right": bodyRect.maxX + margin - size.width
        default: bodyRect.minX - margin
        }
        let y = offset.y * screenScale
        draw(page, in: CGRect(x: x, y: y, width: size.width, height: size.height), on: context, height: canvas.height)
    }
}

drawButtons(onTop: false)
draw(composite, in: bodyRect, on: context, height: canvas.height)

// The screen, with the device's own rounded corners.
let screenLayer = bitmap(Int(screen.width), Int(screen.height))
screenLayer.draw(screenshot, in: CGRect(origin: .zero, size: screen))
if let maskName = profile["framebufferMask"] as? String,
   let mask = pdf(deviceResources.appending(path: "\(maskName).pdf")) {
    screenLayer.setBlendMode(.destinationIn)
    draw(mask, in: CGRect(origin: .zero, size: screen), on: screenLayer, height: screen.height)
}
context.draw(screenLayer.makeImage()!, in: CGRect(x: screenRect.minX, y: canvas.height - screenRect.maxY,
                                                  width: screen.width, height: screen.height))

// The Dynamic Island. Its art in the device type is an empty page, and
// Simulator draws a black capsule; this one is measured off a Simulator
// window capture: 122.3 x 35.7 points, 13.7 points below the top of the screen.
if profile["sensorBarImage"] != nil {
    let size = CGSize(width: 122.33 * screenScale, height: 35.67 * screenScale)
    let island = CGRect(x: screenRect.midX - size.width / 2, y: screenRect.minY + 13.67 * screenScale,
                        width: size.width, height: size.height)
    let flipped = CGRect(x: island.minX, y: canvas.height - island.maxY, width: island.width, height: island.height)
    context.setFillColor(CGColor(gray: 0, alpha: 1))
    context.addPath(CGPath(roundedRect: flipped, cornerWidth: size.height / 2, cornerHeight: size.height / 2, transform: nil))
    context.fillPath()
}
drawButtons(onTop: true)

guard let destination = CGImageDestinationCreateWithURL(outputURL as CFURL, UTType.png.identifier as CFString, 1, nil)
else { fail("cannot write \(outputURL.path)") }
CGImageDestinationAddImage(destination, context.makeImage()!, nil)
guard CGImageDestinationFinalize(destination) else { fail("cannot write \(outputURL.path)") }
