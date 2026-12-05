import Flutter
import Foundation
import UIKit

#if canImport(LiteRTLM)
import LiteRTLM
#endif

/// Native iOS MethodChannel & EventChannel bridge for Google AI Edge LiteRT-LM
/// running quantized Gemma 4 E2B (.litertlm / .task) locally via Metal (GPU) or CPU.
///
/// Integration:
///   In Xcode -> File -> Add Package Dependencies...
///   URL: https://github.com/google-ai-edge/LiteRT-LM
///   Target: Runner (LiteRTLM product)
final class LiteRtLmPlugin: NSObject, FlutterPlugin, FlutterStreamHandler {
    static let methodChannelName = "com.aireminder.ai_reminder_app/litert_lm"
    static let eventChannelName = "com.aireminder.ai_reminder_app/litert_lm_stream"

    private var eventSink: FlutterEventSink?
    private var loadedModelPath: String?
    private var activeBackend: String?
    private var activeTask: Task<Void, Never>?

    #if canImport(LiteRTLM)
    private var engine: Engine?
    #endif

    static func register(with registrar: FlutterPluginRegistrar) {
        let instance = LiteRtLmPlugin()

        let methodChannel = FlutterMethodChannel(
            name: methodChannelName,
            binaryMessenger: registrar.messenger()
        )
        registrar.addMethodCallDelegate(instance, channel: methodChannel)

        let eventChannel = FlutterEventChannel(
            name: eventChannelName,
            binaryMessenger: registrar.messenger()
        )
        eventChannel.setStreamHandler(instance)
    }

    func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
        self.eventSink = events
        return nil
    }

    func onCancel(withArguments arguments: Any?) -> FlutterError? {
        activeTask?.cancel()
        self.eventSink = nil
        return nil
    }

    func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        switch call.method {
        case "getRuntimeStatus":
            result(buildRuntimeStatus())
        case "getDeviceMemoryInfo":
            result(buildDeviceMemoryInfo())
        case "initializeModel":
            handleInitializeModel(call: call, result: result)
        case "generate":
            handleGenerate(call: call, result: result)
        case "generateStream":
            handleGenerateStream(call: call, result: result)
        case "unloadModel":
            unloadInternal()
            result(nil)
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    private func buildRuntimeStatus() -> [String: Any?] {
        #if canImport(LiteRTLM)
        let linked = true
        let loaded = engine != nil
        let detail = loaded
            ? "Gemma 4 E2B runtime ready (\(activeBackend ?? "GPU"))."
            : "LiteRTLM SPM package linked. Ready to load a .litertlm model."
        #else
        let linked = false
        let loaded = false
        let detail = "LiteRTLM Swift Package not added yet. Add https://github.com/google-ai-edge/LiteRT-LM in Xcode."
        #endif

        return [
            "nativeLibraryLinked": linked,
            "isModelLoaded": loaded,
            "loadedModelPath": loadedModelPath,
            "activeBackend": activeBackend,
            "runtimeName": "LiteRT-LM iOS",
            "detail": detail
        ]
    }

    private func buildDeviceMemoryInfo() -> [String: Any?] {
        let physicalBytes = ProcessInfo.processInfo.physicalMemory
        let totalMb = Int(physicalBytes / (1024 * 1024))
        var availMb = totalMb / 2
        if #available(iOS 13.0, *) {
            let procAvail = os_proc_available_memory()
            if procAvail > 0 {
                availMb = Int(procAvail / (1024 * 1024))
            }
        }
        let device = UIDevice.current
        return [
            "totalRamMb": totalMb,
            "availableRamMb": availMb,
            "platformSummary": "\(device.model) (iOS \(device.systemVersion))"
        ]
    }

    private func handleInitializeModel(call: FlutterMethodCall, result: @escaping FlutterResult) {
        guard let args = call.arguments as? [String: Any],
              let modelPath = args["modelPath"] as? String,
              !modelPath.isEmpty else {
            result(FlutterError(code: "INVALID_ARGS", message: "modelPath is required", details: nil))
            return
        }

        let backendName = (args["backend"] as? String) ?? "GPU"
        guard FileManager.default.fileExists(atPath: modelPath) else {
            result(FlutterError(code: "MODEL_NOT_FOUND", message: "Model file not found at \(modelPath)", details: nil))
            return
        }

        #if canImport(LiteRTLM)
        Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            do {
                self.unloadInternal()
                let backend: Backend = backendName.uppercased() == "CPU" ? .cpu : .gpu
                let config = try EngineConfig(
                    modelPath: modelPath,
                    backend: backend,
                    cacheDir: NSTemporaryDirectory()
                )
                let newEngine = Engine(engineConfig: config)
                try await newEngine.initialize()

                await MainActor.run {
                    self.engine = newEngine
                    self.loadedModelPath = modelPath
                    self.activeBackend = backendName
                    result(self.buildRuntimeStatus())
                }
            } catch {
                await MainActor.run {
                    result(FlutterError(
                        code: "INIT_FAILED",
                        message: "Failed to initialize LiteRT-LM model: \(error.localizedDescription)",
                        details: nil
                    ))
                }
            }
        }
        #else
        result(FlutterError(
            code: "LITERT_NOT_LINKED",
            message: "LiteRTLM Swift Package is not linked in Xcode.",
            details: nil
        ))
        #endif
    }

    private func handleGenerate(call: FlutterMethodCall, result: @escaping FlutterResult) {
        guard let args = call.arguments as? [String: Any],
              let prompt = args["prompt"] as? String,
              !prompt.isEmpty else {
            result(FlutterError(code: "INVALID_ARGS", message: "prompt is required", details: nil))
            return
        }

        #if canImport(LiteRTLM)
        guard let activeEngine = engine else {
            result(FlutterError(code: "MODEL_NOT_LOADED", message: "Initialize Gemma 4 E2B before calling generate().", details: nil))
            return
        }

        Task.detached(priority: .userInitiated) {
            do {
                let conversation = try await activeEngine.createConversation()
                let response = try await conversation.sendMessage(Message(prompt))
                let text = response.toString
                await MainActor.run {
                    result(text)
                }
            } catch {
                await MainActor.run {
                    result(FlutterError(
                        code: "INFERENCE_FAILED",
                        message: "LiteRT-LM inference failed: \(error.localizedDescription)",
                        details: nil
                    ))
                }
            }
        }
        #else
        result(FlutterError(
            code: "LITERT_NOT_LINKED",
            message: "LiteRTLM Swift Package is not linked in Xcode.",
            details: nil
        ))
        #endif
    }

    private func handleGenerateStream(call: FlutterMethodCall, result: @escaping FlutterResult) {
        guard let args = call.arguments as? [String: Any],
              let prompt = args["prompt"] as? String,
              !prompt.isEmpty else {
            result(FlutterError(code: "INVALID_ARGS", message: "prompt is required", details: nil))
            return
        }

        let requestId = (args["requestId"] as? String) ?? ""

        #if canImport(LiteRTLM)
        guard let activeEngine = engine else {
            result(FlutterError(code: "MODEL_NOT_LOADED", message: "Initialize Gemma 4 E2B before calling generateStream().", details: nil))
            return
        }

        result(nil)
        activeTask?.cancel()
        activeTask = Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            do {
                let conversation = try await activeEngine.createConversation()
                let stream = try conversation.sendMessageStreaming(Message(prompt))
                for try await chunk in stream {
                    if Task.isCancelled { break }
                    await MainActor.run {
                        self.eventSink?([
                            "requestId": requestId,
                            "type": "token",
                            "text": chunk.toString
                        ])
                    }
                }
                await MainActor.run {
                    self.eventSink?([
                        "requestId": requestId,
                        "type": "done"
                    ])
                }
            } catch {
                await MainActor.run {
                    self.eventSink?([
                        "requestId": requestId,
                        "type": "error",
                        "code": "STREAM_FAILED",
                        "message": error.localizedDescription
                    ])
                }
            }
        }
        #else
        result(FlutterError(
            code: "LITERT_NOT_LINKED",
            message: "LiteRTLM Swift Package is not linked in Xcode.",
            details: nil
        ))
        #endif
    }

    private func unloadInternal() {
        activeTask?.cancel()
        activeTask = nil
        #if canImport(LiteRTLM)
        engine = nil
        #endif
        loadedModelPath = nil
        activeBackend = nil
    }
}
