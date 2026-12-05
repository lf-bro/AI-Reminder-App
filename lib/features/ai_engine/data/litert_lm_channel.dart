import 'dart:async';

import 'package:flutter/services.dart';

import '../../../core/constants/app_constants.dart';
import '../../settings/domain/app_settings.dart';

class LiteRtRuntimeStatus {
  const LiteRtRuntimeStatus({
    required this.nativeLibraryLinked,
    required this.isModelLoaded,
    required this.loadedModelPath,
    required this.activeBackend,
    required this.runtimeName,
    this.detail,
  });

  final bool nativeLibraryLinked;
  final bool isModelLoaded;
  final String? loadedModelPath;
  final String? activeBackend;
  final String runtimeName;
  final String? detail;

  factory LiteRtRuntimeStatus.fromMap(Map<dynamic, dynamic> map) {
    return LiteRtRuntimeStatus(
      nativeLibraryLinked: map['nativeLibraryLinked'] as bool? ?? false,
      isModelLoaded: map['isModelLoaded'] as bool? ?? false,
      loadedModelPath: map['loadedModelPath'] as String?,
      activeBackend: map['activeBackend'] as String?,
      runtimeName: map['runtimeName'] as String? ?? 'LiteRT-LM',
      detail: map['detail'] as String?,
    );
  }
}

class DeviceMemoryInfo {
  const DeviceMemoryInfo({
    required this.totalRamMb,
    required this.availableRamMb,
    required this.meetsGemmaMinimum,
    required this.platformSummary,
  });

  final int totalRamMb;
  final int availableRamMb;
  final bool meetsGemmaMinimum;
  final String platformSummary;

  factory DeviceMemoryInfo.fromMap(Map<dynamic, dynamic> map) {
    final totalMb = (map['totalRamMb'] as num?)?.toInt() ?? 0;
    final availMb = (map['availableRamMb'] as num?)?.toInt() ?? 0;
    return DeviceMemoryInfo(
      totalRamMb: totalMb,
      availableRamMb: availMb,
      meetsGemmaMinimum:
          totalMb >= AppConstants.recommendedMinRamMb || totalMb == 0,
      platformSummary: map['platformSummary'] as String? ?? 'Unknown device',
    );
  }
}

/// Platform MethodChannel & EventChannel bridge for Google LiteRT-LM
/// executing quantized Gemma 4 E2B (`.litertlm` / `.task`) locally.
class LiteRtLmChannel {
  LiteRtLmChannel({
    MethodChannel? methodChannel,
    EventChannel? eventChannel,
  })  : _methodChannel =
            methodChannel ?? const MethodChannel(AppConstants.liteRtMethodChannel),
        _eventChannel =
            eventChannel ?? const EventChannel(AppConstants.liteRtEventChannel);

  final MethodChannel _methodChannel;
  final EventChannel _eventChannel;

  Future<LiteRtRuntimeStatus> getRuntimeStatus() async {
    try {
      final result = await _methodChannel.invokeMapMethod<dynamic, dynamic>(
        'getRuntimeStatus',
      );
      if (result == null) {
        return const LiteRtRuntimeStatus(
          nativeLibraryLinked: false,
          isModelLoaded: false,
          loadedModelPath: null,
          activeBackend: null,
          runtimeName: 'LiteRT-LM',
          detail: 'Empty status response from native channel.',
        );
      }
      return LiteRtRuntimeStatus.fromMap(result);
    } on MissingPluginException {
      return const LiteRtRuntimeStatus(
        nativeLibraryLinked: false,
        isModelLoaded: false,
        loadedModelPath: null,
        activeBackend: null,
        runtimeName: 'LiteRT-LM (Unsupported Platform)',
        detail: 'Native LiteRT-LM bridge is available on Android & iOS builds.',
      );
    }
  }

  Future<DeviceMemoryInfo> getDeviceMemoryInfo() async {
    try {
      final result = await _methodChannel.invokeMapMethod<dynamic, dynamic>(
        'getDeviceMemoryInfo',
      );
      if (result == null) {
        return const DeviceMemoryInfo(
          totalRamMb: 0,
          availableRamMb: 0,
          meetsGemmaMinimum: true,
          platformSummary: 'Unavailable',
        );
      }
      return DeviceMemoryInfo.fromMap(result);
    } on MissingPluginException {
      return const DeviceMemoryInfo(
        totalRamMb: 0,
        availableRamMb: 0,
        meetsGemmaMinimum: true,
        platformSummary: 'Desktop / Test Host',
      );
    }
  }

  Future<LiteRtRuntimeStatus> initializeModel({
    required String modelPath,
    required LiteRtBackend backend,
    int maxTokens = 1024,
    double temperature = 0.1,
    int topK = 20,
  }) async {
    final result = await _methodChannel.invokeMapMethod<dynamic, dynamic>(
      'initializeModel',
      {
        'modelPath': modelPath,
        'backend': backend.wireValue,
        'maxTokens': maxTokens,
        'temperature': temperature,
        'topK': topK,
      },
    );
    return LiteRtRuntimeStatus.fromMap(result ?? const {});
  }

  Future<String> generate({
    required String prompt,
    required String requestId,
  }) async {
    final output = await _methodChannel.invokeMethod<String>(
      'generate',
      {
        'prompt': prompt,
        'requestId': requestId,
      },
    );
    return output ?? '';
  }

  Stream<String> generateStream({
    required String prompt,
    required String requestId,
  }) {
    final controller = StreamController<String>();
    late StreamSubscription<dynamic> sub;

    sub = _eventChannel.receiveBroadcastStream().listen(
      (event) {
        if (event is Map) {
          final eventReqId = event['requestId'] as String?;
          if (eventReqId != null && eventReqId != requestId) return;

          final type = event['type'] as String? ?? 'token';
          if (type == 'token') {
            final token = event['text'] as String? ?? '';
            if (token.isNotEmpty) controller.add(token);
          } else if (type == 'done') {
            controller.close();
            sub.cancel();
          } else if (type == 'error') {
            controller.addError(
              PlatformException(
                code: event['code'] as String? ?? 'LITERT_STREAM_ERROR',
                message: event['message'] as String? ?? 'Unknown stream error',
              ),
            );
            controller.close();
            sub.cancel();
          }
        }
      },
      onError: (Object err, StackTrace st) {
        controller.addError(err, st);
        controller.close();
      },
    );

    _methodChannel.invokeMethod<void>('generateStream', {
      'prompt': prompt,
      'requestId': requestId,
    }).catchError((Object err, StackTrace st) {
      if (!controller.isClosed) {
        controller.addError(err, st);
        controller.close();
      }
      sub.cancel();
    });

    controller.onCancel = () {
      sub.cancel();
    };
    return controller.stream;
  }

  Future<void> unloadModel() async {
    try {
      await _methodChannel.invokeMethod<void>('unloadModel');
    } on MissingPluginException {
      // Ignore on unsupported host platforms
    }
  }
}
