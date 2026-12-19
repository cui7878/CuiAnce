import CryptoKit
import FluidAudio
import Foundation
import Network

// hex-mod route2 ME D3: 键盘侧语音模型下载。严格模式下主 App 下载的
// 模型进不了键盘容器，键盘自己下：V2 经 FluidAudio ModelHub（与主 App
// 同一路径）；Ultra 按 ParakeetUltraModel 同一钉版文件表直下 + SHA256
// 校验（表复制自 HEXMobile/ParakeetUltraModel.swift，revision 同步责任
// 见 109-114-audit.md）。门控：完全访问 + Wi-Fi；完成后写 .hex-complete
// 标记、镜像就绪键并触发 KeyboardParakeet.warmUp。失败不写标记，听写
// 继续走系统识别（上游回退路径不变）。
@MainActor
enum KeyboardModelDownloader {
    private static var hasFullAccess: () -> Bool = { false }
    private static var downloading = false

    static func register(hasFullAccess: @escaping () -> Bool) {
        self.hasFullAccess = hasFullAccess
        KeyboardModelChannel.register { multilingual in
            Task { await download(multilingual: multilingual) }
        }
    }

    static func download(multilingual: Bool) async {
        guard !downloading else { return }
        guard hasFullAccess() else {
            KeyboardParakeetSettings().setKeyboardState(.unavailable, multilingual: multilingual)
            return
        }
        guard await isOnWiFi() else {
            KeyboardParakeetSettings().setKeyboardState(.unavailable, multilingual: multilingual)
            return
        }
        downloading = true
        defer { downloading = false }
        SpeechModelStore.prepareRoot()
        KeyboardParakeetSettings().setKeyboardState(.preparing, multilingual: multilingual)
        do {
            if multilingual {
                try await downloadUltra()
                SpeechModelStore.markComplete(SpeechModelStore.parakeetUltra)
                MultilingualParakeetSettings().isModelReady = true
            } else {
                try await ModelHub.download(.parakeetV2, to: SpeechModelStore.root)
                SpeechModelStore.markComplete(SpeechModelStore.parakeetV2)
            }
            await KeyboardParakeet.shared.warmUp()
        } catch {
            if multilingual {
                SpeechModelStore.clearComplete(SpeechModelStore.parakeetUltra)
                MultilingualParakeetSettings().isModelReady = false
            } else {
                SpeechModelStore.clearComplete(SpeechModelStore.parakeetV2)
            }
            KeyboardParakeetSettings().setKeyboardState(.unavailable, multilingual: multilingual)
        }
    }

    private static func isOnWiFi() async -> Bool {
        await withCheckedContinuation { continuation in
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { path in
                monitor.cancel()
                continuation.resume(returning: path.status == .satisfied && path.usesInterfaceType(.wifi))
            }
            monitor.start(queue: DispatchQueue(label: "hex.mod.wifi-check"))
        }
    }

    // MARK: Parakeet Ultra（钉版文件表，与 HEXMobile/ParakeetUltraModel 同步）

    private struct UltraFile {
        let path: String
        let size: Int64
        let sha256: String
    }

    private static let ultraRepository = "FluidInference/parakeet-ultra-coreml"
    private static let ultraRevision = "95eaa59a39d4394f047a4dc5cce480388a60d1b6"
    private static let ultraFiles: [UltraFile] = [
        UltraFile(path: "Preprocessor.mlmodelc/analytics/coremldata.bin", size: 243, sha256: "c9beeb989c8d66f8be11df59bc6df277ec76cee404f6865b46243835ef562f6d"),
        UltraFile(path: "Preprocessor.mlmodelc/coremldata.bin", size: 486, sha256: "dbde3f2300842c1fd51ef3ff948a0bcffe65ffd2dca10707f2509f32c1d65b1d"),
        UltraFile(path: "Preprocessor.mlmodelc/metadata.json", size: 2841, sha256: "2a98699e22d279dd37fa1d238aeb1c6db1df0d6fad687775324157689d8f3acf"),
        UltraFile(path: "Preprocessor.mlmodelc/model.mil", size: 28181, sha256: "4b8518a956450fec57f06c2a21bdffc26973f7f1fa6842fb38fe917f896b6b93"),
        UltraFile(path: "Preprocessor.mlmodelc/weights/weight.bin", size: 491_072, sha256: "129b76e3aeafa8afa3ea76d995b964b145fe83700d579f6ff42c4c38fa0968ea"),
        UltraFile(path: "Encoder.mlmodelc/analytics/coremldata.bin", size: 243, sha256: "d87101d824d6723cf95304da33755c3c60e762663b9ef2b0c4bd0aa166a09a0d"),
        UltraFile(path: "Encoder.mlmodelc/coremldata.bin", size: 514, sha256: "397a84a4062f563cbc5f56077c674f09a61d85be5090f61d2f1932afb92ac0fe"),
        UltraFile(path: "Encoder.mlmodelc/model.mil", size: 1_002_653, sha256: "f5d601568a4171d99a314c0fe3f6bc67715da2623732a3fb566e050ea83e5848"),
        UltraFile(path: "Encoder.mlmodelc/weights/weight.bin", size: 594_211_328, sha256: "315ba01f33cadbf601d43ac7f5c86208b7aa75fdaa34705c9869d5abe3521c9b"),
        UltraFile(path: "Decoder.mlmodelc/analytics/coremldata.bin", size: 243, sha256: "fe92b6cfaa012abd5248c0bc877832f19807015abffc60d87b8ccc8ccb48b3b5"),
        UltraFile(path: "Decoder.mlmodelc/coremldata.bin", size: 560, sha256: "3b06e66768f0df7e21795f50e2b29300e33eeb1a2579dc42c695279c2d308497"),
        UltraFile(path: "Decoder.mlmodelc/model.mil", size: 13110, sha256: "956f600207f88396017ca5c96cfa3acd5bfee60835a5b44b762e033a8fb28955"),
        UltraFile(path: "Decoder.mlmodelc/weights/weight.bin", size: 23_604_992, sha256: "02a0d219f281b9665bc10c8768649403b2eebbbf4b44c627041d948e0de11bb4"),
        UltraFile(path: "JointDecisionv3.mlmodelc/analytics/coremldata.bin", size: 243, sha256: "68d38ca646aebafa7a9329e2efda50f5767c49e89fdb5f77f212072bb66f97c4"),
        UltraFile(path: "JointDecisionv3.mlmodelc/coremldata.bin", size: 592, sha256: "5e3af5a4ce686f6c237cadbd9284e10d333bc0e1546633cd0e430e6194044bc4"),
        UltraFile(path: "JointDecisionv3.mlmodelc/model.mil", size: 11777, sha256: "791b3c3cf3eb2079c84623fc880f6bba008d1366e5f8b03e9a8ed8bd4d7194a0"),
        UltraFile(path: "JointDecisionv3.mlmodelc/weights/weight.bin", size: 12_642_764, sha256: "3f310b85b82341c53ec383025ab094a4e462ee1c592e1ad7c6bfe39cff66ca25"),
        UltraFile(path: "parakeet_vocab.json", size: 151_122, sha256: "7ec60e05f1b24480736ec0eed40900f4626bce1fa9a60fd700ec7e2a59198735"),
    ]

    private enum DownloadFailure: Error {
        case badStatus(Int)
        case corrupt(String)
    }

    private static func downloadUltra() async throws {
        let directory = SpeechModelStore.parakeetUltra
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let base = "https://huggingface.co/\(ultraRepository)/resolve/\(ultraRevision)"
        for file in ultraFiles {
            let destination = directory.appendingPathComponent(file.path)
            if fileSize(destination) == file.size, try sha256(of: destination) == file.sha256 {
                continue // 已验证文件跳过（断点续传粒度=文件）
            }
            try FileManager.default.createDirectory(
                at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            let partial = destination.appendingPathExtension("partial")
            let url = URL(string: "\(base)/\(file.path)")!
            let (temporary, response) = try await URLSession.shared.download(from: url)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(code) else { throw DownloadFailure.badStatus(code) }
            try? FileManager.default.removeItem(at: partial)
            try FileManager.default.moveItem(at: temporary, to: partial)
            guard fileSize(partial) == file.size, try sha256(of: partial) == file.sha256 else {
                try? FileManager.default.removeItem(at: partial)
                throw DownloadFailure.corrupt(file.path)
            }
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: partial, to: destination)
        }
    }

    private static func fileSize(_ url: URL) -> Int64? {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value
    }

    private static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 4 * 1024 * 1024), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

// hex-mod route2 ME: 拼音学习清除（键盘侧）。调用方先 releaseSession
// 释放 Rime 会话，再删 userdb：App Group 的 Library/Rime 与扩展侧
// Library/Rime（M3 的 userdir 回退路径）两处都扫，*.userdb* 全删。
nonisolated enum PinyinLearningClear {
    static func clear() {
        var roots: [URL] = []
        if let group = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: KeyboardBridge.appGroup) {
            roots.append(group.appendingPathComponent("Library/Rime", isDirectory: true))
        }
        if let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first {
            roots.append(library.appendingPathComponent("Rime", isDirectory: true))
        }
        for root in roots {
            guard let enumerator = FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: nil) else { continue }
            for case let url as URL in enumerator where url.lastPathComponent.contains(".userdb") {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }
}
