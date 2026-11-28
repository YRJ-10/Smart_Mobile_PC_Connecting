class PcDisplayBounds {
  const PcDisplayBounds({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
  });

  final int x;
  final int y;
  final int width;
  final int height;

  Map<String, Object> toJson() => {
        'x': x,
        'y': y,
        'width': width,
        'height': height,
      };

  static PcDisplayBounds? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final x = _asInt(raw['x']);
    final y = _asInt(raw['y']);
    final width = _asInt(raw['width']);
    final height = _asInt(raw['height']);
    if (width == null || height == null || width <= 0 || height <= 0) {
      return null;
    }
    return PcDisplayBounds(
      x: x ?? 0,
      y: y ?? 0,
      width: width,
      height: height,
    );
  }
}

class PcDisplay {
  const PcDisplay({
    required this.id,
    required this.index,
    required this.name,
    required this.primary,
    required this.width,
    required this.height,
    required this.orientation,
    this.rotation = 0,
    this.bounds,
  });

  final String id;
  final int index;
  final String name;
  final bool primary;
  final int width;
  final int height;
  final String orientation;
  final int rotation;
  final PcDisplayBounds? bounds;

  bool get isPortrait =>
      orientation == 'portrait' || (height > width && width > 0);

  String get shortLabel => primary ? 'Monitor $index (Utama)' : 'Monitor $index';

  static PcDisplay? tryParse(Object? raw, {int fallbackIndex = 1}) {
    if (raw is! Map) return null;
    final id = raw['id']?.toString().trim() ?? '';
    if (id.isEmpty) return null;
    final index = _asInt(raw['index']) ?? fallbackIndex;
    final bounds = PcDisplayBounds.tryParse(raw['bounds']);
    final width = _asInt(raw['width']) ?? bounds?.width ?? 0;
    final height = _asInt(raw['height']) ?? bounds?.height ?? 0;
    final rawOrientation = raw['orientation']?.toString().trim().toLowerCase();
    final orientation =
        rawOrientation == 'portrait' || rawOrientation == 'landscape'
            ? rawOrientation!
            : (height > width && width > 0 ? 'portrait' : 'landscape');
    final rawName = raw['name']?.toString().trim() ?? '';
    return PcDisplay(
      id: id,
      index: index,
      name: rawName.isEmpty ? 'Monitor $index' : rawName,
      primary: raw['primary'] == true,
      width: width,
      height: height,
      orientation: orientation,
      rotation: _asInt(raw['rotation']) ?? 0,
      bounds: bounds,
    );
  }
}

int? _asInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.round();
  if (value is String) return int.tryParse(value.trim());
  return null;
}

enum MediaSessionPhase {
  idle,
  starting,
  negotiating,
  connected,
  stopping,
  failed,
}

enum MediaTrackPhase {
  off,
  starting,
  on,
  stopping,
  failed,
}

class MediaState {
  const MediaState({
    this.sessionPhase = MediaSessionPhase.idle,
    this.audioPhase = MediaTrackPhase.off,
    this.videoPhase = MediaTrackPhase.off,
    this.audioRequested = false,
    this.videoRequested = false,
    this.sessionId,
    this.displayId,
    this.error,
  });

  final MediaSessionPhase sessionPhase;
  final MediaTrackPhase audioPhase;
  final MediaTrackPhase videoPhase;
  final bool audioRequested;
  final bool videoRequested;
  final String? sessionId;
  final String? displayId;
  final String? error;

  bool get hasRequestedTracks => audioRequested || videoRequested;
  bool get isActive => sessionPhase != MediaSessionPhase.idle;

  MediaState copyWith({
    MediaSessionPhase? sessionPhase,
    MediaTrackPhase? audioPhase,
    MediaTrackPhase? videoPhase,
    bool? audioRequested,
    bool? videoRequested,
    String? sessionId,
    bool clearSessionId = false,
    String? displayId,
    bool clearDisplayId = false,
    String? error,
    bool clearError = false,
  }) {
    return MediaState(
      sessionPhase: sessionPhase ?? this.sessionPhase,
      audioPhase: audioPhase ?? this.audioPhase,
      videoPhase: videoPhase ?? this.videoPhase,
      audioRequested: audioRequested ?? this.audioRequested,
      videoRequested: videoRequested ?? this.videoRequested,
      sessionId: clearSessionId ? null : sessionId ?? this.sessionId,
      displayId: clearDisplayId ? null : displayId ?? this.displayId,
      error: clearError ? null : error ?? this.error,
    );
  }
}
