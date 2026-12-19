import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

enum AppMode { standalone, lms }

enum AppRole { studentOnly, teacherOnly, all, pinProtected }

enum BuildProfile { personal, basic, standard, premium, lms, teacher }

abstract final class AppConfig {
  static const profile = String.fromEnvironment(
    'APP_PROFILE',
    defaultValue: kIsWeb ? 'basic' : 'personal',
  );
  static const personal = profile == 'personal';
  static const cloud = profile == 'lms' || profile == 'teacher';
  static const mode = cloud ? AppMode.lms : AppMode.standalone;
  static const role =
      profile == 'teacher'
          ? AppRole.teacherOnly
          : cloud
          ? AppRole.pinProtected
          : AppRole.studentOnly;
  static const appName = String.fromEnvironment(
    'APP_NAME',
    defaultValue: 'Memorize Me',
  );
  static const _code = String.fromEnvironment('ACADEMY_CODE');
  static const academyCode = _code == '' ? null : _code;
  static const logoAssetPath = String.fromEnvironment(
    'LOGO_ASSET',
    defaultValue: 'assets/icons/startup_icon.png',
  );
  static const primaryColor = Color(
    int.fromEnvironment('PRIMARY_COLOR', defaultValue: 0xff071944),
  );
  static const secondaryColor = Color(
    int.fromEnvironment('SECONDARY_COLOR', defaultValue: 0xff087466),
  );
  // 빌드 산출물에 PIN 원문을 포함하지 않는다.
  static const teacherPinStorageKey = 'teacherPin';
  static const enableGoogleOAuth =
      personal || cloud || bool.fromEnvironment('GOOGLE_OAUTH');
  static const enableLocalBackup = bool.fromEnvironment(
    'LOCAL_BACKUP',
    defaultValue: true,
  );
  static const enableExamExport = bool.fromEnvironment(
    'EXAM_EXPORT',
    defaultValue: profile != 'basic',
  );
  static const enableCustomExamHeader =
      enableExamExport &&
      bool.fromEnvironment('EXAM_HEADER', defaultValue: !personal);
  static const enableAiQuiz = bool.fromEnvironment(
    'AI_QUIZ',
    defaultValue: personal || profile == 'premium' || cloud,
  );
  static const enableAttendance =
      cloud && bool.fromEnvironment('ATTENDANCE', defaultValue: true);
  static const enableWrongAnalytics =
      cloud && bool.fromEnvironment('WRONG_ANALYTICS', defaultValue: true);
  static const enableAchievementReport =
      cloud && bool.fromEnvironment('REPORTS', defaultValue: true);
  static const enableTeacherPilotMode =
      cloud && bool.fromEnvironment('PILOT', defaultValue: true);
  static void validate() {
    BuildProfile.values.byName(profile);
    if (cloud) throw UnsupportedError('LMS requires Phase 2 authentication');
  }
}
