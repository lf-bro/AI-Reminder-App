package com.aireminder.ai_reminder_app

import android.app.ActivityManager
import android.content.Context
import android.os.Build
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.lang.reflect.Method
import java.util.concurrent.atomic.AtomicReference
import kotlin.coroutines.Continuation
import kotlin.coroutines.CoroutineContext
import kotlin.coroutines.intrinsics.COROUTINE_SUSPENDED
import kotlin.coroutines.intrinsics.suspendCoroutineUninterceptedOrReturn
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

/**
 * Native Android MethodChannel & EventChannel bridge for Google AI Edge LiteRT-LM
 * running quantized Gemma 4 E2B (.litertlm / .task) models locally.
 *
 * Channel names:
 *  - MethodChannel: com.aireminder.ai_reminder_app/litert_lm
 *  - EventChannel:  com.aireminder.ai_reminder_app/litert_lm_stream
 *
 * To enable native inference, uncomment in android/app/build.gradle.kts:
 *   implementation("com.google.ai.edge.litertlm:litertlm-android:latest.release")
 */
class LiteRtLmPlugin(private val context: Context) :
    MethodChannel.MethodCallHandler,
    EventChannel.StreamHandler {

    companion object {
        const val METHOD_CHANNEL = "com.aireminder.ai_reminder_app/litert_lm"
        const val EVENT_CHANNEL = "com.aireminder.ai_reminder_app/litert_lm_stream"
        private const val ENGINE_CLASS = "com.google.ai.edge.litertlm.Engine"
        private const val ENGINE_CONFIG_CLASS = "com.google.ai.edge.litertlm.EngineConfig"
        private const val BACKEND_CLASS = "com.google.ai.edge.litertlm.Backend"
        private const val MESSAGE_CLASS = "com.google.ai.edge.litertlm.Message"
    }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val eventSinkRef = AtomicReference<EventChannel.EventSink?>(null)

    private var engineInstance: Any? = null
    private var loadedModelPath: String? = null
    private var activeBackend: String? = null
    private var activeStreamJob: Job? = null

    fun registerWith(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, METHOD_CHANNEL)
            .setMethodCallHandler(this)
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, EVENT_CHANNEL)
            .setStreamHandler(this)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSinkRef.set(events)
    }

    override fun onCancel(arguments: Any?) {
        activeStreamJob?.cancel()
        eventSinkRef.set(null)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getRuntimeStatus" -> result.success(buildRuntimeStatus())
            "getDeviceMemoryInfo" -> result.success(buildDeviceMemoryInfo())
            "initializeModel" -> handleInitializeModel(call, result)
            "generate" -> handleGenerate(call, result)
            "generateStream" -> handleGenerateStream(call, result)
            "unloadModel" -> {
                unloadInternal()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun isLiteRtLinked(): Boolean {
        return try {
            Class.forName(ENGINE_CLASS)
            true
        } catch (_: ClassNotFoundException) {
            false
        }
    }

    private fun buildRuntimeStatus(): Map<String, Any?> {
        val linked = isLiteRtLinked()
        val detail = if (linked) {
            if (engineInstance != null) {
                "Gemma 4 E2B runtime ready ($activeBackend)."
            } else {
                "LiteRT-LM AAR linked. Ready to load a .litertlm model."
            }
        } else {
            "LiteRT-LM AAR not linked yet. Uncomment com.google.ai.edge.litertlm:litertlm-android in android/app/build.gradle.kts."
        }
        return mapOf(
            "nativeLibraryLinked" to linked,
            "isModelLoaded" to (engineInstance != null),
            "loadedModelPath" to loadedModelPath,
            "activeBackend" to activeBackend,
            "runtimeName" to "LiteRT-LM Android",
            "detail" to detail
        )
    }

    private fun buildDeviceMemoryInfo(): Map<String, Any?> {
        val am = context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        val memInfo = ActivityManager.MemoryInfo()
        am.getMemoryInfo(memInfo)

        val totalMb = (memInfo.totalMem / (1024L * 1024L)).toInt()
        val availMb = (memInfo.availMem / (1024L * 1024L)).toInt()
        val abi = Build.SUPPORTED_ABIS.firstOrNull() ?: "unknown"
        return mapOf(
            "totalRamMb" to totalMb,
            "availableRamMb" to availMb,
            "platformSummary" to "${Build.MANUFACTURER} ${Build.MODEL} (Android ${Build.VERSION.RELEASE}, $abi)"
        )
    }

    private fun handleInitializeModel(call: MethodCall, result: MethodChannel.Result) {
        val modelPath = call.argument<String>("modelPath")
        val backendName = call.argument<String>("backend") ?: "GPU"

        if (modelPath.isNullOrBlank()) {
            result.error("INVALID_ARGS", "modelPath is required", null)
            return
        }

        val modelFile = File(modelPath)
        if (!modelFile.exists() || modelFile.length() == 0L) {
            result.error("MODEL_NOT_FOUND", "Model file not found at $modelPath", null)
            return
        }

        if (!isLiteRtLinked()) {
            result.error(
                "LITERT_NOT_LINKED",
                "LiteRT-LM AAR is not linked. Add com.google.ai.edge.litertlm:litertlm-android in android/app/build.gradle.kts.",
                null
            )
            return
        }

        scope.launch {
            try {
                unloadInternal()

                val engineClass = Class.forName(ENGINE_CLASS)
                val configClass = Class.forName(ENGINE_CONFIG_CLASS)
                val backendClass = Class.forName(BACKEND_CLASS)

                val backendEnum = resolveBackendEnum(backendClass, backendName)
                val configInstance = constructEngineConfig(
                    configClass = configClass,
                    modelPath = modelFile.absolutePath,
                    backendEnum = backendEnum
                )

                val engineCtor = engineClass.constructors.firstOrNull {
                    it.parameterTypes.size == 1 && it.parameterTypes[0].isAssignableFrom(configClass)
                } ?: throw IllegalStateException("Compatible Engine(EngineConfig) constructor not found")

                val engine = engineCtor.newInstance(configInstance)
                invokeInitialize(engineClass, engine)

                engineInstance = engine
                loadedModelPath = modelFile.absolutePath
                activeBackend = backendName

                withContext(Dispatchers.Main) {
                    result.success(buildRuntimeStatus())
                }
            } catch (t: Throwable) {
                withContext(Dispatchers.Main) {
                    result.error(
                        "INIT_FAILED",
                        "Failed to initialize LiteRT-LM model: ${t.message ?: t.javaClass.simpleName}",
                        null
                    )
                }
            }
        }
    }

    private fun handleGenerate(call: MethodCall, result: MethodChannel.Result) {
        val prompt = call.argument<String>("prompt")
        if (prompt.isNullOrBlank()) {
            result.error("INVALID_ARGS", "prompt is required", null)
            return
        }

        val engine = engineInstance
        if (engine == null) {
            result.error("MODEL_NOT_LOADED", "Initialize Gemma 4 E2B before calling generate().", null)
            return
        }

        scope.launch {
            try {
                val responseText = runSingleTurnInference(engine, prompt)
                withContext(Dispatchers.Main) {
                    result.success(responseText)
                }
            } catch (t: Throwable) {
                withContext(Dispatchers.Main) {
                    result.error(
                        "INFERENCE_FAILED",
                        "LiteRT-LM inference failed: ${t.message ?: t.javaClass.simpleName}",
                        null
                    )
                }
            }
        }
    }

    private fun handleGenerateStream(call: MethodCall, result: MethodChannel.Result) {
        val prompt = call.argument<String>("prompt")
        val requestId = call.argument<String>("requestId") ?: ""
        if (prompt.isNullOrBlank()) {
            result.error("INVALID_ARGS", "prompt is required", null)
            return
        }

        val engine = engineInstance
        if (engine == null) {
            result.error("MODEL_NOT_LOADED", "Initialize Gemma 4 E2B before calling generateStream().", null)
            return
        }

        result.success(null)
        activeStreamJob?.cancel()
        activeStreamJob = scope.launch {
            try {
                val fullText = runSingleTurnInference(engine, prompt)
                emitStreamEvent(
                    mapOf(
                        "requestId" to requestId,
                        "type" to "token",
                        "text" to fullText
                    )
                )
                emitStreamEvent(
                    mapOf(
                        "requestId" to requestId,
                        "type" to "done"
                    )
                )
            } catch (t: Throwable) {
                emitStreamEvent(
                    mapOf(
                        "requestId" to requestId,
                        "type" to "error",
                        "code" to "STREAM_FAILED",
                        "message" to (t.message ?: "Streaming inference error")
                    )
                )
            }
        }
    }

    private suspend fun emitStreamEvent(payload: Map<String, Any?>) {
        withContext(Dispatchers.Main) {
            eventSinkRef.get()?.success(payload)
        }
    }

    private fun resolveBackendEnum(backendClass: Class<*>, name: String): Any {
        val constants = backendClass.enumConstants ?: emptyArray()
        return constants.firstOrNull {
            it.toString().equals(name, ignoreCase = true)
        } ?: constants.firstOrNull {
            it.toString().equals("CPU", ignoreCase = true)
        } ?: throw IllegalStateException("No Backend enum constants found")
    }

    private fun constructEngineConfig(
        configClass: Class<*>,
        modelPath: String,
        backendEnum: Any
    ): Any {
        // Prefer Kotlin default constructor or (String, Backend, ...) constructor
        val ctors = configClass.constructors.sortedBy { it.parameterCount }
        for (ctor in ctors) {
            val params = ctor.parameterTypes
            if (params.size >= 2 &&
                params[0] == String::class.java &&
                params[1].isAssignableFrom(backendEnum.javaClass)
            ) {
                val args = arrayOfNulls<Any?>(params.size)
                args[0] = modelPath
                args[1] = backendEnum
                return ctor.newInstance(*args)
            }
        }
        throw IllegalStateException("Compatible EngineConfig constructor not found")
    }

    private suspend fun invokeInitialize(engineClass: Class<*>, engine: Any) {
        val initMethod = engineClass.methods.firstOrNull { it.name == "initialize" }
            ?: throw IllegalStateException("Engine.initialize() not found")

        if (initMethod.parameterCount == 0) {
            initMethod.invoke(engine)
        } else {
            invokeSuspendMethod(initMethod, engine)
        }
    }

    private suspend fun runSingleTurnInference(engine: Any, prompt: String): String {
        val engineClass = engine.javaClass
        val createConvMethod = engineClass.methods.firstOrNull {
            it.name == "createConversation" && it.parameterCount <= 1
        } ?: throw IllegalStateException("Engine.createConversation() not found")

        val conversation = if (createConvMethod.parameterCount == 0) {
            createConvMethod.invoke(engine)
        } else {
            invokeSuspendMethod(createConvMethod, engine)
        } ?: throw IllegalStateException("createConversation() returned null")

        try {
            val convClass = conversation.javaClass
            val sendSync = convClass.methods.firstOrNull {
                it.name == "sendMessage" && it.parameterCount in 1..2
            }
            if (sendSync != null) {
                val arg = buildMessageOrStringArg(sendSync.parameterTypes[0], prompt)
                val response = if (sendSync.parameterTypes.last() == Continuation::class.java) {
                    invokeSuspendMethod(sendSync, conversation, arg)
                } else {
                    sendSync.invoke(conversation, arg)
                }
                return response?.toString() ?: ""
            }

            // Fallback: collect sendMessageAsync(prompt/Message) Flow if sendMessage is absent
            val sendAsync = convClass.methods.firstOrNull {
                it.name == "sendMessageAsync" && it.parameterCount == 1
            } ?: throw IllegalStateException("No sendMessage/sendMessageAsync found on Conversation")

            val arg = buildMessageOrStringArg(sendAsync.parameterTypes[0], prompt)
            val flow = sendAsync.invoke(conversation, arg)
            val builder = StringBuilder()
            if (flow is kotlinx.coroutines.flow.Flow<*>) {
                flow.collect { chunk ->
                    if (chunk != null) builder.append(chunk.toString())
                }
            }
            return builder.toString()
        } finally {
            (conversation as? AutoCloseable)?.close()
        }
    }

    private fun buildMessageOrStringArg(expectedType: Class<*>, prompt: String): Any {
        if (expectedType == String::class.java) return prompt
        return try {
            val msgClass = Class.forName(MESSAGE_CLASS)
            val companion = msgClass.getDeclaredField("Companion").get(null)
            val ofMethod = companion?.javaClass?.methods?.firstOrNull {
                it.name == "of" && it.parameterCount == 1 && it.parameterTypes[0] == String::class.java
            }
            ofMethod?.invoke(companion, prompt)
                ?: msgClass.getConstructor(String::class.java).newInstance(prompt)
        } catch (_: Throwable) {
            prompt
        }
    }

    private suspend fun invokeSuspendMethod(
        method: Method,
        target: Any,
        vararg leadingArgs: Any?
    ): Any? {
        return suspendCoroutineUninterceptedOrReturn { rawCont ->
            val wrappedCont = object : Continuation<Any?> {
                override val context: CoroutineContext = rawCont.context
                override fun resumeWith(result: Result<Any?>) {
                    result.fold(
                        onSuccess = { rawCont.resume(it) },
                        onFailure = { rawCont.resumeWithException(it) }
                    )
                }
            }
            val args = Array<Any?>(leadingArgs.size + 1) { idx ->
                if (idx < leadingArgs.size) leadingArgs[idx] else wrappedCont
            }
            try {
                val res = method.invoke(target, *args)
                if (res === COROUTINE_SUSPENDED) COROUTINE_SUSPENDED else res
            } catch (t: Throwable) {
                throw t.cause ?: t
            }
        }
    }

    private fun unloadInternal() {
        activeStreamJob?.cancel()
        activeStreamJob = null
        try {
            (engineInstance as? AutoCloseable)?.close()
        } catch (_: Throwable) {
        }
        engineInstance = null
        loadedModelPath = null
        activeBackend = null
    }

    fun dispose() {
        unloadInternal()
        scope.cancel()
    }
}
