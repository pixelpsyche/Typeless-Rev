import CadenceCore
import Cocoa

// Developer entry points; the system launches the input method with no arguments.
//   --selftest          exercise the embedded librime and bilingual typing rules, then exit
//   --selftest-speech   transcribe synthesized speech through the voice pipeline, then exit
//   --selftest-ui       build the menu bar menu, Settings window, HUD, and candidate bar, check them, then exit
//   --screenshot-ui DIR render PNG screenshots of the Settings window, candidate bar, and Voice HUD into DIR, then exit
//   --selftest-mlx [--model <id>]   install (if needed) and exercise local MLX GPU refinement, then exit
//   --install-mlx-model [<id>]      download and verify a curated local MLX model, then exit
//   --refine-mlx TEXT [--model <id>] [--mode polish|correct|en|zh] [--before CONTEXT] [--app BUNDLE-ID]
//   --selftest-agent [claude|codex|agy|all]  live-check installed local CLI agent refinement, then exit
//   --refine-text TEXT [--agent claude|codex|agy] [--mode polish|correct|en|zh] [--before CONTEXT] [--app BUNDLE-ID]
//   --register          register and enable this bundle as an input source, then exit
//   --disable-legacy    turn off input sources an older build registered, then exit
if CommandLine.arguments.contains("--selftest") { exit(SelfTest.run()) }
if CommandLine.arguments.contains("--selftest-speech") { exit(SpeechSelfTest.run()) }
if CommandLine.arguments.contains("--selftest-ui") { exit(UISelfTest.run()) }
if let i = CommandLine.arguments.firstIndex(of: "--screenshot-ui") {
    let dir = i + 1 < CommandLine.arguments.count ? CommandLine.arguments[i + 1] : "build/ui-screenshots"
    exit(UISelfTest.captureScreenshots(to: dir))
}
if CommandLine.arguments.contains("--selftest-mlx") {
    let modelID = CommandLine.arguments.firstIndex(of: "--model").flatMap { idx in
        idx + 1 < CommandLine.arguments.count ? CommandLine.arguments[idx + 1] : nil
    }
    exit(MLXSelfTest.run(modelID: modelID))
}
if let i = CommandLine.arguments.firstIndex(of: "--install-mlx-model") {
    let next = i + 1 < CommandLine.arguments.count ? CommandLine.arguments[i + 1] : nil
    let modelID = (next?.hasPrefix("--") == false) ? next : nil
    exit(MLXSelfTest.installModel(modelID: modelID))
}
if let i = CommandLine.arguments.firstIndex(of: "--refine-mlx") {
    let modelID = CommandLine.arguments.firstIndex(of: "--model").flatMap { idx in
        idx + 1 < CommandLine.arguments.count ? CommandLine.arguments[idx + 1] : nil
    }
    let modeArg = CommandLine.arguments.firstIndex(of: "--mode").flatMap { idx in
        idx + 1 < CommandLine.arguments.count ? CommandLine.arguments[idx + 1] : nil
    }
    let before = CommandLine.arguments.firstIndex(of: "--before").flatMap { idx in
        idx + 1 < CommandLine.arguments.count ? CommandLine.arguments[idx + 1] : nil
    }
    let app = CommandLine.arguments.firstIndex(of: "--app").flatMap { idx in
        idx + 1 < CommandLine.arguments.count ? CommandLine.arguments[idx + 1] : nil
    }
    let textArgs = CommandLine.arguments.dropFirst(i + 1).prefix { !$0.hasPrefix("--") }
    exit(MLXSelfTest.refineText(
        textArgs.joined(separator: " "),
        modelID: modelID,
        modeName: modeArg,
        before: before,
        style: AppStyle.forApp(app)))
}
if let i = CommandLine.arguments.firstIndex(of: "--selftest-agent") {
    let target = i + 1 < CommandLine.arguments.count ? CommandLine.arguments[i + 1] : nil
    exit(AgentSelfTest.run(target: target))
}
if let i = CommandLine.arguments.firstIndex(of: "--refine-text") {
    let agent = CommandLine.arguments.firstIndex(of: "--agent").flatMap { idx in
        idx + 1 < CommandLine.arguments.count ? AgentBackend(rawValue: CommandLine.arguments[idx + 1]) : nil
    }
    let modeArg = CommandLine.arguments.firstIndex(of: "--mode").flatMap { idx in
        idx + 1 < CommandLine.arguments.count ? CommandLine.arguments[idx + 1] : nil
    }
    let before = CommandLine.arguments.firstIndex(of: "--before").flatMap { idx in
        idx + 1 < CommandLine.arguments.count ? CommandLine.arguments[idx + 1] : nil
    }
    let app = CommandLine.arguments.firstIndex(of: "--app").flatMap { idx in
        idx + 1 < CommandLine.arguments.count ? CommandLine.arguments[idx + 1] : nil
    }
    let textArgs = CommandLine.arguments.dropFirst(i + 1).prefix { !$0.hasPrefix("--") }
    exit(AgentSelfTest.refineText(
        textArgs.joined(separator: " "),
        backend: agent,
        modeName: modeArg,
        before: before,
        style: AppStyle.forApp(app)))
}
if CommandLine.arguments.contains("--register") { exit(InputSourceRegistration.register()) }
if CommandLine.arguments.contains("--disable-legacy") { exit(InputSourceRegistration.disableLegacy()) }

let application = NSApplication.shared
let delegate = AppDelegate()
application.delegate = delegate
application.setActivationPolicy(.accessory)
application.run()
