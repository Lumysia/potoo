import PotooInterface
import PotooKeeping
import Testing

struct GameCaptureTests {
    @Test(arguments: [
        (1080, 3_840.0, 2_160.0, 1_920, 1_080),
        (720, 1_512.0, 945.0, 1_152, 720),
        (1080, 1_281.0, 721.0, 1_280, 720),
        (540, 600.0, 1_000.0, 540, 900),
    ])
    func aWindowKeepsItsProportionsAndNeverGrows(side: Int, width: Double, height: Double, pictureWidth: Int, pictureHeight: Int) {
        let size = GamePictureSize(side: side, framesPerSecond: 60).fitting(width: width, height: height)
        #expect(size == (pictureWidth, pictureHeight))
    }
}
