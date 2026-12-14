import Testing
import SimpleCore

/// The darkening behind the job-coloured buttons.
struct ContrastTests {
    @Test func whiteOnBlackAndWhite() {
        #expect(abs(Contrast.againstWhite(red: 0, green: 0, blue: 0) - 21) < 0.01)
        #expect(abs(Contrast.againstWhite(red: 1, green: 1, blue: 1) - 1) < 0.01)
    }

    @Test func theAccentNeedsNoDarkening() {
        // #C93400: white on it is 5.3:1 already.
        #expect(Contrast.darkening(red: 0.788, green: 0.204, blue: 0) == 0)
    }

    @Test(arguments: [(1.0, 0.231, 0.188), (0.0, 0.478, 1.0), (0.204, 0.780, 0.349), (1.0, 1.0, 1.0)])
    func darkensJustEnough(red: Double, green: Double, blue: Double) {
        let amount = Contrast.darkening(red: red, green: green, blue: blue)
        let keep = 1 - amount
        #expect(Contrast.againstWhite(red: red * keep, green: green * keep, blue: blue * keep) >= Contrast.minimum)
        // One step less would not pass.
        let less = keep + 0.05
        #expect(amount == 0 || Contrast.againstWhite(red: red * less, green: green * less, blue: blue * less) < Contrast.minimum)
    }
}
