import 'package:flutter/services.dart';

enum MirrorOrientation { landscape, portrait }

class WebRtcMirrorSystemUi {
  bool _active = false;
  MirrorOrientation? _orientation;

  bool get active => _active;
  MirrorOrientation? get orientation => _orientation;

  Future<void> enter({
    MirrorOrientation orientation = MirrorOrientation.landscape,
  }) async {
    final orientations = orientation == MirrorOrientation.portrait
        ? const [
            DeviceOrientation.portraitUp,
            DeviceOrientation.portraitDown,
          ]
        : const [
            DeviceOrientation.landscapeRight,
            DeviceOrientation.landscapeLeft,
          ];
    if (!_active || _orientation != orientation) {
      await SystemChrome.setPreferredOrientations(orientations);
      _orientation = orientation;
    }
    if (!_active) {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      _active = true;
    }
  }

  Future<void> setOrientation(MirrorOrientation orientation) async {
    if (!_active || _orientation == orientation) return;
    await enter(orientation: orientation);
  }

  Future<void> exit() async {
    if (!_active) return;
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    await SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
    ]);
    _active = false;
    _orientation = null;
  }
}
