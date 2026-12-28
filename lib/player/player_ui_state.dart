import 'dart:async';

import 'package:flutter/foundation.dart';

enum PlayerPanel { none, stereo, tracks }

/// Her iki göz kopyasının ortak kullandığı arayüz durumu.
class PlayerUiState extends ChangeNotifier {
  PlayerUiState() {
    poke();
  }

  static const _hideAfter = Duration(seconds: 3);

  Timer? _timer;

  bool get visible => _visible || panel != PlayerPanel.none;
  bool _visible = true;

  PlayerPanel get panel => _panel;
  PlayerPanel _panel = PlayerPanel.none;

  bool get showDepth => _showDepth;
  bool _showDepth = false;

  /// Sürükleme sırasında iki kopyanın da göstereceği konum.
  Duration? get scrubPosition => _scrubPosition;
  Duration? _scrubPosition;

  void poke() {
    _timer?.cancel();
    _timer = Timer(_hideAfter, hide);
    if (_visible) return;
    _visible = true;
    notifyListeners();
  }

  void hide() {
    if (!_visible || _scrubPosition != null) return;
    _visible = false;
    notifyListeners();
  }

  void togglePanel(PlayerPanel panel) {
    _panel = _panel == panel ? PlayerPanel.none : panel;
    notifyListeners();
    poke();
  }

  void closePanel() => togglePanel(_panel);

  void toggleDepth() {
    _showDepth = !_showDepth;
    notifyListeners();
  }

  void scrub(Duration? position) {
    _scrubPosition = position;
    notifyListeners();
    poke();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
