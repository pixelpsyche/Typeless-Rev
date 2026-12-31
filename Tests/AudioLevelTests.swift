import Testing
import CadenceCore

@Suite struct AudioLevelTests {
    @Test func testSilenceIsEmpty() {
        #expect(AudioLevel.meter(rms: 0) == 0)
        #expect(AudioLevel.meter(rms: 0.0001) == 0)  // -80 dBFS
    }

    @Test func testLoudSoundsFillTheMeter() {
        #expect(AudioLevel.meter(rms: 1) == 1)
        #expect(AudioLevel.meter(rms: 0.5) == 1)  // -6 dBFS
    }

    @Test func testSpeechLevelsLandInTheMiddle() {
        let level = AudioLevel.meter(rms: 0.04)  // about -28 dBFS
        #expect(level > 0.3)
        #expect(level < 0.8)
    }

    @Test func testMeterRisesWithAmplitude() {
        #expect(AudioLevel.meter(rms: 0.01) < AudioLevel.meter(rms: 0.05))
        #expect(AudioLevel.meter(rms: 0.05) < AudioLevel.meter(rms: 0.2))
    }

    @Test func testRMSOfASquareWave() {
        let samples: [Float] = [0.5, -0.5, 0.5, -0.5]
        #expect(abs((samples.withUnsafeBufferPointer { AudioLevel.rms($0) }) - (0.5)) <= 1e-6)
        #expect([Float]().withUnsafeBufferPointer { AudioLevel.rms($0) } == 0)
    }
}
