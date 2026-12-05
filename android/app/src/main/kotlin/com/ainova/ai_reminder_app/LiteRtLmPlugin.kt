package com.ainova.ai_reminder_app

import android.app.ActivityManager
import android.content.Context
import android.os.Environment
import android.os.StatFs
import com.google.ai.edge.litertlm.Backend
import com.google.ai.edge.litertlm.Contents
import com.google.ai.edge.litertlm.ConversationConfig
import com.google.ai.edge.litertlm.Engine
import com.google.ai.edge.litertlm.EngineConfig
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.io.File

/**
 * Native Android MethodChannel bridge for running Gemma 4 E2B (.litertlm)
 * locally via Google AI Edge LiteRT-LM.
 */
class LiteRtLmPlugin(
    private val context: Context,
    messenger: BinaryMessenger
) : MethodChannel.MethodCallHandler {

    companion object {
        const val CHANNEL_NAME = "com.ainova.ai_reminder_app/litert_lm"
        private const val MIN_RECOMMENDED_RAM_MB = 4096L
    }

    private val channel = MethodChannel(messenger, CHANNEL_NAME).apply {
        setMethodCallHandler(this@LiteRtLmPlugin)
    }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val engineMutex = Mutex()

    private var engine: Engine? = null
    private var loadedModelPath: String? = null
    private var activeBackendName: String = "gpu"

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "initializeModel" -> handleInitializeModel(call, result)
            "generateIntentJson" -> handleGenerateIntentJson(call, result)
            "unloadModel" -> handleUnloadModel(result)
            "isModelLoaded" -> {
                result.success(
                    mapOf(
                        "loaded" to (engine != null),
                        "modelPath" to loadedModelPath,
                        "backend" to activeBackendName
                    )
                )
            }
            "getDeviceCapabilities" -> result.success(queryDeviceCapabilities())
            else -> result.notImplemented()
        }
    }

    private fun handleInitializeModel(call: MethodCall, result: MethodChannel.Result) {
        val modelPath = call.argument<String>("modelPath")
        val backendPref = call.argument<String>("backend") ?: "gpu"

        if (modelPath.isNullOrBlank()) {
            result.error("INVALID_ARGS", "modelPath is required.", null)
            return
        }

        val modelFile = File(modelPath)
        if (!modelFile.exists() || !modelFile.isFile || modelFile.length() == 0L) {
            result.error(
                "MODEL_NOT_FOUND",
                "Gemma 4 E2B model file does not exist or is empty at: $modelPath",
                null
            )
            return
        }

        scope.launch {
            try {
                engineMutex.withLock {
                    if (engine != null && loadedModelPath == modelPath && activeBackendName == backendPref) {
                        return@withLock
                    }

                    closeEngineLocked()

                    val cacheDir = File(context.cacheDir, "litert_lm_cache").apply {
                        if (!exists()) mkdirs()
                    }

                    val selectedBackend = resolveBackend(backendPref)
                    val config = EngineConfig(
                        modelPath = modelFile.absolutePath,
                        backend = selectedBackend,
                        cacheDir = cacheDir.absolutePath
                    )

                    val newEngine = try {
                        Engine(config).also { it.initialize() }
                    } catch (gpuError: Throwable) {
                        // Fall back gracefully to CPU if GPU delegation fails on this device
                        if (backendPref.equals("gpu", ignoreCase = true)) {
                            activeBackendName = "cpu"
                            val cpuConfig = EngineConfig(
                                modelPath = modelFile.absolutePath,
                                backend = Backend.CPU(),
                                cacheDir = cacheDir.absolutePath
                            )
                            Engine(cpuConfig).also { it.initialize() }
                        } else {
                            throw gpuError
                        }
                    }

                    engine = newEngine
                    loadedModelPath = modelFile.absolutePath
                    if (activeBackendName != "cpu") {
                        activeBackendName = backendPref.lowercase()
                    }
                }

                withContext(Dispatchers.Main) {
                    result.success(
                        mapOf(
                            "loaded" to true,
                            "modelPath" to loadedModelPath,
                            "backend" to activeBackendName
                        )
                    )
                }
            } catch (e: Throwable) {
                withContext(Dispatchers.Main) {
                    result.error(
                        "INIT_FAILED",
                        "Failed to initialize LiteRT-LM Gemma 4 E2B engine: ${e.localizedMessage ?: e.javaClass.simpleName}",
                        null
                    )
                }
            }
        }
    }

    private fun handleGenerateIntentJson(call: MethodCall, result: MethodChannel.Result) {
        val prompt = call.argument<String>("prompt")
        val systemInstruction = call.argument<String>("systemInstruction")

        if (prompt.isNullOrBlank()) {
            result.error("INVALID_ARGS", "prompt must not be empty.", null)
            return
        }

        scope.launch {
            try {
                val outputText = engineMutex.withLock {
                    val activeEngine = engine
                        ?: throw IllegalStateException("LiteRT-LM engine is not loaded. Load Gemma 4 E2B in Settings first.")

                    val conversationConfig = if (!systemInstruction.isNullOrBlank()) {
                        ConversationConfig(
                            systemInstruction = Contents.of(systemInstruction)
                        )
                    } else {
                        ConversationConfig()
                    }

                    val buffer = StringBuilder()
                    activeEngine.createConversation(conversationConfig).use { conversation ->
                        conversation.sendMessageAsync(prompt).collect { chunk ->
                            buffer.append(chunk.toString())
                        }
                    }
                    buffer.toString().trim()
                }

                withContext(Dispatchers.Main) {
                    result.success(outputText)
                }
            } catch (e: IllegalStateException) {
                withContext(Dispatchers.Main) {
                    result.error("MODEL_NOT_LOADED", e.message, null)
                }
            } catch (e: Throwable) {
                withContext(Dispatchers.Main) {
                    result.error(
                        "INFERENCE_FAILED",
                        "LiteRT-LM inference failed: ${e.localizedMessage ?: e.javaClass.simpleName}",
                        null
                    )
                }
            }
        }
    }

    private fun handleUnloadModel(result: MethodChannel.Result) {
        scope.launch {
            engineMutex.withLock {
                closeEngineLocked()
            }
            withContext(Dispatchers.Main) {
                result.success(true)
            }
        }
    }

    private fun resolveBackend(backendPref: String): Backend {
        return when (backendPref.lowercase()) {
            "cpu" -> {
                activeBackendName = "cpu"
                Backend.CPU()
            }
            "npu" -> {
                activeBackendName = "gpu"
                Backend.GPU()
            }
            else -> {
                activeBackendName = "gpu"
                Backend.GPU()
            }
        }
    }

    private fun queryDeviceCapabilities(): Map<String, Any> {
        val activityManager = context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        val memInfo = ActivityManager.MemoryInfo()
        activityManager.getMemoryInfo(memInfo)

        val totalRamMb = memInfo.totalMem / (1024L * 1024L)
        val availRamMb = memInfo.availMem / (1024L * 1024L)

        val statFs = StatFs(context.filesDir.absolutePath ?: Environment.getDataDirectory().absolutePath)
        val freeStorageMb = (statFs.availableBlocksLong * statFs.blockSizeLong) / (1024L * 1024L)

        return mapOf(
            "platform" to "android",
            "totalRamMb" to totalRamMb,
            "availableRamMb" to availRamMb,
            "freeStorageMb" to freeStorageMb,
            "meetsGemma4E2bRamRequirement" to (totalRamMb >= MIN_RECOMMENDED_RAM_MB),
            "runtimeAvailable" to true
        )
    }

    private fun closeEngineLocked() {
        try {
            engine?.close()
        } catch (_: Throwable) {
            // Ignore cleanup errors during engine teardown
        } finally {
            engine = null
            loadedModelPath = null
        }
    }

    fun dispose() {
        closeEngineLocked()
        channel.setMethodCallHandler(null)
        scope.cancel()
    }
}
