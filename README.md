# Nova AI Reminder

A hands-free, voice-activated **AI Reminder & Notes** app built with Flutter, featuring zero-touch **Speech-to-Action**, **Hybrid AI Intent Parsing** (Cloud **Gemini API** + On-Device **Gemma 4 E2B** via **LiteRT-LM**), exact local alarm notifications, and automatic **due-reminder voice narration**.

---

## Key Features

- **Zero-Touch Hands-Free Pipeline:** Continuously listens for a customizable wake phrase (default: `"hey nova"` or `"hey reminder"`), plays a synthesized harmonic chime, captures your spoken command, parses intent, saves the note/reminder, schedules an alert, speaks a confirmation, and returns to passive listening.
- **Hybrid AI Engine (`AIIntentEngine`):**
  - **Cloud Mode (Gemini API):** Uses `google_generative_ai` (default `gemini-3.5-flash-lite`, configurable in Settings) with enforced JSON Schema **Structured Outputs** and API keys stored via `flutter_secure_storage`.
  - **On-Device Mode (Gemma 4 E2B via LiteRT-LM):** Offline MethodChannel/EventChannel bridge (`LiteRtLmChannel`) backed by native Android Kotlin (`LiteRtLmPlugin.kt`) and iOS Swift (`LiteRtLmPlugin.swift`) hooks, strict `<start_of_turn>user ... <end_of_turn><start_of_turn>model` prompt templating, and an in-app `.litertlm` / `.task` model manager.
- **Due-Reminder Voice Narration:** Exact timers and a periodic watchdog monitor upcoming reminders—when a scheduled time arrives, Nova chimes, displays an alert banner, narrates the reminder aloud via TTS, and advances recurring reminders (`DAILY`, `WEEKLY`, `MONTHLY`).
- **Cross-Platform Persistence & Notifications:**
  - **Android & iOS:** SQLite (`sqflite`) + exact zoned notifications (`flutter_local_notifications` + `timezone` + `flutter_timezone`) + Android Foreground Service (`flutter_foreground_task`) with `WAKE_LOCK`.
  - **Web (Edge / Chrome):** `SharedPreferences` JSON persistence fallback, Web Speech STT/TTS support, and user-gesture-aware mic initialization.
- **Midnight Obsidian UI:** Dark-first glassmorphic design (`material_ui` + `google_fonts`), audio-reactive `VoiceOrb` custom painter, `LiveTranscriptPill`, swipe-to-complete / swipe-to-delete `ReminderCard`s grouped by **Today**, **Upcoming**, **Notes**, and **Completed**, plus an AI Engine & Voice Hub in Settings.

---

## Tech Stack

| Layer | Technology / Package |
|---|---|
| Framework | Flutter (`sdk: ^3.10.0`, tested on Flutter `3.50.2` / Dart `3.14.2`) |
| State Management | `flutter_riverpod` (`^2.6.1`) |
| Cloud AI | `google_generative_ai` (`^0.4.6`) |
| On-Device AI | Native Kotlin/Swift bridge for Google AI Edge **LiteRT-LM** (`.litertlm` / `.task`) |
| Local Storage | `sqflite` (mobile), `shared_preferences` (settings & Web storage), `flutter_secure_storage` (API key) |
| Notifications | `flutter_local_notifications`, `timezone`, `flutter_timezone` |
| Speech & Audio | `speech_to_text`, `flutter_tts`, `audioplayers`, `flutter_foreground_task`, `permission_handler` |
| UI & Utilities | `material_ui`, `google_fonts`, `file_picker`, `http`, `intl`, `uuid` |

---

## Project Structure

```text
lib/
├── main.dart                                      # App bootstrap (notifications + foreground service init)
├── app.dart                                       # Root MaterialApp & WithForegroundTask wrapper
├── core/
│   ├── audio/chime_player.dart                    # In-memory synthesized WAV dual-tone wake chime
│   ├── constants/app_constants.dart               # Channel names, default wake phrase & Gemini model
│   ├── notifications/notification_service.dart    # Exact/recurring zoned local notifications
│   ├── storage/
│   │   ├── app_database.dart                      # SQLite schema & singleton helper
│   │   └── secure_storage_service.dart            # Encrypted API key storage (+ Web fallback)
│   ├── theme/app_theme.dart                       # Midnight Obsidian & Electric Cyan/Violet theme
│   └── utils/
│       ├── date_parser.dart                       # ISO-8601 to local DateTime resolver
│       └── json_extractor.dart                    # Safe JSON extraction from LLM completions
└── features/
    ├── ai_engine/
    │   ├── domain/ai_intent_engine.dart           # Abstract interface & shared prompt builder
    │   ├── data/
    │   │   ├── gemini_intent_engine.dart          # Cloud Gemini Structured Outputs engine
    │   │   ├── gemma_litert_intent_engine.dart    # On-device Gemma 4 E2B engine
    │   │   ├── gemma_model_manager.dart           # .litertlm file import, download & inspection
    │   │   └── litert_lm_channel.dart             # MethodChannel / EventChannel wrapper
    │   └── presentation/ai_engine_provider.dart
    ├── reminders/
    │   ├── domain/
    │   │   ├── ai_intent_result.dart              # Strict AI JSON response model
    │   │   └── reminder_item.dart                 # Reminder/note entity & SQLite mapping
    │   ├── data/reminder_repository.dart          # SQLite + Web persistence & smart tagging
    │   └── presentation/
    │       ├── reminders_provider.dart
    │       ├── screens/home_screen.dart           # Command center, orb, feed & quick type sheet
    │       └── widgets/
    │           ├── voice_orb.dart                 # Audio-reactive CustomPainter orb
    │           ├── live_transcript_pill.dart      # Live STT & AI intent badge pill
    │           └── reminder_card.dart             # Swipeable reminder/note card with TTS replay
    ├── settings/
    │   ├── domain/app_settings.dart
    │   ├── data/settings_repository.dart
    │   └── presentation/
    │       ├── settings_provider.dart
    │       └── screens/settings_screen.dart       # AI Engine Hub, Gemma Manager & Voice controls
    └── wake_word/
        ├── data/
        │   ├── foreground_voice_service.dart      # Android Foreground Service handler
        │   └── wake_word_detector.dart            # Wake-phrase + phonetic alias matcher
        └── presentation/
            ├── voice_pipeline_state.dart          # FSM states (idle -> passive -> wake -> active -> thinking -> speaking)
            └── voice_pipeline_controller.dart     # Voice FSM + due-reminder narration scheduler

android/app/src/main/kotlin/com/aireminder/ai_reminder_app/
├── MainActivity.kt                                # Registers LiteRtLmPlugin
└── LiteRtLmPlugin.kt                              # Android LiteRT-LM MethodChannel & EventChannel

ios/Runner/
├── AppDelegate.swift                              # Registers LiteRtLmPlugin
└── LiteRtLmPlugin.swift                           # iOS LiteRTLM (Metal GPU / CPU) MethodChannel bridge

test/
└── widget_test.dart                               # Unit & widget tests (JSON, intent, wake-word, UI)
```

---

## AI Output Schema

Both `GeminiIntentEngine` and `GemmaLiteRtIntentEngine` normalize natural language into this strict JSON contract:

```json
{
  "intent": "CREATE_NOTE_WITH_REMINDER | CREATE_NOTE_ONLY | QUERY_REMINDERS | UNKNOWN",
  "title": "Concise actionable title (max 6 words)",
  "note_body": "Full cleaned-up note content",
  "reminder_datetime_iso": "YYYY-MM-DDTHH:mm:ssZ or null if no time specified",
  "recurrence": "NONE | DAILY | WEEKLY | MONTHLY",
  "priority": "LOW | MEDIUM | HIGH",
  "spoken_confirmation": "Natural, friendly 1-sentence TTS response confirming the action"
}
```

---

## Getting Started

### 1. Prerequisites
- **Flutter SDK** (`>=3.10.0` Dart SDK; verified on Flutter `3.50.2`)
- **For Android:** Android Studio / Android SDK (API 24+), JDK 17+, and a physical Android phone (recommended for mic/wake-word/TTS) or AVD emulator
- **For iOS:** macOS with Xcode & CocoaPods
- **For Web:** Microsoft Edge or Google Chrome (uses Cloud Gemini API + Web Speech APIs)
- A **Google Gemini API Key** (for Cloud mode) and/or a quantized **Gemma 4 E2B** `.litertlm` / `.task` bundle (for On-Device mobile mode)

### 2. Install Dependencies

```bash
flutter pub get
```

### 3. Run the App

#### Web (Microsoft Edge)
```bash
flutter run -d edge
```
> **Web Notes:**
> - Browsers may require one click anywhere on the page before allowing microphone capture on initial load.
> - On-Device Gemma 4 E2B and OS exact background alarms are mobile-only; Web uses **Cloud · Gemini API** with in-app due-reminder voice narration while the tab is open.

#### Android
1. Connect an Android device with **USB Debugging** enabled (or start an emulator) and verify with `flutter devices`.
2. Run:
   ```bash
   flutter run
   ```
3. Grant **Microphone**, **Notifications**, and **Exact Alarms** permissions when prompted.

#### iOS (macOS)
1. Install pods and open `ios/Runner.xcworkspace` in Xcode to verify signing and add `ios/Runner/LiteRtLmPlugin.swift` to the `Runner` target.
2. Run on a physical iOS device:
   ```bash
   flutter run
   ```

---

## Enabling On-Device Gemma 4 E2B (LiteRT-LM)

The Dart wrapper and native MethodChannel bridges are pre-wired. To activate native on-device inference:

- **Android ([android/app/build.gradle.kts](android/app/build.gradle.kts)):**
  Uncomment the LiteRT-LM Maven dependency:
  ```kotlin
  implementation("com.google.ai.edge.litertlm:litertlm-android:latest.release")
  ```
- **iOS (Xcode):**
  1. In Xcode, select **File → Add Package Dependencies...** and add `https://github.com/google-ai-edge/LiteRT-LM` (`LiteRTLM` product to the `Runner` target).
  2. Ensure `ios/Runner/LiteRtLmPlugin.swift` is included in the `Runner` target's Compile Sources.
- **Model File Setup:**
  Open **Settings → On-Device · Gemma 4 E2B (LiteRT-LM)** inside the app to inspect device RAM, select `GPU` or `CPU` backend, and either **Import `.litertlm`** from local storage or **Download** from a direct model URL.

---

## First-Run App Configuration

1. Tap the **Settings** (tune) icon in the top-right corner.
2. Under **Active AI Engine**, choose **Cloud · Gemini** or **On-Device · Gemma 4**.
3. For Cloud mode, enter your Gemini API key and tap **Save** (default model: `gemini-3.5-flash-lite`).
4. Adjust your **Wake Phrase** (default: `hey nova`), **Wake Sensitivity**, and **TTS Speech Rate**, then tap **Test TTS Confirmation Voice**.
5. Return to the Home screen and say **"Hey Nova, remind me to send the mockup tomorrow at 10:30 AM"** (or tap the **Voice Orb** / **Type Command**).

---

## Testing & Verification

```bash
# Static analysis
flutter analyze

# Run unit & widget tests
flutter test

# Build production Web bundle
flutter build web
```

---

## IDE Note (Web-Only Development Without JDK 17)

If your editor shows `Initializing Gradle Language Server` or `JDK 17 or higher is required`, workspace settings in `.vscode/settings.json` already disable Gradle auto-import (`java.gradle.buildServer.enabled`, `gradle.autoDetect`, `java.import.gradle.enabled`). For Web-only development without a JDK installed, you can also disable the **Language Support for Java** and **Gradle for Java** extensions for this workspace and reload the window.
