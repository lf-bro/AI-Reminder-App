import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../../features/reminders/domain/ai_intent_result.dart';
import '../../features/reminders/domain/reminder_item.dart';
import '../constants/app_constants.dart';

/// Schedules exact local reminder notifications across Android & iOS.
/// On Web, scheduling is handled via in-app due timers and voice narration.
class NotificationService {
  NotificationService._();

  static final NotificationService instance = NotificationService._();

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  final StreamController<String> _notificationTapController =
      StreamController<String>.broadcast();

  Stream<String> get onNotificationTap => _notificationTapController.stream;

  bool _initialized = false;
  String _localTimeZoneName = 'UTC';

  String get localTimeZoneName => _localTimeZoneName;

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  bool get _isIOS => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  Future<void> initialize() async {
    if (_initialized) return;

    tz_data.initializeTimeZones();
    if (kIsWeb) {
      _localTimeZoneName = DateTime.now().timeZoneName;
      _initialized = true;
      return;
    }

    try {
      final tzName = (await FlutterTimezone.getLocalTimezone()).identifier;
      tz.setLocalLocation(tz.getLocation(tzName));
      _localTimeZoneName = tzName;
    } catch (e) {
      debugPrint('Timezone lookup fallback to UTC: $e');
      tz.setLocalLocation(tz.UTC);
      _localTimeZoneName = 'UTC';
    }

    const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
    const darwinInit = DarwinInitializationSettings(
      requestAlertPermission: true,
      requestBadgePermission: true,
      requestSoundPermission: true,
    );

    const initSettings = InitializationSettings(
      android: androidInit,
      iOS: darwinInit,
    );

    await _plugin.initialize(
      settings: initSettings,
      onDidReceiveNotificationResponse: (response) {
        final payload = response.payload;
        if (payload != null && payload.isNotEmpty) {
          _notificationTapController.add(payload);
        }
      },
    );

    if (_isAndroid) {
      final androidImpl = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      await androidImpl?.createNotificationChannel(
        const AndroidNotificationChannel(
          AppConstants.reminderChannelId,
          AppConstants.reminderChannelName,
          description: AppConstants.reminderChannelDescription,
          importance: Importance.max,
          playSound: true,
          enableVibration: true,
        ),
      );
    }

    _initialized = true;
  }

  /// Requests notification and exact alarm permissions on Android 13+/iOS.
  Future<bool> requestPermissions() async {
    await initialize();
    if (kIsWeb) return true;

    if (_isAndroid) {
      final androidImpl = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      final notifGranted =
          await androidImpl?.requestNotificationsPermission() ?? true;
      await _requestExactAlarmsPermission(androidImpl);
      return notifGranted;
    }
    if (_isIOS) {
      final iosImpl = _plugin
          .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin
          >();
      return await iosImpl?.requestPermissions(
            alert: true,
            badge: true,
            sound: true,
          ) ??
          false;
    }
    return true;
  }

  /// Schedules or updates a local notification for [item].
  Future<void> scheduleReminder(ReminderItem item) async {
    await initialize();
    if (kIsWeb) return;

    final targetTime = item.reminderAt;
    if (targetTime == null || item.isCompleted) {
      await cancelReminder(item.notificationId);
      return;
    }

    final now = DateTime.now();
    var scheduledDateTime = targetTime;

    if (!scheduledDateTime.isAfter(now)) {
      if (item.recurrence == RecurrenceRule.none) {
        await cancelReminder(item.notificationId);
        return;
      }
      scheduledDateTime = _nextOccurrenceAfterNow(
        scheduledDateTime,
        item.recurrence,
        now,
      );
    }

    if (_isAndroid) {
      final androidImpl = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      await _requestExactAlarmsPermission(androidImpl);
    }

    final tzScheduled = tz.TZDateTime.from(scheduledDateTime, tz.local);

    final androidDetails = AndroidNotificationDetails(
      AppConstants.reminderChannelId,
      AppConstants.reminderChannelName,
      channelDescription: AppConstants.reminderChannelDescription,
      importance: Importance.max,
      priority: item.priority == ReminderPriority.high
          ? Priority.max
          : Priority.high,
      category: AndroidNotificationCategory.reminder,
      visibility: NotificationVisibility.public,
      styleInformation: BigTextStyleInformation(item.noteBody),
    );

    const iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
      interruptionLevel: InterruptionLevel.timeSensitive,
    );

    final details = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
    );

    final matchComponents = switch (item.recurrence) {
      RecurrenceRule.none => null,
      RecurrenceRule.daily => DateTimeComponents.time,
      RecurrenceRule.weekly => DateTimeComponents.dayOfWeekAndTime,
      RecurrenceRule.monthly => DateTimeComponents.dayOfMonthAndTime,
    };

    try {
      await _plugin.zonedSchedule(
        id: item.notificationId,
        title: item.title,
        body: item.noteBody,
        scheduledDate: tzScheduled,
        notificationDetails: details,
        androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
        matchDateTimeComponents: matchComponents,
        payload: item.id,
      );
    } catch (e) {
      debugPrint('Exact alarm fallback to inexactAllowWhileIdle: $e');
      await _plugin.zonedSchedule(
        id: item.notificationId,
        title: item.title,
        body: item.noteBody,
        scheduledDate: tzScheduled,
        notificationDetails: details,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        matchDateTimeComponents: matchComponents,
        payload: item.id,
      );
    }
  }

  Future<void> cancelReminder(int notificationId) async {
    await initialize();
    if (kIsWeb) return;
    await _plugin.cancel(id: notificationId);
  }

  Future<void> _requestExactAlarmsPermission(
    AndroidFlutterLocalNotificationsPlugin? androidImpl,
  ) async {
    final canScheduleExact = await androidImpl?.canScheduleExactNotifications();
    if (canScheduleExact == false) {
      await androidImpl?.requestExactAlarmsPermission();
    }
  }

  DateTime _nextOccurrenceAfterNow(
    DateTime base,
    RecurrenceRule recurrence,
    DateTime now,
  ) {
    var candidate = base;
    var guard = 0;
    while (!candidate.isAfter(now) && guard < 400) {
      guard++;
      candidate = switch (recurrence) {
        RecurrenceRule.daily => candidate.add(const Duration(days: 1)),
        RecurrenceRule.weekly => candidate.add(const Duration(days: 7)),
        RecurrenceRule.monthly => DateTime(
          candidate.year,
          candidate.month + 1,
          candidate.day,
          candidate.hour,
          candidate.minute,
          candidate.second,
        ),
        RecurrenceRule.none => candidate,
      };
    }
    return candidate;
  }
}
