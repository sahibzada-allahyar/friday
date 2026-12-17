import Foundation
import ImageIO
import Vision

// The runner pipes these local OCR lines directly to its scorer. Never write
// extracted strings to the report. Only process FixtureProof images.
for name in CommandLine.arguments.dropFirst() {
  let url = URL(fileURLWithPath: name)
  guard
    url.lastPathComponent.range(of: #"^desktop-[0-9]+\.png$"#, options: .regularExpression) != nil,
    let file = CGImageSourceCreateWithURL(url as CFURL, nil),
    let image = CGImageSourceCreateImageAtIndex(file, 0, nil),
    image.width >= 1700, image.height >= 1000
  else { exit(2) }
  func text(_ region: CGRect) throws -> String {
    guard let part = image.cropping(to: region) else { exit(2) }
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.recognitionLanguages = ["en-US"]
    request.usesLanguageCorrection = false
    try VNImageRequestHandler(cgImage: part).perform([request])
    return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(
      separator: " ")
  }
  do {
    let display = try text(CGRect(x: 50, y: 630, width: 1660, height: 142))
    let label = try text(CGRect(x: image.width - 942, y: 184, width: 942, height: 282))
    print(
      String(decoding: try JSONSerialization.data(withJSONObject: [display, label]), as: UTF8.self))
  } catch {
    FileHandle.standardError.write(Data("Vision could not score the local proof. No result is available.\n".utf8))
    exit(3)
  }
}
