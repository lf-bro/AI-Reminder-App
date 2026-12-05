import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:material_ui/material_ui.dart';

import 'core/constants/app_constants.dart';
import 'core/theme/app_theme.dart';
import 'features/reminders/presentation/screens/home_screen.dart';

class NovaAiReminderApp extends StatelessWidget {
  const NovaAiReminderApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: AppConstants.appName,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.darkTheme,
      home: kIsWeb
          ? const HomeScreen()
          : const WithForegroundTask(child: HomeScreen()),
    );
  }
}
