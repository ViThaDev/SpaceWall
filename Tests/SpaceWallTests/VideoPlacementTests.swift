import XCTest
@testable import SpaceWall

final class VideoPlacementTests: XCTestCase {
    func testFillCoversDisplayWithoutStretchingLandscapeVideo() {
        let bounds = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let video = CGSize(width: 1920, height: 1080)
        let rect = VideoCanvas.videoRect(in: bounds, videoSize: video, fit: .fill)
        XCTAssertGreaterThanOrEqual(rect.width, bounds.width)
        XCTAssertGreaterThanOrEqual(rect.height, bounds.height)
        XCTAssertEqual(rect.width / rect.height, video.width / video.height, accuracy: 0.001)
        XCTAssertEqual(rect.midX, bounds.midX, accuracy: 0.001)
        XCTAssertEqual(rect.midY, bounds.midY, accuracy: 0.001)
    }

    func testFitKeepsTheWholePortraitVideoInsideDisplay() {
        let bounds = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let video = CGSize(width: 360, height: 640)
        let rect = VideoCanvas.videoRect(in: bounds, videoSize: video, fit: .fit)
        XCTAssertTrue(bounds.contains(rect))
        XCTAssertEqual(rect.height, bounds.height, accuracy: 0.001)
        XCTAssertEqual(rect.width / rect.height, video.width / video.height, accuracy: 0.001)
    }

    func testFillCropsPortraitVideoAndFitLetterboxesLandscapeVideo() {
        let bounds = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let portraitFill = VideoCanvas.videoRect(in: bounds, videoSize: CGSize(width: 360, height: 640), fit: .fill)
        XCTAssertEqual(portraitFill.width, bounds.width, accuracy: 0.001)
        XCTAssertGreaterThan(portraitFill.height, bounds.height)
        let landscapeFit = VideoCanvas.videoRect(in: bounds, videoSize: CGSize(width: 1920, height: 1080), fit: .fit)
        XCTAssertEqual(landscapeFit.width, bounds.width, accuracy: 0.001)
        XCTAssertLessThan(landscapeFit.height, bounds.height)
    }
}
