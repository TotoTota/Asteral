import Foundation
import ImageIO
import CoreGraphics

/// The image model Asteral can switch to: Qwen-Image-2.1-Turbo (8 steps) run by stable-diffusion.cpp with Metal.
enum ImageCatalog {
    static let displayName = "Qwen-Image-2.1-Turbo"
    static let license = "Qwen Research License: research and evaluation only. Commercial use, such as images for clients, needs a separate license from Qwen."

    static let build = Catalog.EngineBuild(
        version: "master-1091-b9d7176",
        url: URL(string: "https://github.com/leejet/stable-diffusion.cpp/releases/download/master-1091-b9d7176/sd-master-b9d7176-bin-Darwin-macOS-26.7.2-arm64.zip")!,
        sha256: "d672fc0b6189c7b3e9e09cde34f3846398c88b3756f1f60cd1135726a50336ee",
        folder: "sd-master-b9d7176")

    /// 4-bit denoiser (Unsloth recommends Q4_K_M for 8-step quality), 4-bit Qwen3-VL text encoder, bf16 VAE: about 10 GB.
    static let diffusion = Catalog.RemoteFile(repo: "unsloth/Qwen-Image-2.1-Turbo-GGUF", path: "qwen-image-2.1-turbo-Q4_K_M.gguf",
                                              size: 4_199_565_120, sha256: "8940e8b522af886e0c0f5afddf720e82dd223cb9a43580b5f61c4d740452ac20")
    static let textEncoder = Catalog.RemoteFile(repo: "unsloth/Qwen3-VL-8B-Instruct-GGUF", path: "Qwen3-VL-8B-Instruct-UD-Q4_K_XL.gguf",
                                                size: 5_148_699_488, sha256: "e3d1a6e87c5cb31e054f2c3bc0dd82ffde052f613de5eef3665b7bd33c9b703e")
    static let vae = Catalog.RemoteFile(repo: "unsloth/Qwen-Image-2.1-FP8", path: "vae/qwen_image_2.1_vae_bf16.safetensors",
                                        size: 675_508_656, sha256: "71879ffd5321e6d10c3c87513e2b474b1252efa7f3dec2969214a9bf06a6dd5c")
    static var files: [Catalog.RemoteFile] { [diffusion, textEncoder, vae] }
    static var totalBytes: Int64 { files.reduce(0) { $0 + $1.size } }

    /// The Turbo checkpoint's own 8-step schedule (it degrades with any other).
    static let sigmas = "1.0,0.978453,0.95418,0.926626,0.89508,0.845148,0.704534,0.414568,0.0"
    static let steps = 8
}

/// Runs one image at a time. Each image is its own process: it loads, draws and exits, so its memory is free
/// again the moment the image is done.
enum ImageEngine {
    struct Job {
        var prompt: String
        var width: Int
        var height: Int
        var seed: Int
        /// img2img / inpainting: the image to start from, the mask (white = redraw) and how much to change.
        var initImage: Data? = nil
        var mask: Data? = nil
        var strength: Double? = nil
    }

    struct Output {
        var png: Data
        var seconds: Double
        var width: Int
        var height: Int
        var seed: Int
    }

    /// Tests point this at a stand-in for sd-cli.
    nonisolated(unsafe) static var cliOverride: URL?

    static var folder: URL { Paths.models.appendingPathComponent("Qwen-Image-2.1-Turbo", isDirectory: true) }
    static var engineDir: URL { Paths.engines.appendingPathComponent(ImageCatalog.build.folder, isDirectory: true) }
    static var cli: URL { cliOverride ?? engineDir.appendingPathComponent("sd-cli") }
    static func local(_ f: Catalog.RemoteFile) -> URL { folder.appendingPathComponent((f.path as NSString).lastPathComponent) }

    static var engineInstalled: Bool { FileManager.default.isExecutableFile(atPath: cli.path) }

    static var missingFiles: [Catalog.RemoteFile] {
        if cliOverride != nil { return [] }
        return ImageCatalog.files.filter { f in
            ((try? FileManager.default.attributesOfItem(atPath: local(f).path)[.size] as? Int64) ?? -1) != f.size
        }
    }

    static var isInstalled: Bool { engineInstalled && missingFiles.isEmpty }

    /// Width and height as multiples of 32, at most about 2.4 megapixels so it fits next to macOS on 24 GB.
    static func clamp(width: Int, height: Int) -> (Int, Int) {
        var w = Double(min(max(width, 256), 2752)), h = Double(min(max(height, 256), 2752))
        let maxPixels = 2_400_000.0
        if w * h > maxPixels { let s = (maxPixels / (w * h)).squareRoot(); w *= s; h *= s }
        return (max(256, Int(w) / 32 * 32), max(256, Int(h) / 32 * 32))
    }

    static func arguments(_ job: Job, output: URL, initImage: URL? = nil, mask: URL? = nil) -> [String] {
        var args = [
            "--diffusion-model", local(ImageCatalog.diffusion).path,
            "--llm", local(ImageCatalog.textEncoder).path,
            "--vae", local(ImageCatalog.vae).path,
            "-p", job.prompt,
            "--steps", "\(ImageCatalog.steps)", "--cfg-scale", "1.0", "--sampling-method", "euler",
            "--sigmas", ImageCatalog.sigmas,
            "-W", "\(job.width)", "-H", "\(job.height)",
            "--seed", "\(job.seed)",
            "--diffusion-fa",
            "-o", output.path,
        ]
        // Large images decode the latent in tiles to keep the VAE's peak memory down.
        if job.width * job.height > 1_600_000 { args.append("--vae-tiling") }
        if let initImage {
            args += ["-i", initImage.path, "--strength", String(format: "%.2f", job.strength ?? (mask == nil ? 0.6 : 0.9))]
            if let mask { args += ["--mask", mask.path] }
        }
        return args
    }

    static func generate(_ job: Job) async throws -> Output {
        let tag = UUID().uuidString
        let out = Paths.temp.appendingPathComponent("image-\(tag).png")
        // The starting image and mask are written next to the output, at the size being drawn.
        let initURL = job.initImage.flatMap { resized($0, width: job.width, height: job.height, to: Paths.temp.appendingPathComponent("init-\(tag).png")) }
        let maskURL = initURL == nil ? nil : job.mask.flatMap { resized($0, width: job.width, height: job.height, to: Paths.temp.appendingPathComponent("mask-\(tag).png")) }
        defer { [initURL, maskURL].compactMap { $0 }.forEach { try? FileManager.default.removeItem(at: $0) } }
        let args = arguments(job, output: out, initImage: initURL, mask: maskURL)
        let started = Date()
        let result: (Int32, String) = try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process()
                p.executableURL = cli
                p.arguments = args
                var env = ProcessInfo.processInfo.environment
                env["HOME"] = Paths.engineHome.path
                env["TMPDIR"] = Paths.temp.path + "/"
                p.environment = env
                p.currentDirectoryURL = Paths.temp
                let pipe = Pipe()
                p.standardOutput = pipe
                p.standardError = pipe
                p.standardInput = FileHandle.nullDevice
                let log = Paths.logs.appendingPathComponent("image.log")
                FileManager.default.createFile(atPath: log.path, contents: Data("$ sd-cli \(args.map { $0.contains(" ") ? "\"\($0)\"" : $0 }.joined(separator: " "))\n".utf8))
                let handle = try? FileHandle(forWritingTo: log)
                handle?.seekToEndOfFile()
                var tail = ""
                let lock = NSLock()
                pipe.fileHandleForReading.readabilityHandler = { h in
                    let d = h.availableData
                    guard !d.isEmpty else { return }
                    handle?.write(d)
                    lock.lock(); tail = String((tail + String(decoding: d, as: UTF8.self)).suffix(2000)); lock.unlock()
                }
                do { try p.run() } catch { cont.resume(throwing: error); return }
                let deadline = Date().addingTimeInterval(20 * 60)
                while p.isRunning && Date() < deadline { usleep(100_000) }
                if p.isRunning { p.terminate(); usleep(500_000); if p.isRunning { kill(p.processIdentifier, SIGKILL) } }
                while p.isRunning { usleep(20_000) }
                pipe.fileHandleForReading.readabilityHandler = nil
                try? handle?.close()
                lock.lock(); let t = tail; lock.unlock()
                cont.resume(returning: (p.terminationStatus, t))
            }
        }
        defer { try? FileManager.default.removeItem(at: out) }
        guard result.0 == 0, let png = FileManager.default.contents(atPath: out.path), !png.isEmpty else {
            let last = result.1.split(separator: "\n").last.map(String.init) ?? ""
            throw NSError(domain: "Asteral", code: Int(result.0), userInfo: [NSLocalizedDescriptionKey: "Image generation failed (\(result.0)). \(last)"])
        }
        return Output(png: png, seconds: Date().timeIntervalSince(started), width: job.width, height: job.height, seed: job.seed)
    }

    /// Writes `data` (any image format) as a PNG of exactly width × height, which is what sd-cli expects.
    static func resized(_ data: Data, width: Int, height: Int, to url: URL) -> URL? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil), let image = CGImageSourceCreateImageAtIndex(src, 0, nil),
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let out = ctx.makeImage(), let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, out, nil)
        return CGImageDestinationFinalize(dest) ? url : nil
    }

    /// Downloads the engine (38 MB) and the three model files (about 10 GB), resuming partial files.
    static func install(_ downloader: Downloader, progress: @escaping (String, Downloader.Progress) -> Void) async throws {
        if !engineInstalled {
            let archive = Paths.engines.appendingPathComponent(ImageCatalog.build.url.lastPathComponent)
            try await downloader.fetch(ImageCatalog.build.url, to: archive, expectedSize: nil, sha256: ImageCatalog.build.sha256) { progress("stable-diffusion.cpp", $0) }
            let dest = engineDir
            try? FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
            let ditto = Process()
            ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            ditto.arguments = ["-x", "-k", archive.path, dest.path]
            try ditto.run()
            while ditto.isRunning { try? await Task.sleep(nanoseconds: 100_000_000) }
            try? FileManager.default.removeItem(at: archive)
            guard engineInstalled else { throw NSError(domain: "Asteral", code: 2, userInfo: [NSLocalizedDescriptionKey: "Could not unpack stable-diffusion.cpp."]) }
        }
        for f in missingFiles {
            try await downloader.fetch(f.url, to: local(f), expectedSize: f.size, sha256: f.sha256) { progress((f.path as NSString).lastPathComponent, $0) }
        }
    }
}

/// One image at a time; text requests wait while the text model is paused for an image.
actor ImageGate {
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    var isBusy: Bool { busy }

    func acquire() async {
        while busy { await withCheckedContinuation { waiters.append($0) } }
        busy = true
    }

    func release() {
        busy = false
        let w = waiters
        waiters.removeAll()
        w.forEach { $0.resume() }
    }

    /// Returns once no image is being made.
    func waitUntilFree() async {
        while busy { await withCheckedContinuation { waiters.append($0) } }
    }
}
