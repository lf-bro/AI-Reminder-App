import 'dart:io';

import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import '../../../core/constants/app_constants.dart';

@pragma('vm:entry-point')
void startVoiceForegroundCallback() {
  FlutterForegroundTask.setTaskHandler(_VoiceForegroundTaskHandler());
}

class _VoiceForegroundTaskHandler extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    FlutterForegroundTask.sendDataToMain({
      'event': 'service_started',
      'timestamp': timestamp.toIso8601String(),
    });
  }

  @override
  void onRepeatEvent(DateTime timestamp) {
    // Periodic heartbeat so the main isolate knows the foreground service
    // keep-alive loop is healthy.
    FlutterForegroundTask.sendDataToMain({
      'event': 'heartbeat',
      'timestamp': timestamp.toIso8601String(),
    });
  }

  @override
  Future<void> onDestroy(DateTime timestamp) async {
    FlutterForegroundTask.sendDataToMain({
      'event': 'service_stopped',
      'timestamp': timestamp.toIso8601String(),
    });
  }

  @override
  void onNotificationButtonPressed(String id) {
    FlutterForegroundTask.sendDataToMain({
      'event': 'notification_button',
      'buttonId': id,
    });
  }

  @override
  void onNotificationPressed() {
    FlutterForegroundTask.launchApp();
  }
}

/// Manages the Android Foreground Service (`microphone` type + wake lock)
/// so hands-free wake listening stays active without Doze interruption.
class ForegroundVoiceService {
  ForegroundVoiceService._();

  static final ForegroundVoiceService instance = ForegroundVoiceService._();

  bool _initialized = false;

  Future<void> initialize() async {
    if (_initialized || !Platform.isAndroid) return;

    FlutterForegroundTask.initCommunicationPort();
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: AppConstants.foregroundChannelId,
        channelName: AppConstants.foregroundChannelName,
        channelDescription: AppConstants.foregroundChannelDescription,
        channelImportance: NotificationChannelImportance.LOW,
        priority: NotificationPriority.LOW,
        onlyAlertOnce: true,
        showWhen: false,
      ),
      iosNotificationOptions: const IOSNotificationOptions(
        showNotification: false,
        playSound: false,
      ),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.repeat(15000),
        autoRunOnBoot: false,
        autoRunOnMyPackageReplaced: false,
        allowWakeLock: true,
        allowWifiLock: false,
      ),
    );
    _initialized = true;
  }

  Future<bool> start({required String wakePhrase}) async {
    if (!Platform.isAndroid) return false;
    await initialize();

    final permission =
        await FlutterForegroundTask.checkNotificationPermission();
    if (permission != NotificationPermission.granted) {
      await FlutterForegroundTask.requestNotificationPermission();
    }

    if (await FlutterForegroundTask.isRunningService) {
      await updateStatus(
        title: 'Nova Hands-Free Active',
        text: 'Listening for "$wakePhrase"...',
      );
      return true;
    }

    final result = await FlutterForegroundTask.startService(
      serviceId: 4042,
      notificationTitle: 'Nova Hands-Free Active',
      notificationText: 'Listening for "$wakePhrase"...',
      notificationButtons: const [
        NotificationButton(id: 'pause_listening', text: 'Pause'),
      ],
      callback: startVoiceForegroundCallback,
    );
    return result is ServiceRequestSuccess;
  }

  Future<void> updateStatus({
    required String title,
    required String text,
  }) async {
    if (!Platform.isAndroid) return;
    if (!await FlutterForegroundTask.isRunningService) return;
    await FlutterForegroundTask.updateService(
      notificationTitle: title,
      notificationText: text,
    );
  }

  Future<void> stop() async {
    if (!Platform.isAndroid) return;
    if (await FlutterForegroundTask.isRunningService) {
      await FlutterForegroundTask.stopService();
    }
  }

  Future<bool> isRunning() async {
    if (!Platform.isAndroid) return false;
    return FlutterForegroundTask.isRunningService;
  }

  void addDataCallback(DataCallback callback) {
    if (!Platform.isAndroid) return;
    FlutterForegroundTask.addTaskDataCallback(callback);
  }

  void removeDataCallback(DataCallback callback) {
    if (!Platform.isAndroid) return;
    FlutterForegroundTask.removeTaskDataCallback(callback);
  }
}
