/// How much glass, blur and shadow the app draws.
enum VisualEffectsSetting {
  /// Every effect, and the light ones on a device that does not keep up.
  automatic('automatic'),

  /// Every effect, whatever the device.
  full('full'),

  /// No blur and no shadows. The colors and the layout stay the same.
  light('light');

  const VisualEffectsSetting(this.storageValue);

  /// What the preferences keep. It does not follow the name of the value.
  final String storageValue;

  static VisualEffectsSetting fromStorage(String? value) => values.firstWhere(
    (setting) => setting.storageValue == value,
    orElse: () => automatic,
  );
}
