class NotificationConstants {
  // Notification IDs - صلوات
  static const int fajrNotificationId = 1;
  static const int dhuhrNotificationId = 2;
  static const int asrNotificationId = 3;
  static const int maghribNotificationId = 4;
  static const int ishaNotificationId = 5;

  // Notification IDs - إشعارات الإقامة (وقت الصلاة)
  static const int fajrIqamahId = 201;
  static const int dhuhrIqamahId = 202;
  static const int asrIqamahId = 203;
  static const int maghribIqamahId = 204;
  static const int ishaIqamahId = 205;

  // Notification IDs - الصلاة القادمة (وقت الإقامة)
  static const int fajrNextPrayerId = 301;
  static const int dhuhrNextPrayerId = 302;
  static const int asrNextPrayerId = 303;
  static const int maghribNextPrayerId = 304;
  static const int ishaNextPrayerId = 305;

  // Notification IDs - تذكيرات يومية
  static const int fridayKahfId = 100;
  static const int nightMulkId = 101;
  static const int dailyWirdId = 102;

  // Channel Keys
  static const String prayerChannelKey = 'prayer_notifications';
  static const String dailyChannelKey = 'daily_reminders';
  static const String iqamahChannelKey = 'iqamah_notifications';

  // SharedPreferences Keys
  static const String prayerNotificationsKey = 'prayer_notifications';
  static const String iqamahNotificationsKey = 'iqamah_notifications';
  static const String fridayKahfKey = 'friday_kahf';
  static const String nightMulkKey = 'night_mulk';
  static const String dailyWirdKey = 'daily_wird';
  static const String xiaomiDialogShownKey = 'xiaomi_dialog_shown';
  static const String lastPrayerScheduleDateKey = 'last_prayer_schedule_date';
}