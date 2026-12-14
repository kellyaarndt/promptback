import AVFoundation
import Foundation
import KokoroCoreML
import PromptBackCore

// Benchmarks native Kokoro and writes a WAV to listen to.
// Usage: swift run -c release kokoro-bench <model dir> <voice> <out.wav> [text]

let args = CommandLine.arguments
guard args.count >= 4 else {
    print("usage: kokoro-bench <model dir> <voice> <out.wav> [text]")
    exit(2)
}
// Numbers are spelled out the way the app does it.
let text = SpokenNumbers.expand(args.count > 4 ? args[4] :
    "I've finished the refactor, and all twenty-six tests pass. The main change is in how sessions are tracked: PromptBack now checks every ten seconds whether a session was archived or deleted, and removes it from the list. One thing to watch. This relies on the desktop app's internal files, so an update could break it.")

/// Memory footprint in MB, the figure Activity Monitor shows.
func memoryMB() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let kr = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    return kr == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
}

let t0 = Date()
let kokoro = try KokoroVoices(directory: URL(fileURLWithPath: args[1]))
try kokoro.warmUp(voice: args[2])
print(String(format: "load + warm-up: %.1fs, memory %.0f MB, %d voices", Date().timeIntervalSince(t0), memoryMB(), kokoro.voices.count))

print("phonemes: \(try kokoro.phonemes(text, voice: args[2]))")

let t1 = Date()
let samples = try kokoro.synthesize(text, voice: args[2], speed: 1.0)
let elapsed = Date().timeIntervalSince(t1)
let seconds = Double(samples.count) / Double(KokoroVoices.sampleRate)
print(String(format: "%@: %.1fs of audio in %.1fs (%.1fx faster than real time), memory %.0f MB",
             args[2], seconds, elapsed, seconds / elapsed, memoryMB()))

let peak = samples.map(abs).max() ?? 0
let rms = (samples.map { $0 * $0 }.reduce(0, +) / Float(max(samples.count, 1))).squareRoot()
print(String(format: "level: peak %.2f, rms %.3f (1.0 is full scale)", peak, rms))

let format = AVAudioFormat(standardFormatWithSampleRate: Double(KokoroVoices.sampleRate), channels: 1)!
let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))!
buffer.frameLength = AVAudioFrameCount(samples.count)
samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
// In its own scope so the file closes (and writes its header) before the program exits.
do {
    let file = try AVAudioFile(forWriting: URL(fileURLWithPath: args[3]), settings: format.settings)
    try file.write(from: buffer)
}
print("wrote \(args[3])")
