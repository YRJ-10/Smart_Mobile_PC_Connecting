import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:camera/camera.dart';
import 'package:firebase_core/firebase_core.dart';
import 'camera_capture_screen.dart';
import 'package:path_provider/path_provider.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

import 'media/media_engine.dart';
import 'media/media_state.dart';
import 'media/webrtc_media_engine.dart';
import 'media/webrtc_media_service.dart';
import 'media/webrtc_mirror_lifecycle.dart';
import 'media/webrtc_mirror_system_ui.dart';
import 'media/webrtc_mirror_view.dart';
import 'media/webrtc_video_renderer.dart';

const _appBackground = Color(0xFF0F1416);
const _panelColor = Color(0xFF151B1F);
const _panelBorder = Color(0xFF344248);
const _fieldFill = Color(0xFF11191C);
const _accentSoft = Color(0xFF8EDFD1);
const _successSoft = Color(0xFF8FDCAD);
const _warningSoft = Color(0xFFE2B978);
const _dangerSoft = Color(0xFFD87A7A);
const _mutedText = Color(0xFF9AA8AF);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await Firebase.initializeApp();
  } catch (e) {
    debugPrint('Firebase init error: $e');
  }
  if (Platform.isAndroid) {
    await WebRTC.initialize(
      options: <String, dynamic>{
        'androidAudioConfiguration': AndroidAudioConfiguration.media.toMap(),
      },
    );
  }
  runApp(const SmartMpcApp());
}

class SmartMpcApp extends StatelessWidget {
  const SmartMpcApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Smart MPC',
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: _accentSoft,
          brightness: Brightness.dark,
        ),
        scaffoldBackgroundColor: _appBackground,
        appBarTheme: const AppBarTheme(
          backgroundColor: _appBackground,
          foregroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
        ),
        navigationBarTheme: NavigationBarThemeData(
          backgroundColor: _panelColor,
          indicatorColor: _accentSoft.withValues(alpha: 0.16),
          labelTextStyle: WidgetStateProperty.resolveWith(
            (states) => TextStyle(
              color: states.contains(WidgetState.selected)
                  ? _accentSoft
                  : _mutedText,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
          iconTheme: WidgetStateProperty.resolveWith(
            (states) => IconThemeData(
              color: states.contains(WidgetState.selected)
                  ? _accentSoft
                  : _mutedText,
            ),
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          isDense: true,
          filled: true,
          fillColor: _fieldFill,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(7),
            borderSide: const BorderSide(color: _panelBorder),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(7),
            borderSide: const BorderSide(color: _panelBorder),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(7),
            borderSide: const BorderSide(color: _accentSoft, width: 1.4),
          ),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
            minimumSize: const Size(0, 36),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            visualDensity: VisualDensity.compact,
            iconSize: 16,
            textStyle: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
            minimumSize: const Size(0, 36),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            visualDensity: VisualDensity.compact,
            iconSize: 16,
            textStyle: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
            side: const BorderSide(color: _panelBorder),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
          ),
        ),
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
            elevation: 0,
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
            minimumSize: const Size(0, 36),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            visualDensity: VisualDensity.compact,
            iconSize: 16,
            textStyle: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
          ),
        ),
      ),
      home: const HomeScreen(),
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  static const _prefs = MethodChannel('smart_mpc/preferences');
  static const int _actionsTab = 0;
  static const int _remoteTab = 1;
  static const int _mediaTab = 2;
  static const int _mirrorTab = 3;
  static const int _connectTab = 4;

  final _baseUrlController =
      TextEditingController(text: 'http://192.168.1.10:8765');
  final _pairingTokenController = TextEditingController();
  final _urlController = TextEditingController(text: 'https://example.com');
  final _clipboardController = TextEditingController();
  final _liveTextController = TextEditingController();
  final _memoController = TextEditingController();
  bool _autoLaunchChrome = false;
  int _queuedMediaCount = 0;
  bool _isFlushingMedia = false;
  Timer? _autoReconnectTimer;

  bool _busy = false;
  bool _remoteConnected = false;
  bool _audioEnabled = false;
  bool _voiceListening = false;
  bool _bootstrapping = true;
  bool _trustedConnectNoticeShown = false;
  int _tabIndex = 0;
  double _pcVolumeLevel = 50;
  double _committedPcVolumeLevel = 50;
  String _status = 'Ready';
  String _bootstrapStatus = 'Preparing Smart MPC';
  String _remoteStatus = 'Remote disconnected';
  String _audioStatus = 'PC audio off';
  String _mirrorStatus = 'Mirror disconnected';
  String _fileTransferStatus = '';
  String _deviceId = '';
  String _deviceToken = '';
  String _pcId = '';
  String _deviceName = 'Android device';
  String _pcName = '';
  String _quickAction = 'send_file';
  String _lastLiveText = '';
  String _lastRecognizedWords = '';
  Socket? _controlSocket;
  bool _fileTransferActive = false;
  double? _fileTransferProgress;
  late final stt.SpeechToText _speech;
  double _lastBottomInset = 0.0;
  final Map<int, Offset> _pointerPositions = {};
  final Map<int, Offset> _pointerStartPositions = {};
  DateTime _pointerDownTime = DateTime.now();
  int _peakPointerCount = 0;
  double _accumulatedDx = 0;
  double _accumulatedDy = 0;
  DateTime _lastMoveTime = DateTime.now();
  static const int _trackpadSendIntervalMicros = 8000;
  static const double _trackpadAccelerationReferenceMicros = 16000;
  DateTime _lastTwoFingerNavTime = DateTime.fromMillisecondsSinceEpoch(0);
  bool _trackpadDragging = false;
  bool _autoConnectInFlight = false;
  DateTime? _lastAutoConnectAt;
  List<_DiscoveredPc> _discoveredPcs = const [];
  List<_PcRequestFile> _requestFiles = const [];
  final WebRtcMediaServiceBridge _mediaService =
      WebRtcMediaServiceBridge.instance;
  final WebRtcMirrorSystemUi _mirrorSystemUi = WebRtcMirrorSystemUi();
  WebRtcMediaEngine? _mediaEngine;
  FlutterWebRtcVideoRenderer? _videoRenderer;
  WebRtcMirrorLifecycle? _mirrorLifecycle;
  StreamSubscription<MediaState>? _mediaStateSubscription;
  StreamSubscription<WebRtcVideoRenderState>? _videoStateSubscription;
  StreamSubscription<WebRtcMediaCommand>? _mediaCommandSubscription;
  MediaState _mediaState = const MediaState();
  WebRtcVideoRenderState _videoRenderState = const WebRtcVideoRenderState();
  List<PcDisplay> _availableDisplays = const [];
  PcDisplay? _selectedDisplay;
  AppLifecycleState _appLifecycleState = AppLifecycleState.resumed;
  Future<void> _mediaRuntimeSerial = Future<void>.value();
  String? _mediaContextKey;
  bool _disposing = false;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _phoneQueueSubscription;
  String? _lastReceivedLink;
  DateTime? _lastReceivedLinkAt;
  List<_IncomingLink> _incomingLinks = [];
  bool _linkDialogShowing = false;
  final RTCVideoRenderer _camLocalRenderer = RTCVideoRenderer();
  RTCPeerConnection? _camPeerConnection;
  MediaStream? _camStream;
  bool _isCamStreaming = false;
  bool _isCamInitializing = false;
  bool _camFacingFront = false;
  String _camResolution = '720p';
  bool _isCctvScreenDimmed = false;
  final List<RTCIceCandidate> _queuedCamIceCandidates = [];

  bool get _isTrusted =>
      _deviceId.isNotEmpty && _deviceToken.isNotEmpty && _pcId.isNotEmpty;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _speech = stt.SpeechToText();
    _prefs.setMethodCallHandler(_handleNativeCall);
    _mediaCommandSubscription =
        _mediaService.commands.listen(_handleMediaServiceCommand);
    unawaited(_requestMicrophonePermission());
    _bootstrap();
    _listenToPhoneQueue();
    unawaited(_refreshQueuedMediaCount());
    unawaited(_initCamRenderer());
    _autoReconnectTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      if (!_remoteConnected && _isTrusted && !_autoConnectInFlight && mounted) {
        unawaited(_autoConnectToTrustedPc());
      }
    });
  }

  Future<void> _initCamRenderer() async {
    try {
      await _camLocalRenderer.initialize();
    } catch (e) {
      debugPrint('Error initializing camera renderer: $e');
    }
  }
  @override
  void dispose() {
    _autoReconnectTimer?.cancel();
    _phoneQueueSubscription?.cancel();
    _disposing = true;
    WidgetsBinding.instance.removeObserver(this);
    _speech.stop();
    _controlSocket?.destroy();
    unawaited(_mediaCommandSubscription?.cancel());
    unawaited(_mirrorSystemUi.exit());
    unawaited(_disposeMediaRuntime());
    unawaited(_stopCameraStreaming(notifyPc: false));
    unawaited(_camLocalRenderer.dispose());
    _baseUrlController.dispose();
    _pairingTokenController.dispose();
    _urlController.dispose();
    _clipboardController.dispose();
    _liveTextController.dispose();
    _memoController.dispose();
    super.dispose();
  }

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    final bottomInset = WidgetsBinding
        .instance.platformDispatcher.views.first.viewInsets.bottom;

    if (_lastBottomInset > 0.0 && bottomInset == 0.0) {
      FocusManager.instance.primaryFocus?.unfocus();
      _liveTextController.clear();
      _lastLiveText = '';
    }
    _lastBottomInset = bottomInset;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    _appLifecycleState = state;
    final lifecycle = _mirrorLifecycle;
    if (lifecycle != null) {
      unawaited(
        _queueMediaRuntime(() => lifecycle.setAppLifecycleState(state)),
      );
    }
    if (state == AppLifecycleState.resumed) {
      unawaited(_autoConnectToTrustedPc());
    }
  }

  Future<void> _requestMicrophonePermission() async {
    final status = await Permission.microphone.status;
    if (!status.isGranted) {
      await Permission.microphone.request();
    }
  }

  void _handleMediaServiceCommand(WebRtcMediaCommand command) {
    switch (command) {
      case WebRtcMediaCommand.play:
        unawaited(_startAudio());
      case WebRtcMediaCommand.pause:
      case WebRtcMediaCommand.stop:
        unawaited(_stopAudio());
    }
  }

  Future<void> _queueMediaRuntime(Future<void> Function() action) {
    final next = _mediaRuntimeSerial.then((_) => action());
    _mediaRuntimeSerial =
        next.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return next;
  }

  Future<WebRtcMediaEngine> _ensureMediaRuntimeInternal() async {
    if (!_isTrusted) throw StateError('Trust this phone first');
    final baseUri = Uri.tryParse(_normalizedBaseUrl());
    if (baseUri == null || baseUri.host.isEmpty) {
      throw StateError('PC address is invalid');
    }

    final contextKey = '${baseUri.toString()}|$_pcId|$_deviceId|$_deviceToken';
    final current = _mediaEngine;
    if (current != null && _mediaContextKey == contextKey) return current;

    final resumeAudio = current?.state.audioRequested ?? _audioEnabled;
    final resumeMirror = _tabIndex == _mirrorTab &&
        _appLifecycleState == AppLifecycleState.resumed;
    await _disposeMediaRuntimeInternal(
      stopService: !resumeAudio,
      resetUi: false,
    );

    final renderer = FlutterWebRtcVideoRenderer();
    final engine = WebRtcMediaEngine(videoPlayback: renderer);
    final lifecycle = WebRtcMirrorLifecycle(engine: engine);
    _mediaEngine = engine;
    _videoRenderer = renderer;
    _mirrorLifecycle = lifecycle;
    _mediaContextKey = contextKey;
    _mediaState = engine.state;
    _videoRenderState = renderer.state;
    _mediaStateSubscription = engine.states.listen(_handleMediaState);
    _videoStateSubscription = renderer.states.listen(_handleVideoRenderState);

    try {
      await engine.initialize(
        TrustedPcMediaContext(
          baseUri: baseUri,
          deviceId: _deviceId,
          deviceToken: _deviceToken,
        ),
      );
      if (_appLifecycleState != AppLifecycleState.resumed) {
        await lifecycle.setAppLifecycleState(_appLifecycleState);
      }
      if (resumeAudio) await engine.startAudio();
      if (resumeMirror) {
        await lifecycle.setVisible(true, displayId: _selectedDisplay?.id);
      }
      if (mounted && !_disposing) setState(() {});
      return engine;
    } catch (_) {
      await _disposeMediaRuntimeInternal();
      rethrow;
    }
  }

  void _handleMediaState(MediaState state) {
    _mediaState = state;
    if (!mounted || _disposing) return;
    setState(() {
      _audioEnabled = state.audioRequested;
      _audioStatus = switch (state.audioPhase) {
        MediaTrackPhase.on => 'PC audio on',
        MediaTrackPhase.starting => 'Connecting PC audio',
        MediaTrackPhase.stopping => 'Stopping PC audio',
        MediaTrackPhase.failed => _mediaFailureStatus(
            'PC audio reconnecting',
            state.error,
          ),
        MediaTrackPhase.off =>
          state.audioRequested ? 'Connecting PC audio' : 'PC audio off',
      };
      if (state.videoPhase == MediaTrackPhase.failed) {
        _mirrorStatus = 'Mirror reconnecting';
      } else if (state.videoRequested) {
        _mirrorStatus = state.videoPhase == MediaTrackPhase.on
            ? 'Mirror receiving'
            : 'Connecting mirror';
      } else {
        _mirrorStatus = 'Mirror disconnected';
      }
    });
  }

  void _handleVideoRenderState(WebRtcVideoRenderState state) {
    _videoRenderState = state;
    if (!mounted || _disposing) return;
    if (state.hasFrame &&
        state.width > 0 &&
        state.height > 0 &&
        _tabIndex == _mirrorTab) {
      final targetOrientation = state.height > state.width
          ? MirrorOrientation.portrait
          : MirrorOrientation.landscape;
      unawaited(_mirrorSystemUi.setOrientation(targetOrientation));
    }
    setState(() {
      if (state.hasFrame) _mirrorStatus = 'Mirror receiving';
    });
  }

  String _mediaFailureStatus(String label, String? error) {
    final detail =
        error?.replaceFirst(RegExp(r'^(Exception|Bad state):\s*'), '').trim();
    if (detail == null || detail.isEmpty) return label;
    return '$label: $detail';
  }

  Future<void> _reconfigureMediaRuntime() {
    return _queueMediaRuntime(() async {
      if (_mediaEngine == null) return;
      await _ensureMediaRuntimeInternal();
    });
  }

  Future<void> _disposeMediaRuntime() {
    return _queueMediaRuntime(_disposeMediaRuntimeInternal);
  }

  Future<void> _disposeMediaRuntimeInternal({
    bool stopService = true,
    bool resetUi = true,
  }) async {
    final mediaStateSubscription = _mediaStateSubscription;
    final videoStateSubscription = _videoStateSubscription;
    final lifecycle = _mirrorLifecycle;
    final engine = _mediaEngine;
    _mediaStateSubscription = null;
    _videoStateSubscription = null;
    _mirrorLifecycle = null;
    _mediaEngine = null;
    _videoRenderer = null;
    _mediaContextKey = null;

    await mediaStateSubscription?.cancel();
    await videoStateSubscription?.cancel();
    try {
      await engine?.dispose();
    } catch (_) {}
    try {
      await lifecycle?.dispose();
    } catch (_) {}
    if (stopService) {
      try {
        await _mediaService.stop();
      } catch (_) {}
    }

    _mediaState = const MediaState();
    _videoRenderState = const WebRtcVideoRenderState();
    if (resetUi && mounted && !_disposing) {
      setState(() {
        _audioEnabled = false;
        _audioStatus = 'PC audio off';
        _mirrorStatus = 'Mirror disconnected';
      });
    }
  }

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    if (call.method == 'nativeStatus') {
      _handleNativeStatus(
          call.arguments?.toString() ?? 'Native action finished');
    } else if (call.method == 'transferProgress') {
      final raw = call.arguments;
      if (raw is Map) {
        _handleTransferProgress(Map<String, dynamic>.from(raw));
      }
    } else if (call.method == 'deepLink') {
      await _handleDeepLink(call.arguments?.toString());
    } else if (call.method == 'linksQueued') {
      await _flushQueuedLinks();
    }
    return null;
  }

  void _handleTransferProgress(Map<String, dynamic> event) {
    if (!mounted) return;
    final active = event['active'] == true;
    final done = event['done'] == true;
    final status = event['status']?.toString() ?? '';
    final error = event['error']?.toString();
    final progressRaw = event['progress'];
    final progress = progressRaw is num
        ? progressRaw.toDouble().clamp(0.0, 1.0)
        : null;

    setState(() {
      _status = status.isNotEmpty ? status : _status;
      _fileTransferStatus = status;
      _fileTransferActive = active && !done;
      if (error != null && error.isNotEmpty) {
        _fileTransferProgress = null;
      } else if (done) {
        _fileTransferProgress = 1.0;
      } else {
        _fileTransferProgress = progress;
      }
    });
  }

  Future<void> _pushToCloudQueue({
    required String type,
    required String content,
    bool autoLaunch = false,
  }) async {
    await FirebaseFirestore.instance.collection('smart_mpc_queue').add({
      'type': type,
      'content': content,
      'autoLaunch': autoLaunch,
      'createdAt': DateTime.now().millisecondsSinceEpoch,
    });
  }

  Future<void> _flushQueuedLinks() async {


    try {
      final links = await _prefs.invokeListMethod<String>('getQueuedLinks');
      if (links == null || links.isEmpty) return;

      if (_remoteConnected && _isTrusted) {
        await _postJson('/api/links', {
        'links': links,
      });

      await _prefs.invokeMethod('clearQueuedLinks');
      } else {
        for (final link in links) {
          await _pushToCloudQueue(
            type: 'link',
            content: link,
            autoLaunch: false,
          );
        }
        await _prefs.invokeMethod('clearQueuedLinks');
      }
      if (mounted) {
        setState(() => _status = 'Sent ${links.length} queued link(s) to PC');
      }
    } catch (error) {
      if (mounted) {
        setState(() => _status = 'Failed to send queued links: $error');
      }
    }
  }

  void _handleNativeStatus(String message) {
    if (!mounted) return;

    final percentMatch = RegExp(r'(\d{1,3})%').firstMatch(message);
    final progress = percentMatch == null
        ? null
        : (int.tryParse(percentMatch.group(1) ?? '') ?? 0).clamp(0, 100) / 100;
    final lowerMessage = message.toLowerCase();
    final isFileMessage = lowerMessage.contains('file') ||
        lowerMessage.contains('upload') ||
        lowerMessage.contains('selected');
    final isUploading = lowerMessage.startsWith('uploading') ||
        lowerMessage.startsWith('choose file');
    final isFailedOrCancelled = lowerMessage.contains('failed') ||
        lowerMessage.contains('cancelled') ||
        lowerMessage.contains('no file selected');
    final isDone = lowerMessage.startsWith('uploaded') ||
        lowerMessage.contains('sent to pc');

    setState(() {
      _status = message;
      if (isFileMessage) {
        _fileTransferStatus = message;
        _fileTransferActive = isUploading && !isFailedOrCancelled && !isDone;
        _fileTransferProgress = progress;
        if (isDone) {
          _fileTransferProgress = 1;
        } else if (isFailedOrCancelled) {
          _fileTransferProgress = null;
        }
      }
    });
  }

  Future<void> _bootstrap() async {
    try {
      if (mounted) {
        setState(() => _bootstrapStatus = 'Loading saved connection');
      }
      await _loadConfig();
      unawaited(_loadIncomingLinks());
      _ensureDeviceId();
      if (mounted) {
        setState(() => _bootstrapStatus = 'Checking launch action');
      }
      final link = await _prefs.invokeMethod<String>('consumeInitialDeepLink');
      await _handleDeepLink(link);
    } finally {
      if (mounted) {
        setState(() => _bootstrapping = false);
      }
    }
    unawaited(_flushQueuedLinks());
    unawaited(_autoConnectToTrustedPc(forceDiscovery: true));
  }

  Future<void> _handleDeepLink(String? link) async {
    if (link == null || link.isEmpty) return;
    final uri = Uri.tryParse(link);
    final scheme = uri?.scheme;
    if ((scheme != 'smartmpc' && scheme != 'nfcinstant') ||
        uri?.host != 'tap') {
      return;
    }

    if (uri?.queryParameters['action'] == 'request_files') {
      await _setTabIndex(_actionsTab);
      await _loadRequestFiles();
    }
  }

  Future<void> _loadConfig() async {
    try {
      final config =
          await _prefs.invokeMapMethod<String, dynamic>('loadConfig') ?? {};
      if (!mounted) return;
      setState(() {
        final baseUrl = config['baseUrl']?.toString() ?? '';
        if (baseUrl.isNotEmpty) _baseUrlController.text = baseUrl;
        _pairingTokenController.text = config['pairingToken']?.toString() ?? '';
        _deviceId = config['deviceId']?.toString() ?? '';
        _deviceToken = config['deviceToken']?.toString() ?? '';
        _pcId = config['pcId']?.toString() ?? '';
        _quickAction = _validQuickAction(config['quickAction']?.toString());
        _deviceName = config['deviceName']?.toString() ?? 'Android device';
      });
    } catch (error) {
      if (mounted) setState(() => _status = 'Config unavailable: $error');
    }
  }

  Future<void> _saveConfig({bool showStatus = false}) async {
    await _prefs.invokeMethod('saveConfig', {
      'baseUrl': _normalizedBaseUrl(),
      'pairingToken': _pairingTokenController.text.trim(),
      'deviceId': _deviceId,
      'deviceToken': _deviceToken,
      'pcId': _pcId,
      'quickAction': _quickAction,
    });
    if (_mediaEngine != null) unawaited(_reconfigureMediaRuntime());
    if (showStatus && mounted) setState(() => _status = 'Config saved');
  }

  Future<void> _clearTrust() async {
    await _run('Clearing trust', () async {
      await _disposeMediaRuntime();
      _disconnectRemote();
      setState(() {
        _deviceToken = '';
        _pcId = '';
      });
      await _saveConfig();
      return 'Phone trust cleared locally';
    });
  }

  Future<void> _pairWithPc() async {
    await _run('Pairing phone', () async {
      _ensureDeviceId();
      final result = await _postJson(
        '/api/devices/register',
        {
          'device_id': _deviceId,
          'device_name': _deviceName,
          'client': 'smart_mpc_android',
        },
        pairing: true,
      );

      setState(() {
        _pcId = result['pc_id']?.toString() ?? '';
        _deviceId = result['device_id']?.toString() ?? _deviceId;
        _deviceToken = result['device_token']?.toString() ?? '';
      });
      await _saveConfig();
      return _isTrusted ? 'Phone trusted' : 'Pairing response incomplete';
    });
  }

  Future<void> _discoverPcs() async {
    await _run('Searching local network', () async {
      final pcs = await _scanForPcs();
      setState(() => _discoveredPcs = pcs);

      if (pcs.isNotEmpty) {
        _applyDiscoveredPc(_bestDiscoveredPc(pcs) ?? pcs.first);
        await _saveConfig();
      }

      return pcs.isEmpty ? 'No PC found' : 'Found ${pcs.length} PC server(s)';
    });
  }

  Future<List<_DiscoveredPc>> _scanForPcs() async {
    final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    socket.broadcastEnabled = true;

    final results = <String, _DiscoveredPc>{};
    late StreamSubscription<RawSocketEvent> subscription;
    subscription = socket.listen((event) {
      if (event != RawSocketEvent.read) return;
      Datagram? datagram;
      while ((datagram = socket.receive()) != null) {
        final discovered = _DiscoveredPc.tryParse(datagram!);
        if (discovered != null) {
          final previous = results[discovered.host];
          if (previous == null ||
              previous.pcId.isEmpty && discovered.pcId.isNotEmpty ||
              previous.name == previous.host &&
                  discovered.name != discovered.host) {
            results[discovered.host] = discovered;
          }
        }
      }
    });

    try {
      final targets = await _discoveryTargets();
      for (var round = 0; round < 4; round += 1) {
        for (final target in targets) {
          for (final message in const [
            'DISCOVER_SMART_MPC',
            'DISCOVER_MOBILEPC',
          ]) {
            socket.send(utf8.encode(message), target, 8081);
          }
        }
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }

      await Future<void>.delayed(const Duration(seconds: 1));
      final pcs = results.values.toList()
        ..sort((a, b) => a.name.compareTo(b.name));
      return pcs;
    } finally {
      await subscription.cancel();
      socket.close();
    }
  }

  Future<void> _autoConnectToTrustedPc({bool forceDiscovery = false}) async {
    if (!_isTrusted || _autoConnectInFlight) return;

    final now = DateTime.now();
    final lastAutoConnectAt = _lastAutoConnectAt;
    if (!forceDiscovery &&
        lastAutoConnectAt != null &&
        now.difference(lastAutoConnectAt) < const Duration(seconds: 8)) {
      return;
    }

    _autoConnectInFlight = true;
    _lastAutoConnectAt = now;

    try {
      if (mounted) {
        setState(() => _status = 'Finding trusted PC');
      }

      var addressChanged = false;
      try {
        final pcs = await _scanForPcs();
        if (!mounted) return;

        setState(() => _discoveredPcs = pcs);
        final pc = _bestDiscoveredPc(pcs);
        if (pc != null) {
          final previousBaseUrl = _normalizedBaseUrl();
          setState(() => _applyDiscoveredPc(pc));
          addressChanged = previousBaseUrl != _normalizedBaseUrl();
          if (addressChanged) {
            await _saveConfig();
          }
        }
      } catch (error) {
        if (mounted) {
          setState(() => _status = 'Auto discovery unavailable');
        }
      }

      if (addressChanged && _remoteConnected) {
        _controlSocket?.destroy();
        _controlSocket = null;
        if (mounted) {
          setState(() {
            _remoteConnected = false;
            _remoteStatus = 'Remote address updated';
          });
        }
      }
      if (addressChanged && _mediaEngine != null) {
        unawaited(_reconfigureMediaRuntime());
      }

      if (!_remoteConnected) {
        await _connectRemote(auto: true);
      }
      if (mounted && _status != 'PC rejected authentication (Pair ulang)') {
        setState(() {
          _status = _remoteConnected
              ? 'Trusted PC connected'
              : 'Trusted PC not reachable';
        });
      }
    } finally {
      _autoConnectInFlight = false;
    }
  }

  _DiscoveredPc? _bestDiscoveredPc(List<_DiscoveredPc> pcs) {
    if (pcs.isEmpty) return null;

    if (_pcId.isNotEmpty) {
      for (final pc in pcs) {
        if (pc.pcId == _pcId) return pc;
      }
    }

    final currentHost = Uri.tryParse(_normalizedBaseUrl())?.host ?? '';
    if (currentHost.isNotEmpty) {
      for (final pc in pcs) {
        if (pc.host == currentHost ||
            Uri.tryParse(pc.baseUrl)?.host == currentHost) {
          return pc;
        }
      }
    }

    return pcs.first;
  }

  void _applyDiscoveredPc(_DiscoveredPc pc) {
    _baseUrlController.text = pc.baseUrl;
    _pcName = pc.name;
    if (pc.pcId.isNotEmpty) _pcId = pc.pcId;
  }

  Future<List<InternetAddress>> _discoveryTargets() async {
    final values = <String>{'255.255.255.255'};
    final interfaces = await NetworkInterface.list(
      includeLoopback: false,
      type: InternetAddressType.IPv4,
    );
    for (final interface in interfaces) {
      for (final address in interface.addresses) {
        final parts = address.address.split('.');
        if (parts.length == 4) {
          values.add('${parts[0]}.${parts[1]}.${parts[2]}.255');
        }
      }
    }
    return values.map(InternetAddress.new).toList();
  }

  Future<void> _run(
    String pending,
    Future<String> Function() task, {
    bool showNotice = false,
  }) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = pending;
    });

    try {
      final message = await task();
      if (mounted) {
        setState(() => _status = message);
        if (showNotice) {
          _showActionNotice(message);
        }
      }
    } catch (error) {
      if (mounted) {
        setState(() => _status = 'Error: $error');
        if (showNotice) {
          _showActionNotice('Gagal: $error', isError: true);
        }
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _sendUrl() async {
    final url = _urlController.text.trim();
    if (url.isEmpty) {
      _showActionNotice('URL masih kosong', isError: true);
      return;
    }

    if (_remoteConnected && _isTrusted) {
      await _run('Opening URL on PC', () async {
        await _postJson('/api/intent', {
          'type': 'url',
          'source': 'android',
          'payload': {'url': url, 'autoLaunch': _autoLaunchChrome},
        });
        return 'URL sent to PC';
      }, showNotice: true);
    } else {
      await _run('Sending URL to Cloud Queue', () async {
        await _pushToCloudQueue(
          type: 'link',
          content: url,
          autoLaunch: _autoLaunchChrome,
        );
        return 'URL dikirim ke Cloud (akan diproses saat PC online)';
      }, showNotice: true);
    }
  }


  Future<void> _setQuickAction(String? value) async {
    setState(() => _quickAction = _validQuickAction(value));
    await _saveConfig(showStatus: true);
  }

  Future<void> _runTapAction() async {
    await _prefs.invokeMethod('runTapAction');
    setState(() => _status = 'Running tap action');
  }

  Future<void> _readPhoneClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text ?? '';
    setState(() {
      _clipboardController.text = text;
      _status = text.isEmpty
          ? 'Phone clipboard is empty'
          : 'Phone clipboard loaded';
    });
    _showActionNotice(
      text.isEmpty ? 'Clipboard HP kosong' : 'Clipboard HP disalin ke kolom',
      isError: text.isEmpty,
    );
  }

  Future<void> _sendClipboard() async {
    final text = _clipboardController.text;
    if (text.isEmpty) {
      _showActionNotice('Teks clipboard masih kosong', isError: true);
      return;
    }

    if (_remoteConnected && _isTrusted) {
      await _run('Sending clipboard to PC', () async {
        await _postJson('/api/intent', {
          'type': 'clipboard',
          'source': 'android',
          'payload': {'text': text},
        });
        return 'Clipboard sent to PC';
      }, showNotice: true);
    } else {
      await _run('Sending clipboard to Cloud Queue', () async {
        await _pushToCloudQueue(
          type: 'clipboard',
          content: text,
        );
        return 'Clipboard dikirim ke Cloud (akan disinkron saat PC online)';
      }, showNotice: true);
    }
  }

  Future<void> _sendMemo() async {
    final memo = _memoController.text.trim();
    if (memo.isEmpty) return;

    await _run('Mengirim Memo Prioritas', () async {
      await _pushToCloudQueue(
        type: 'memo',
        content: memo,
      );
      if (mounted) {
        _memoController.clear();
      }
      return 'Memo berhasil dikirim ke PC!';
    }, showNotice: true);
  }

  Future<void> _openMemoDialog() async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: _panelColor,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: const BorderSide(color: _panelBorder),
          ),
          title: const Text(
            'Memo Prioritas',
            style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800),
          ),
          content: TextField(
            controller: _memoController,
            autofocus: true,
            minLines: 2,
            maxLines: 5,
            decoration: const InputDecoration(
              hintText: 'Tulis pesan yang akan muncul di monitor...',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: () {
                if (_memoController.text.trim().isEmpty) {
                  _showActionNotice('Memo masih kosong', isError: true);
                  return;
                }
                Navigator.of(dialogContext).pop();
                unawaited(_sendMemo());
              },
              child: const Text('Kirim'),
            ),
          ],
        );
      },
    );
  }

  void _showActionNotice(String message, {bool isError = false}) {
    if (!mounted) return;
    final accent = isError ? _dangerSoft : _successSoft;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: _panelColor,
          duration: const Duration(seconds: 2),
          margin: const EdgeInsets.all(14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(color: accent, width: 1.2),
          ),
          content: Row(
            children: [
              Icon(
                isError ? Icons.error_outline_rounded : Icons.check_circle_rounded,
                color: accent,
                size: 20,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  message,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
  }

  void _listenToPhoneQueue() {
    try {
      _phoneQueueSubscription = FirebaseFirestore.instance
          .collection('smart_mpc_phone_queue')
          .snapshots()
          .listen((snapshot) {
        for (final change in snapshot.docChanges) {
          if (change.type == DocumentChangeType.added) {
            final data = change.doc.data();
            final targetDeviceId = data?['targetDeviceId']?.toString().trim() ?? '';
            if (targetDeviceId.isNotEmpty &&
                _deviceId.isNotEmpty &&
                targetDeviceId != _deviceId) {
              continue;
            }
            final type = data?['type']?.toString() ?? 'link';
            final url = data?['url']?.toString();
            final text = data?['text']?.toString();
            if (type == 'clipboard' && text != null && text.isNotEmpty) {
              change.doc.reference.delete().catchError((e) {
                debugPrint('Error deleting phone queue doc: $e');
              });
              _handleReceivedClipboardFromPc(text);
            } else if (url != null && url.isNotEmpty) {
              change.doc.reference.delete().catchError((e) {
                debugPrint('Error deleting phone queue doc: $e');
              });
              _handleReceivedLinkFromPc(url);
            }
          }
        }
      }, onError: (e) {
        debugPrint('Phone queue listener error: $e');
      });
    } catch (e) {
      debugPrint('Init phone queue listener error: $e');
    }
  }

  Future<void> _loadIncomingLinks() async {
    try {
      final raw = await _prefs.invokeMethod<String>('getIncomingLinks');
      if (raw != null && raw.isNotEmpty && raw != '[]') {
        final decoded = jsonDecode(raw) as List<dynamic>;
        final list = decoded
            .whereType<Map<String, dynamic>>()
            .map(_IncomingLink.fromJson)
            .toList();
        if (mounted) {
          setState(() => _incomingLinks = list);
        }
      }
    } catch (e) {
      debugPrint('Error loading incoming links: $e');
    }
  }

  Future<void> _saveIncomingLinks() async {
    try {
      final raw = jsonEncode(_incomingLinks.map((l) => l.toJson()).toList());
      await _prefs.invokeMethod('saveIncomingLinks', {'json': raw});
    } catch (e) {
      debugPrint('Error saving incoming links: $e');
    }
  }

  void _markLinkAsOpened(String id) {
    final index = _incomingLinks.indexWhere((l) => l.id == id);
    if (index >= 0) {
      setState(() {
        _incomingLinks[index] = _incomingLinks[index].copyWith(opened: true);
      });
      unawaited(_saveIncomingLinks());
    }
  }

  void _deleteIncomingLink(String id) {
    setState(() {
      _incomingLinks.removeWhere((l) => l.id == id);
    });
    unawaited(_saveIncomingLinks());
  }

  void _clearAllIncomingLinks() {
    setState(() {
      _incomingLinks.clear();
    });
    unawaited(_saveIncomingLinks());
  }

  void _handleReceivedLinkFromPc(String url) {
    if (!mounted) return;
    final now = DateTime.now();
    if (_lastReceivedLink == url &&
        _lastReceivedLinkAt != null &&
        now.difference(_lastReceivedLinkAt!) < const Duration(seconds: 10)) {
      return;
    }
    _lastReceivedLink = url;
    _lastReceivedLinkAt = now;
    unawaited(Clipboard.setData(ClipboardData(text: url)));

    final linkId = '${now.millisecondsSinceEpoch}_${Random().nextInt(9999)}';
    final linkItem = _IncomingLink(
      id: linkId,
      url: url,
      timestamp: now.millisecondsSinceEpoch,
      opened: false,
    );

    setState(() {
      _incomingLinks.removeWhere((l) => l.url == url && !l.opened);
      _incomingLinks.insert(0, linkItem);
    });
    unawaited(_saveIncomingLinks());

    if (_linkDialogShowing) return;
    _linkDialogShowing = true;
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: _panelColor,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: _accentSoft, width: 1.2),
        ),
        title: Row(
          children: const [
            Icon(Icons.link_rounded, color: _accentSoft, size: 24),
            SizedBox(width: 8),
            Text('Tautan dari PC', style: TextStyle(color: Colors.white, fontSize: 16)),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'PC mengirim tautan berikut ke HP Anda:',
              style: TextStyle(color: _mutedText, fontSize: 13),
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: _fieldFill,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: _panelBorder),
              ),
              child: SelectableText(
                url,
                style: const TextStyle(color: _accentSoft, fontWeight: FontWeight.w600, fontSize: 13),
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              '(Tautan otomatis disalin ke clipboard HP & tersimpan di list)',
              style: TextStyle(color: Colors.white38, fontSize: 11),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Tutup', style: TextStyle(color: _mutedText)),
          ),
          FilledButton.icon(
            onPressed: () {
              Navigator.of(context).pop();
              _markLinkAsOpened(linkId);
              _openUrlInBrowser(url);
            },
            icon: const Icon(Icons.open_in_browser_rounded, size: 18),
            label: const Text('Buka'),
          ),
        ],
      ),
    ).then((_) {
      _linkDialogShowing = false;
    });
  }

  void _handleReceivedClipboardFromPc(String text) {
    if (!mounted) return;
    unawaited(Clipboard.setData(ClipboardData(text: text)));
    setState(() {
      _clipboardController.text = text;
      _status = 'Clipboard diterima dari PC';
    });
    final preview = text.trim().replaceAll('\n', ' ');
    final clipped =
        preview.length > 60 ? '${preview.substring(0, 60)}...' : preview;
    _showSnack('Clipboard dari PC disalin: $clipped');
  }

  Future<void> _handleReceivedDirectFilesFromPc(
      Map<String, dynamic> msg) async {
    if (!_isTrusted) return;
    final base = _normalizedBaseUrl();
    if (base.isEmpty || _deviceId.isEmpty || _deviceToken.isEmpty) return;

    final rawFiles = msg['files'];
    if (rawFiles is! List || rawFiles.isEmpty) return;
    final batchId = msg['batch_id']?.toString() ?? '';

    try {
      await _prefs.invokeMethod('downloadDirectBatch', {
        'baseUrl': base,
        'deviceId': _deviceId,
        'deviceToken': _deviceToken,
        'batchId': batchId,
        'filesJson': jsonEncode(rawFiles),
      });
    } catch (e) {
      if (mounted) {
        _showSnack('Gagal mulai unduh file dari PC: $e');
      }
    }
  }

  Future<void> _openUrlInBrowser(String url) async {
    try {
      await _prefs.invokeMethod('openUrl', {'url': url});
    } catch (e) {
      debugPrint('Error opening url: $e');
    }
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _startCameraStreaming() async {
    if (_isCamStreaming || _isCamInitializing) return;
    if (!_remoteConnected) {
      _showSnack('Hubungkan ke PC terlebih dahulu untuk streaming kamera');
      return;
    }

    setState(() => _isCamInitializing = true);

    try {
      final status = await Permission.camera.request();
      if (status != PermissionStatus.granted) {
        _showSnack('Izin kamera ditolak');
        if (mounted) setState(() => _isCamInitializing = false);
        return;
      }

      await _stopCameraStreaming(notifyPc: false);
      final width = _camResolution == '1080p' ? '1920' : '1280';
      final height = _camResolution == '1080p' ? '1080' : '720';

      final Map<String, dynamic> mediaConstraints = {
        'audio': false,
        'video': {
          'facingMode': _camFacingFront ? 'user' : 'environment',
          'mandatory': {
            'minWidth': width,
            'minHeight': height,
            'minFrameRate': '30',
          },
          'optional': [],
        }
      };

      final stream = await navigator.mediaDevices.getUserMedia(mediaConstraints);
      _camStream = stream;
      _camLocalRenderer.srcObject = stream;

      final peer = await createPeerConnection({
        'iceServers': [
          {'urls': 'stun:stun.l.google.com:19302'},
          {'urls': 'stun:stun1.l.google.com:19302'},
        ],
        'sdpSemantics': 'unified-plan',
      });
      _camPeerConnection = peer;
      _queuedCamIceCandidates.clear();

      peer.onIceCandidate = (candidate) {
        if (candidate.candidate != null) {
          _sendRemoteCommand({
            'type': 'CAM_ICE',
            'candidate': candidate.candidate,
            'sdpMid': candidate.sdpMid,
            'sdpMLineIndex': candidate.sdpMLineIndex,
          });
        }
      };

      for (final track in stream.getTracks()) {
        await peer.addTrack(track, stream);
      }

      final offer = await peer.createOffer();
      await peer.setLocalDescription(offer);

      _sendRemoteCommand({
        'type': 'CAM_OFFER',
        'sdp': offer.sdp,
        'sdpType': offer.type,
      });

      if (mounted) {
        setState(() {
          _isCamStreaming = true;
          _isCamInitializing = false;
        });
      }
    } catch (e) {
      debugPrint('Camera stream start error: $e');
      _showSnack('Gagal memulai kamera: $e');
      await _stopCameraStreaming(notifyPc: false);
      if (mounted) {
        setState(() => _isCamInitializing = false);
      }
    }
  }

  Future<void> _stopCameraStreaming({bool notifyPc = true}) async {
    if (notifyPc && _remoteConnected) {
      _sendRemoteCommand({'type': 'CAM_STOP'});
    }
    try {
      _camLocalRenderer.srcObject = null;
      if (_camStream != null) {
        for (final track in _camStream!.getTracks()) {
          await track.stop();
        }
        await _camStream!.dispose();
        _camStream = null;
      }
      if (_camPeerConnection != null) {
        await _camPeerConnection!.close();
        await _camPeerConnection!.dispose();
        _camPeerConnection = null;
      }
    } catch (e) {
      debugPrint('Stop camera error: $e');
    } finally {
      _queuedCamIceCandidates.clear();
      if (mounted) {
        setState(() {
          _isCamStreaming = false;
          _isCamInitializing = false;
          _isCctvScreenDimmed = false;
        });
      }
    }
  }

  Future<void> _switchCameraFacing() async {
    _camFacingFront = !_camFacingFront;
    if (_isCamStreaming && _camStream != null) {
      final videoTracks = _camStream!.getVideoTracks();
      if (videoTracks.isNotEmpty) {
        try {
          await Helper.switchCamera(videoTracks.first);
          if (mounted) setState(() {});
          return;
        } catch (_) {}
      }
      await _startCameraStreaming();
    } else {
      if (mounted) setState(() {});
    }
  }

  Future<void> _setCameraResolution(String resolution) async {
    if (_camResolution == resolution) return;
    setState(() => _camResolution = resolution);
    if (_isCamStreaming) {
      await _startCameraStreaming();
    }
  }

  void _handleCameraSignal(Map<String, dynamic> msg) async {
    final type = msg['type']?.toString();
    if (type == 'CAM_ANSWER') {
      if (_camPeerConnection != null && msg['sdp'] != null) {
        try {
          await _camPeerConnection!.setRemoteDescription(
            RTCSessionDescription(
              msg['sdp'].toString(),
              msg['sdpType']?.toString() ?? 'answer',
            ),
          );
          for (final cand in _queuedCamIceCandidates) {
            await _camPeerConnection!.addCandidate(cand);
          }
          _queuedCamIceCandidates.clear();
        } catch (e) {
          debugPrint('Error setting remote answer: $e');
        }
      }
    } else if (type == 'CAM_ICE') {
      if (msg['candidate'] != null) {
        final candidate = RTCIceCandidate(
          msg['candidate'].toString(),
          msg['sdpMid']?.toString(),
          msg['sdpMLineIndex'] is int ? msg['sdpMLineIndex'] as int : null,
        );
        if (_camPeerConnection != null && (await _camPeerConnection!.getRemoteDescription()) != null) {
          await _camPeerConnection!.addCandidate(candidate);
        } else {
          _queuedCamIceCandidates.add(candidate);
        }
      }
    } else if (type == 'CAM_STOP') {
      await _stopCameraStreaming(notifyPc: false);
      _showSnack('Streaming kamera dihentikan oleh PC');
    } else if (type == 'CAM_SWITCH') {
      await _switchCameraFacing();
    } else if (type == 'CAM_REQUEST') {
      if (!_isCamStreaming && !_isCamInitializing) {
        await _startCameraStreaming();
      }
    }
  }

  Widget _buildCameraStreamingCardContent() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 9,
              height: 9,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: _isCamStreaming ? _accentSoft : _mutedText,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _isCamStreaming
                    ? 'Streaming Aktif ($_camResolution - ${_camFacingFront ? "Depan" : "Belakang"})'
                    : (_isCamInitializing ? 'Menyiapkan...' : 'Nonaktif'),
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: _isCamStreaming ? _accentSoft : _mutedText,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            ChoiceChip(
              label: const Text('720p', style: TextStyle(fontSize: 11.5)),
              selected: _camResolution == '720p',
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              onSelected: (selected) {
                if (selected) unawaited(_setCameraResolution('720p'));
              },
            ),
            const SizedBox(width: 6),
            ChoiceChip(
              label: const Text('1080p', style: TextStyle(fontSize: 11.5)),
              selected: _camResolution == '1080p',
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              onSelected: (selected) {
                if (selected) unawaited(_setCameraResolution('1080p'));
              },
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (_isCamStreaming) ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Container(
              height: 170,
              width: double.infinity,
              color: Colors.black,
              child: Stack(
                children: [
                  RTCVideoView(
                    _camLocalRenderer,
                    mirror: _camFacingFront,
                    objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitContain,
                  ),
                  Positioned(
                    top: 8,
                    right: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.65),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '${_camFacingFront ? "Depan" : "Belakang"} • $_camResolution',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: _isCamInitializing
                    ? null
                    : () {
                        if (_isCamStreaming) {
                          unawaited(_stopCameraStreaming());
                        } else {
                          unawaited(_startCameraStreaming());
                        }
                      },
                style: _isCamStreaming
                    ? FilledButton.styleFrom(
                        backgroundColor: Colors.redAccent.withValues(alpha: 0.85),
                      )
                    : null,
                icon: Icon(_isCamStreaming
                    ? Icons.stop_rounded
                    : Icons.videocam_rounded),
                label: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(_isCamStreaming ? 'Hentikan' : 'Mulai Live'),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _isCamInitializing ? null : () => unawaited(_switchCameraFacing()),
                icon: const Icon(Icons.flip_camera_android_rounded),
                label: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(_camFacingFront ? 'Depan' : 'Belakang'),
                ),
              ),
            ),
          ],
        ),
        if (_isCamStreaming) ...[
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: FilledButton.tonalIcon(
              onPressed: () => setState(() => _isCctvScreenDimmed = true),
              icon: const Icon(Icons.bedtime_rounded),
              label: const Text('Mode Layar Gelap (CCTV)'),
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Mode layar gelap menghemat baterai saat CCTV berjalan. Ketuk 2x untuk membuka.',
            style: TextStyle(fontSize: 11, color: _mutedText),
          ),
        ],
      ],
    );
  }

  Widget _buildCctvDimmedOverlay() {
    return Positioned.fill(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onDoubleTap: () {
          setState(() => _isCctvScreenDimmed = false);
        },
        child: Container(
          color: Colors.black,
          alignment: Alignment.center,
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.videocam_rounded,
                  color: Colors.white.withValues(alpha: 0.15), size: 56),
              const SizedBox(height: 16),
              Text(
                'Mode CCTV Hemat Daya Aktif',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.25),
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Streaming kamera tetap berjalan ke PC\nKetuk 2x untuk membuka layar',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.15),
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pullPcClipboard() async {
    await _run('Reading PC clipboard', () async {
      final result = await _getJson('/api/clipboard', authorized: true);
      final text = result['text']?.toString() ?? '';
      await Clipboard.setData(ClipboardData(text: text));
      setState(() => _clipboardController.text = text);
      return text.isEmpty
          ? 'PC clipboard is empty'
          : 'PC clipboard copied to phone';
    }, showNotice: true);
  }

  Future<void> _sendCommand(String commandId) async {
    await _run('Sending command', () async {
      await _postJson('/api/intent', {
        'type': 'command',
        'source': 'android',
        'payload': {'command_id': commandId},
      });
      return 'Command sent: $commandId';
    }, showNotice: true);
  }

  Future<Directory> _getCameraQueueDir() async {
    final appDir = await getApplicationDocumentsDirectory();
    final queueDir = Directory(appDir.path + '/camera_queue');
    if (!await queueDir.exists()) {
      await queueDir.create(recursive: true);
    }
    return queueDir;
  }

  Future<void> _refreshQueuedMediaCount() async {
    try {
      final dir = await _getCameraQueueDir();
      final entities = await dir.list().toList();
      final files = entities.whereType<File>().toList();
      if (mounted) {
        setState(() => _queuedMediaCount = files.length);
      }
    } catch (_) {}
  }

  Future<void> _flushQueuedMedia() async {
    if (_isFlushingMedia || !_remoteConnected || !_isTrusted) return;
    _isFlushingMedia = true;

    try {
      final queueDir = await _getCameraQueueDir();
      final entities = await queueDir.list().toList();
      final files = entities.whereType<File>().toList();
      if (files.isEmpty) return;

      if (mounted) {
        setState(() {
          _fileTransferStatus =
              'Mengirim ' + files.length.toString() + ' file antrean kamera ke PC...';
          _fileTransferActive = true;
          _fileTransferProgress = null;
        });
      }

      int sentCount = 0;
      final batchId =
          'cam-${DateTime.now().millisecondsSinceEpoch}-${files.length}';
      for (var i = 0; i < files.length; i++) {
        if (!_remoteConnected || !_isTrusted) break;
        final file = files[i];
        final filename = file.uri.pathSegments.last;
        try {
          await _uploadRawFile(
            file,
            filename,
            showNotice: false,
            batchId: batchId,
            batchIndex: i + 1,
            batchTotal: files.length,
          );
          await file.delete();
          sentCount++;
          await _refreshQueuedMediaCount();
        } catch (e) {
          debugPrint('Gagal flush ' + filename + ': ' + e.toString());
        }
      }

      if (mounted && sentCount > 0) {
        setState(() {
          _status = sentCount.toString() +
              ' foto/video antrean berhasil dikirim ke PC!';
          _fileTransferStatus = sentCount.toString() + ' file antrean terkirim';
          _fileTransferActive = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(sentCount.toString() +
                ' foto/video dari antrean HP berhasil dikirim ke PC!'),
            backgroundColor: _successSoft,
          ),
        );
      }
    } finally {
      _isFlushingMedia = false;
      await _refreshQueuedMediaCount();
    }
  }

  Future<void> _handleCapturedMedia(File file, String filename) async {
    if (_remoteConnected && _isTrusted) {
      await _uploadRawFile(file, filename);
    } else {
      try {
        final queueDir = await _getCameraQueueDir();
        final targetPath = queueDir.path + '/' + filename;
        await file.copy(targetPath);
        await _refreshQueuedMediaCount();
        if (mounted) {
          setState(() {
            _status = filename + ' disimpan di antrean HP (offline)';
          });
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(filename +
                  ' disimpan di antrean HP. Akan otomatis terkirim saat PC terhubung!'),
              backgroundColor: _warningSoft,
            ),
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Gagal menyimpan ke antrean: ' + e.toString()),
              backgroundColor: _dangerSoft,
            ),
          );
        }
      }
    }
  }

  Future<void> _openCameraCapture() async {
    final status = await Permission.camera.request();
    if (!status.isGranted) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Izin kamera diperlukan untuk fitur ini')),
        );
      }
      return;
    }

    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
                content: Text('Kamera tidak ditemukan pada perangkat ini')),
          );
        }
        return;
      }

      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (context) => CameraCaptureScreen(
            cameras: cameras,
            isOnline: _remoteConnected && _isTrusted,
            onMediaCaptured: (file, filename) async {
              await _handleCapturedMedia(file, filename);
            },
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Gagal membuka kamera: ' + e.toString()),
              backgroundColor: _dangerSoft),
        );
      }
    }
  }

  Future<void> _uploadRawFile(
    File file,
    String filename, {
    bool showNotice = true,
    String? batchId,
    int batchIndex = 1,
    int batchTotal = 1,
  }) async {
    setState(() {
      _fileTransferStatus = batchTotal > 1
          ? 'Mengirim $batchIndex/$batchTotal: $filename...'
          : 'Mengirim ' + filename + ' ke PC...';
      _fileTransferActive = true;
      _fileTransferProgress = null;
    });

    final client = HttpClient();
    client.connectionTimeout = const Duration(seconds: 5);
    try {
      final base = _normalizedBaseUrl();
      final cleanBase =
          base.endsWith('/') ? base.substring(0, base.length - 1) : base;
      final uri = Uri.parse(cleanBase +
          '/api/files?filename=' +
          Uri.encodeComponent(filename));
      final request = await client.postUrl(uri);
      final size = await file.length();
      request.headers.set('Content-Type', 'application/octet-stream');
      request.headers.set('X-Device-Id', _deviceId);
      request.headers.set('X-Device-Token', _deviceToken);
      request.headers.set('X-File-Size', size.toString());
      if (batchId != null && batchId.isNotEmpty) {
        request.headers.set('X-Batch-Id', batchId);
        request.headers.set('X-Batch-Index', batchIndex.toString());
        request.headers.set('X-Batch-Total', batchTotal.toString());
      }

      await file.openRead().pipe(request);
      final response = await request.close();
      if (response.statusCode == 200) {
        if (mounted) {
          setState(() {
            _status = filename + ' berhasil dikirim ke PC!';
            _fileTransferStatus = filename + ' berhasil dikirim';
            _fileTransferActive = false;
          });
          if (showNotice) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(filename + ' terkirim! Folder PC otomatis terbuka.'),
                backgroundColor: _successSoft,
              ),
            );
          }
        }
      } else {
        throw Exception(
            'Server mengembalikan HTTP ' + response.statusCode.toString());
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _status = 'Gagal kirim file: ' + e.toString();
          _fileTransferStatus = 'Gagal kirim file: ' + e.toString();
          _fileTransferActive = false;
        });
        if (showNotice) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Upload gagal: ' + e.toString()),
              backgroundColor: _dangerSoft,
            ),
          );
        }
      }
      rethrow;
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _pickAndUploadFiles() async {
    if (!_isTrusted) {
      setState(() => _status = 'Trust this phone first');
      return;
    }
    setState(() {
      _status = 'Choose file(s) to send';
      _fileTransferStatus = 'Choose file(s) to send';
      _fileTransferActive = true;
      _fileTransferProgress = null;
    });
    await _prefs.invokeMethod('pickAndUploadFiles', {
      'baseUrl': _normalizedBaseUrl(),
      'deviceId': _deviceId,
      'deviceToken': _deviceToken,
    });
  }

  Future<void> _loadRequestFiles() async {
    await _run('Loading PC files', () async {
      final result = await _getJson('/api/request-files', authorized: true);
      final files = (result['files'] as List<dynamic>? ?? [])
          .whereType<Map<String, dynamic>>()
          .map(_PcRequestFile.fromJson)
          .toList();
      setState(() => _requestFiles = files);
      return files.isEmpty
          ? 'No PC files available'
          : '${files.length} PC file(s)';
    });
  }

  Future<void> _downloadRequestFile(_PcRequestFile file) async {
    await _run('Requesting ${file.name}', () async {
      setState(() => _status = 'Starting download: ${file.name}');
      final url =
          '${_normalizedBaseUrl()}/api/request-files/download?filename=${Uri.encodeQueryComponent(file.name)}';
      await _prefs.invokeMethod('downloadToDownloads', {
        'url': url,
        'filename': file.name,
        'deviceId': _deviceId,
        'deviceToken': _deviceToken,
      });
      return 'Download queued: ${file.name}';
    });
  }

  Future<void> _connectRemote({bool auto = false}) async {
    if (_remoteConnected && _controlSocket != null) return;

    if (!_isTrusted) {
      setState(() => _remoteStatus = 'Trust this phone first');
      return;
    }

    final uri = Uri.tryParse(_normalizedBaseUrl());
    final host = uri?.host ?? '';
    if (host.isEmpty) {
      setState(() => _remoteStatus = 'PC address is invalid');
      return;
    }

    setState(() =>
        _remoteStatus = auto ? 'Auto connecting remote' : 'Connecting remote');
    final authCompleter = Completer<bool>();
    String incomingBuffer = '';

    try {
      final socket =
          await Socket.connect(host, 8080, timeout: const Duration(seconds: 5));
      socket.setOption(SocketOption.tcpNoDelay, true);
      socket.listen(
        (data) {
          incomingBuffer += utf8.decode(data);
          while (incomingBuffer.contains('\n')) {
            final index = incomingBuffer.indexOf('\n');
            final line = incomingBuffer.substring(0, index).trim();
            incomingBuffer = incomingBuffer.substring(index + 1);
            if (line.isEmpty) continue;

            try {
              final msg = jsonDecode(line) as Map<String, dynamic>;
              if (msg['ok'] == true && msg['event'] == 'control_ready') {
                if (!authCompleter.isCompleted) authCompleter.complete(true);
                if (mounted) {
                  setState(() {
                    _remoteConnected = true;
                    _remoteStatus = 'Remote connected';
                    _status = 'Trusted PC connected';
                  });
                  if (auto) _showTrustedConnectedNotice();
                  unawaited(_flushQueuedLinks());
                  unawaited(_flushQueuedMedia());
                }
              } else if (msg['type'] == 'RECEIVE_LINK' && msg['url'] != null) {
                _handleReceivedLinkFromPc(msg['url'].toString());
              } else if (msg['type'] == 'RECEIVE_CLIPBOARD' &&
                  msg['text'] != null) {
                _handleReceivedClipboardFromPc(msg['text'].toString());
              } else if (msg['type'] == 'RECEIVE_FILES' &&
                  msg['files'] is List) {
                unawaited(_handleReceivedDirectFilesFromPc(msg));
              } else if (msg['type']?.toString().startsWith('CAM_') == true) {
                _handleCameraSignal(msg);
              } else if (msg['ok'] == false) {
                if (!authCompleter.isCompleted) authCompleter.complete(false);
                if (mounted) {
                  setState(() {
                    _remoteConnected = false;
                    _remoteStatus =
                        'Auth failed: ${msg['error'] ?? 'Unauthorized'}';
                    _status = 'PC rejected authentication (Pair ulang)';
                  });
                }
              }
            } catch (_) {}
          }
        },
        onDone: () {
          if (!authCompleter.isCompleted) authCompleter.complete(false);
          if (mounted) {
            setState(() {
              _remoteConnected = false;
              _remoteStatus = 'Remote disconnected';
              unawaited(_stopCameraStreaming(notifyPc: false));
              if (_status == 'Trusted PC connected') {
                _status = 'PC disconnected';
              }
            });
          }
        },
        onError: (Object error) {
          if (!authCompleter.isCompleted) authCompleter.complete(false);
          if (mounted) {
            setState(() {
              _remoteConnected = false;
              _remoteStatus = 'Remote error: $error';
              unawaited(_stopCameraStreaming(notifyPc: false));
              if (_status == 'Trusted PC connected') {
                _status = 'PC disconnected';
              }
            });
          }
        },
        cancelOnError: true,
      );

      _controlSocket?.destroy();
      _controlSocket = socket;
      _sendRawControl({
        'type': 'auth',
        'device_id': _deviceId,
        'device_token': _deviceToken,
      });

      final authSuccess = await authCompleter.future
          .timeout(const Duration(seconds: 2), onTimeout: () => false);
      if (!authSuccess && mounted && !_remoteConnected) {
        _controlSocket?.destroy();
        _controlSocket = null;
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _remoteConnected = false;
          _remoteStatus = auto
              ? 'Auto remote connect pending'
              : 'Remote connect failed: $error';
          _status = 'Trusted PC not reachable';
        });
      }
    }
  }

  void _disconnectRemote() {
    _controlSocket?.destroy();
    _controlSocket = null;
    setState(() {
      _remoteConnected = false;
      _trustedConnectNoticeShown = false;
      _remoteStatus = 'Remote disconnected';
      if (_status == 'Trusted PC connected') {
        _status = 'PC disconnected';
      }
    });
  }

  void _showTrustedConnectedNotice() {
    if (!mounted || _trustedConnectNoticeShown) return;
    _trustedConnectNoticeShown = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: const Duration(milliseconds: 1400),
          margin: const EdgeInsets.all(14),
          content: Row(
            children: const [
              Icon(Icons.check_circle_rounded, color: _successSoft, size: 20),
              SizedBox(width: 10),
              Text('Trusted PC connected'),
            ],
          ),
        ),
      );
    });
  }

  void _sendRemoteCommand(Map<String, Object?> command) {
    if (!_remoteConnected || _controlSocket == null) {
      setState(() => _remoteStatus = 'Connect remote first');
      return;
    }
    _sendRawControl(command);
  }

  void _sendRawControl(Map<String, Object?> message) {
    _controlSocket?.write('${jsonEncode(message)}\n');
  }

  Offset _trackpadDeltaWithAcceleration(
    double dx,
    double dy, {
    double accelerationScale = 1,
  }) {
    final referenceDx = dx * accelerationScale;
    final referenceDy = dy * accelerationScale;
    final distance = sqrt(
      referenceDx * referenceDx + referenceDy * referenceDy,
    );
    const baseSensitivity = 4.35;
    const accelerationRange = 2.65;
    final normalized = ((distance - 1.6) / 13.0).clamp(0.0, 1.0).toDouble();
    final eased = normalized * normalized * (3 - 2 * normalized);
    final sensitivity = baseSensitivity + accelerationRange * eased;
    return Offset(dx * sensitivity, dy * sensitivity);
  }

  void _onTrackpadPointerDown(PointerDownEvent event) {
    _pointerPositions[event.pointer] = event.localPosition;
    _pointerStartPositions[event.pointer] = event.localPosition;
    if (_pointerPositions.length == 1) {
      _pointerDownTime = DateTime.now();
      _peakPointerCount = 1;
    }
    if (_pointerPositions.length > _peakPointerCount) {
      _peakPointerCount = _pointerPositions.length;
    }
  }

  void _onTrackpadPointerMove(PointerMoveEvent event) {
    _pointerPositions[event.pointer] = event.localPosition;

    if (_pointerPositions.length == 1) {
      _accumulatedDx += event.delta.dx;
      _accumulatedDy += event.delta.dy;
      final now = DateTime.now();
      final elapsedMicros = now.difference(_lastMoveTime).inMicroseconds;
      if (elapsedMicros >= _trackpadSendIntervalMicros) {
        final accelerationScale =
            elapsedMicros < _trackpadAccelerationReferenceMicros
                ? _trackpadAccelerationReferenceMicros / elapsedMicros
                : 1.0;
        final delta = _trackpadDeltaWithAcceleration(
          _accumulatedDx,
          _accumulatedDy,
          accelerationScale: accelerationScale,
        );
        _sendRemoteCommand({
          'type': 'MOUSE_MOVE',
          'dx': delta.dx,
          'dy': delta.dy,
        });
        _lastMoveTime = now;
        _accumulatedDx = 0;
        _accumulatedDy = 0;
      }
    } else if (_pointerPositions.length >= 2) {
      final now = DateTime.now();
      if (now.difference(_lastMoveTime).inMilliseconds >= 16) {
        final dy = event.delta.dy;
        if (dy.abs() > 0.3) {
          _sendRemoteCommand({'type': 'SCROLL', 'dy': -dy * 0.5});
        }
        _lastMoveTime = now;
      }
    }
  }

  void _onTrackpadPointerUp(PointerEvent event) {
    final startPos = _pointerStartPositions[event.pointer];
    final endPos = event.localPosition;
    final duration = DateTime.now().difference(_pointerDownTime).inMilliseconds;

    if (_trackpadDragging) {
      _pointerPositions.remove(event.pointer);
      _pointerStartPositions.remove(event.pointer);
      if (_pointerPositions.isEmpty) {
        _peakPointerCount = 0;
      }
      return;
    }

    if (_peakPointerCount == 1 && startPos != null) {
      final dx = endPos.dx - startPos.dx;
      final dy = endPos.dy - startPos.dy;
      final dist = dx * dx + dy * dy;
      if (dist < 400 && duration < 350) {
        _sendRemoteCommand({'type': 'MOUSE_CLICK', 'button': 'left'});
      }
    } else if (_peakPointerCount >= 2) {
      var avgDx = 0.0;
      var avgDy = 0.0;
      var count = 0;
      for (final id in _pointerStartPositions.keys) {
        final start = _pointerStartPositions[id];
        final current =
            _pointerPositions[id] ?? (id == event.pointer ? endPos : null);
        if (start != null && current != null) {
          avgDx += current.dx - start.dx;
          avgDy += current.dy - start.dy;
          count += 1;
        }
      }
      if (count > 0) {
        avgDx /= count;
        avgDy /= count;
      }
      final dist = avgDx * avgDx + avgDy * avgDy;

      if (dist < 500 && duration < 400) {
        _sendRemoteCommand({'type': 'MOUSE_CLICK', 'button': 'right'});
      } else if (_isTwoFingerNavigation(avgDx, avgDy, duration)) {
        _lastTwoFingerNavTime = DateTime.now();
        _sendRemoteCommand({
          'type': 'SPECIAL_KEY',
          'key': avgDx > 0 ? 'browserback' : 'browserforward',
        });
      }
    }

    _pointerPositions.remove(event.pointer);
    _pointerStartPositions.remove(event.pointer);
    if (_pointerPositions.isEmpty) {
      _peakPointerCount = 0;
    }
  }

  bool _isTwoFingerNavigation(double dx, double dy, int durationMs) {
    final now = DateTime.now();
    if (now.difference(_lastTwoFingerNavTime).inMilliseconds < 850) {
      return false;
    }
    if (durationMs < 120 || durationMs > 900) return false;
    if (dx.abs() < 90) return false;
    if (dy.abs() > 45) return false;
    return dx.abs() > dy.abs() * 2.8;
  }

  void _startTrackpadDragHold(PointerDownEvent event) {
    if (_trackpadDragging) return;
    _trackpadDragging = true;
    _sendRemoteCommand({'type': 'MOUSE_DRAG', 'action': 'down'});
    if (mounted) {
      setState(() => _remoteStatus = 'Drag hold active');
    }
  }

  void _stopTrackpadDragHold(PointerEvent event) {
    if (!_trackpadDragging) return;
    _trackpadDragging = false;
    _sendRemoteCommand({'type': 'MOUSE_DRAG', 'action': 'up'});
    if (mounted) {
      setState(() => _remoteStatus = 'Remote connected');
    }
  }

  void _onLiveTextChanged(String value) {
    if (value == _lastLiveText) return;

    var commonLen = 0;
    final minLen = value.length < _lastLiveText.length
        ? value.length
        : _lastLiveText.length;
    while (commonLen < minLen && value[commonLen] == _lastLiveText[commonLen]) {
      commonLen += 1;
    }

    final backspacesNeeded = _lastLiveText.length - commonLen;
    for (var i = 0; i < backspacesNeeded; i += 1) {
      _sendRemoteCommand({'type': 'SPECIAL_KEY', 'key': 'backspace'});
    }

    final added = value.substring(commonLen);
    if (added.isNotEmpty) {
      if (_needsClipboardPaste(added)) {
        unawaited(_pasteTextThroughPcClipboard(added));
      } else {
        _sendRemoteCommand({
          'type': 'TYPE_TEXT',
          'text': added,
        });
      }
    }

    _lastLiveText = value;
  }

  bool _needsClipboardPaste(String text) {
    return text.runes.any((rune) => rune > 0x7E);
  }

  Future<void> _pasteTextThroughPcClipboard(String text) async {
    if (!_isTrusted || !_remoteConnected) {
      if (mounted) {
        setState(() => _remoteStatus = 'Connect remote first');
      }
      return;
    }

    try {
      await _postJson('/api/intent', {
        'type': 'clipboard',
        'source': 'android',
        'payload': {'text': text},
      });
      _sendRemoteCommand({
        'type': 'SPECIAL_KEY',
        'key': 'paste',
      });
      if (mounted) {
        setState(() => _remoteStatus = 'Unicode text pasted');
      }
    } catch (error) {
      if (mounted) {
        setState(() => _remoteStatus = 'Unicode paste failed: $error');
      }
    }
  }

  Future<void> _startVoiceUi() async {
    if (!_remoteConnected) {
      setState(() => _remoteStatus = 'Connect remote first');
      return;
    }
    final available = await _speech.initialize(
      onStatus: (status) {
        if (status == 'done' || status == 'notListening') {
          if (mounted) {
            setState(() => _voiceListening = false);
          }
        }
      },
      onError: (error) => debugPrint('Speech error: $error'),
    );

    if (!available) {
      setState(() => _remoteStatus = 'Voice unavailable');
      return;
    }

    setState(() {
      _voiceListening = true;
      _lastRecognizedWords = '';
      _remoteStatus = 'Voice dictation listening';
    });
    await _speech.listen(
      onResult: (result) {
        final recognizedWords = result.recognizedWords;
        if (recognizedWords.startsWith(_lastRecognizedWords)) {
          final newWords =
              recognizedWords.substring(_lastRecognizedWords.length);
          if (newWords.isNotEmpty) {
            _sendRemoteCommand({'type': 'TYPE_TEXT', 'text': newWords});
          }
        }
        _lastRecognizedWords = recognizedWords;
      },
      listenOptions:
          stt.SpeechListenOptions(listenMode: stt.ListenMode.dictation),
    );
  }

  void _stopVoiceUi() {
    _speech.stop();
    setState(() {
      _voiceListening = false;
      _remoteStatus =
          _remoteConnected ? 'Remote connected' : 'Remote disconnected';
    });
  }

  Future<void> _toggleAudio() async {
    if (_audioEnabled) {
      await _stopAudio();
    } else {
      await _startAudio();
    }
  }

  Future<void> _refreshAudio() async {
    if (!_isTrusted) {
      setState(() => _audioStatus = 'Trust this phone first');
      return;
    }
    setState(() => _audioStatus = 'Refreshing PC audio');
    try {
      await _queueMediaRuntime(() async {
        final engine = await _ensureMediaRuntimeInternal();
        if (engine.state.audioRequested) await engine.stopAudio();
        await Future<void>.delayed(const Duration(milliseconds: 120));
        await engine.startAudio();
      });
    } catch (error) {
      if (mounted) setState(() => _audioStatus = 'Audio failed: $error');
    }
  }

  Future<void> _startAudio() async {
    if (!_isTrusted) {
      setState(() => _audioStatus = 'Trust this phone first');
      return;
    }
    if (_audioEnabled) return;
    setState(() {
      _audioEnabled = true;
      _audioStatus = 'Connecting PC audio';
    });
    try {
      await _mediaService.start(title: 'PC Audio', playing: true);
      await _queueMediaRuntime(() async {
        final engine = await _ensureMediaRuntimeInternal();
        await engine.startAudio();
      });
    } catch (error) {
      try {
        await _mediaService.stop();
      } catch (_) {}
      if (mounted) {
        setState(() {
          _audioEnabled = false;
          _audioStatus = 'Audio failed: $error';
        });
      }
    }
  }

  Future<void> _stopAudio() async {
    if (mounted) setState(() => _audioStatus = 'Stopping PC audio');
    try {
      await _queueMediaRuntime(() async {
        final engine = _mediaEngine;
        if (engine?.state.audioRequested == true) {
          await engine!.stopAudio();
        }
        if (engine != null && !engine.state.videoRequested) {
          await _disposeMediaRuntimeInternal(stopService: false);
        }
      });
    } finally {
      try {
        await _mediaService.stop();
      } catch (_) {}
      if (mounted) {
        setState(() {
          _audioEnabled = false;
          _audioStatus = 'PC audio off';
        });
      }
    }
  }

  void _sendMediaAction(String action) {
    _sendRemoteCommand({
      'type': 'MEDIA',
      'action': action,
    });
    setState(() => _audioStatus = 'Media command sent: $action');
  }

  void _previewPcVolume(double value) {
    setState(() => _pcVolumeLevel = value.clamp(0, 100).toDouble());
  }

  void _commitPcVolume(double value) {
    final target = value.clamp(0, 100).toDouble();
    final diff = target - _committedPcVolumeLevel;
    final steps = (diff.abs() / 2).round().clamp(0, 50).toInt();
    if (steps == 0) {
      setState(() => _pcVolumeLevel = target);
      return;
    }

    final action = diff > 0 ? 'volumeup' : 'volumedown';
    for (var i = 0; i < steps; i += 1) {
      _sendRemoteCommand({
        'type': 'MEDIA',
        'action': action,
      });
    }
    setState(() {
      _pcVolumeLevel = target;
      _committedPcVolumeLevel = target;
      _audioStatus = 'PC volume ${target.round()}%';
    });
  }

  Future<List<PcDisplay>> _fetchPcDisplays() async {
    try {
      final response = await _getJson('/api/media/displays', authorized: true);
      final rawList = response['displays'];
      if (rawList is! List) return const [];
      final displays = <PcDisplay>[];
      for (var i = 0; i < rawList.length; i += 1) {
        final parsed = PcDisplay.tryParse(rawList[i], fallbackIndex: i + 1);
        if (parsed != null) displays.add(parsed);
      }
      return displays;
    } catch (_) {
      return const [];
    }
  }

  Future<PcDisplay?> _showDisplayPickerDialog(
    List<PcDisplay> displays, {
    String? currentDisplayId,
  }) async {
    return showDialog<PcDisplay>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: _panelColor,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: const BorderSide(color: _panelBorder, width: 1.2),
        ),
        title: const Row(
          children: [
            Icon(Icons.monitor_rounded, color: _accentSoft, size: 22),
            SizedBox(width: 10),
            Text(
              'Pilih Monitor',
              style: TextStyle(
                color: Colors.white,
                fontSize: 17,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360, maxHeight: 340),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final display in displays) ...[
                  _buildDisplayOptionTile(
                    context,
                    display,
                    selected: display.id == currentDisplayId,
                  ),
                  if (display != displays.last) const SizedBox(height: 8),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(null),
            child: const Text('Batal', style: TextStyle(color: _mutedText)),
          ),
        ],
      ),
    );
  }

  Widget _buildDisplayOptionTile(
    BuildContext context,
    PcDisplay display, {
    required bool selected,
  }) {
    final orientationLabel = display.isPortrait ? 'Portrait' : 'Landscape';
    final resolution = display.width > 0 && display.height > 0
        ? '${display.width} × ${display.height}'
        : '';
    final detail = resolution.isNotEmpty
        ? '$resolution • $orientationLabel'
        : orientationLabel;
    final showHardwareName = display.name.isNotEmpty &&
        display.name.toLowerCase() != 'monitor ${display.index}';

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => Navigator.of(context).pop(display),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: selected
                ? _accentSoft.withValues(alpha: 0.14)
                : const Color(0xFF141B20),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: selected ? _accentSoft : _panelBorder,
              width: selected ? 1.4 : 1.0,
            ),
          ),
          child: Row(
            children: [
              Icon(
                display.isPortrait
                    ? Icons.stay_current_portrait_rounded
                    : Icons.monitor_rounded,
                color: selected ? _accentSoft : Colors.white70,
                size: 24,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      display.shortLabel,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (showHardwareName)
                      Text(
                        display.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                        ),
                      ),
                    Text(
                      detail,
                      style: const TextStyle(
                        color: _mutedText,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              if (selected)
                const Icon(
                  Icons.check_circle_rounded,
                  color: _accentSoft,
                  size: 20,
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _switchMirrorDisplay() async {
    final displays = await _fetchPcDisplays();
    if (!mounted) return;
    if (displays.isNotEmpty) {
      setState(() => _availableDisplays = displays);
    }
    if (displays.length <= 1) {
      _showSnack('Hanya 1 monitor yang terdeteksi di PC');
      return;
    }
    final picked = await _showDisplayPickerDialog(
      displays,
      currentDisplayId: _selectedDisplay?.id,
    );
    if (!mounted || picked == null) return;
    setState(() {
      _availableDisplays = displays;
      _selectedDisplay = picked;
      _mirrorStatus = 'Connecting mirror';
    });
    await _mirrorSystemUi.setOrientation(
      picked.isPortrait
          ? MirrorOrientation.portrait
          : MirrorOrientation.landscape,
    );
    unawaited(
      _queueMediaRuntime(() async {
        try {
          await _ensureMediaRuntimeInternal();
          await _mirrorLifecycle?.selectDisplay(picked.id);
        } catch (error) {
          if (mounted) {
            setState(() => _mirrorStatus = 'Mirror failed: $error');
          }
        }
      }),
    );
  }

  void _sendMirrorCommand(Map<String, Object?> command) {
    final type = command['type'];
    final bounds = _selectedDisplay?.bounds;
    if (bounds != null &&
        (type == 'TOUCH_DOWN' ||
            type == 'TOUCH_MOVE' ||
            type == 'TOUCH_UP')) {
      _sendRemoteCommand({
        ...command,
        'display_bounds': bounds.toJson(),
      });
      return;
    }
    _sendRemoteCommand(command);
  }

  Future<void> _setTabIndex(int index) async {
    if (index < _actionsTab || index > _connectTab) return;

    if (index == _remoteTab || index == _mediaTab || index == _mirrorTab) {
      unawaited(_autoConnectToTrustedPc());
    }

    if (index == _mirrorTab) {
      if (!_isTrusted) {
        setState(() {
          _mirrorStatus = 'Trust this phone first';
          _tabIndex = _connectTab;
        });
        return;
      }

      final displays = await _fetchPcDisplays();
      if (!mounted) return;

      PcDisplay? chosen;
      if (displays.length > 1) {
        chosen = await _showDisplayPickerDialog(
          displays,
          currentDisplayId: _selectedDisplay?.id,
        );
        if (!mounted || chosen == null) return;
      } else if (displays.length == 1) {
        chosen = displays.first;
      }

      final targetOrientation = (chosen?.isPortrait ?? false)
          ? MirrorOrientation.portrait
          : MirrorOrientation.landscape;
      await _mirrorSystemUi.enter(orientation: targetOrientation);
      if (!mounted) return;
      setState(() {
        _availableDisplays = displays;
        _selectedDisplay = chosen;
        _tabIndex = index;
        _mirrorStatus = 'Connecting mirror';
      });
      unawaited(
        _queueMediaRuntime(() async {
          try {
            await _ensureMediaRuntimeInternal();
            await _mirrorLifecycle?.setVisible(true, displayId: chosen?.id);
          } catch (error) {
            if (mounted) {
              setState(() => _mirrorStatus = 'Mirror failed: $error');
            }
          }
        }),
      );
      return;
    }

    if (_tabIndex == _mirrorTab) {
      await _queueMediaRuntime(() async {
        await _mirrorLifecycle?.setVisible(false);
        final engine = _mediaEngine;
        if (engine != null && !engine.state.audioRequested) {
          await _disposeMediaRuntimeInternal(stopService: false);
        }
      });
      await _mirrorSystemUi.exit();
    }
    setState(() => _tabIndex = index);
  }

  Future<Map<String, dynamic>> _getJson(String path,
      {bool authorized = false}) async {
    final client = HttpClient();
    try {
      final request =
          await client.getUrl(_uri(path)).timeout(const Duration(seconds: 5));
      if (authorized) {
        request.headers.add('X-Device-Id', _deviceId);
        request.headers.add('X-Device-Token', _deviceToken);
      }
      final response =
          await request.close().timeout(const Duration(seconds: 8));
      return _readJson(response);
    } finally {
      client.close(force: true);
    }
  }

  Future<Map<String, dynamic>> _postJson(
    String path,
    Map<String, Object?> body, {
    bool pairing = false,
  }) async {
    final client = HttpClient();
    try {
      final request =
          await client.postUrl(_uri(path)).timeout(const Duration(seconds: 5));
      request.headers.contentType = ContentType.json;
      if (pairing) {
        request.headers
            .add('X-Pairing-Token', _pairingTokenController.text.trim());
      } else if (_isTrusted) {
        request.headers.add('X-Device-Id', _deviceId);
        request.headers.add('X-Device-Token', _deviceToken);
      }
      request.write(jsonEncode(body));
      final response =
          await request.close().timeout(const Duration(seconds: 8));
      return _readJson(response);
    } finally {
      client.close(force: true);
    }
  }

  Future<Map<String, dynamic>> _readJson(HttpClientResponse response) async {
    final text = await response.transform(utf8.decoder).join();
    final decoded = text.isEmpty
        ? <String, dynamic>{}
        : jsonDecode(text) as Map<String, dynamic>;
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(
          decoded['error']?.toString() ?? 'HTTP ${response.statusCode}');
    }
    if (decoded['ok'] == false) {
      throw Exception(decoded['error']?.toString() ?? 'Request failed');
    }
    return decoded;
  }

  Uri _uri(String path) => Uri.parse('${_normalizedBaseUrl()}$path');

  String _normalizedBaseUrl() {
    return _baseUrlController.text.trim().replaceAll(RegExp(r'/+$'), '');
  }

  void _ensureDeviceId() {
    if (_deviceId.isNotEmpty) return;
    final random = Random.secure();
    final suffix = List<int>.generate(8, (_) => random.nextInt(256))
        .map((value) => value.toRadixString(16).padLeft(2, '0'))
        .join();
    setState(() =>
        _deviceId = 'android-${DateTime.now().millisecondsSinceEpoch}-$suffix');
    _saveConfig();
  }

  Future<void> _confirmAndRestartServer() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: _panelColor,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: const BorderSide(color: _panelBorder, width: 1.2),
        ),
        title: const Row(
          children: [
            Icon(Icons.restart_alt_rounded, color: _accentSoft, size: 24),
            SizedBox(width: 10),
            Text(
              'Restart Server PC',
              style: TextStyle(
                color: Colors.white,
                fontSize: 17,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        content: const Text(
          'Apakah Anda yakin ingin me-restart server di PC?\n\nServer akan menutup dan membuka kembali dirinya di sesi desktop agar mirroring berjalan normal.',
          style: TextStyle(color: _mutedText, fontSize: 13, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Tidak', style: TextStyle(color: _mutedText)),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: _accentSoft,
              foregroundColor: _appBackground,
            ),
            child: const Text('Ya', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    try {
      _showSnack('Mengirim perintah restart ke PC...');
      await _postJson('/api/server/restart', {});
      _showSnack('Server PC sedang di-restart, menyambung ulang dalam 3 detik...');
      await Future<void>.delayed(const Duration(seconds: 3));
      await _autoConnectToTrustedPc();
      if (_tabIndex == _mirrorTab) {
        final lifecycle = _mirrorLifecycle;
        if (lifecycle != null) {
          unawaited(_queueMediaRuntime(lifecycle.retry));
        }
      }
    } catch (e) {
      _showSnack('Gagal me-restart server: $e');
    }
  }

  String _validQuickAction(String? value) {
    const ids = {
      'send_file',
      'send_phone_clipboard',
      'pull_clipboard',
      'request_files',
      'open_chrome',
      'lock_pc',
      'sleep_pc',
      'flush_media',
    };
    return ids.contains(value) ? value! : 'send_file';
  }

  @override
  Widget build(BuildContext context) {
    if (_bootstrapping) {
      return _buildBootPage();
    }

    final pages = [
      _buildActionsPage(),
      _buildRemotePage(),
      _buildMediaPage(),
      _buildMirrorPage(),
      _buildConnectPage(),
    ];
    final isMirrorTab = _tabIndex == _mirrorTab;
    final isRemoteTab = _tabIndex == _remoteTab;
    final isImmersiveTab = isRemoteTab || isMirrorTab;

    final currentPage =
        isMirrorTab ? pages[_tabIndex] : SafeArea(child: pages[_tabIndex]);

    return Scaffold(
      resizeToAvoidBottomInset: !isImmersiveTab,
      backgroundColor: isMirrorTab ? Colors.black : null,
      appBar: isImmersiveTab
          ? null
          : AppBar(
              title: const Text('Smart MPC'),
              actions: [
                if (_audioEnabled) ...[
                  _buildAudioControlButton(size: 38),
                  const SizedBox(width: 8),
                ],
                IconButton(
                  icon: const Icon(Icons.restart_alt_rounded, color: _accentSoft, size: 22),
                  tooltip: 'Restart PC Server',
                  onPressed: _confirmAndRestartServer,
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: Center(
                    child: _StateChip(
                      label: _isTrusted ? 'Trusted' : 'Untrusted',
                      active: _isTrusted,
                      connected: _remoteConnected,
                    ),
                  ),
                ),
              ],
            ),
      body: Stack(
        children: [
          Positioned.fill(child: currentPage),
          if (_audioEnabled && isMirrorTab) _buildGlobalAudioControl(),
          if (_isCctvScreenDimmed) _buildCctvDimmedOverlay(),
        ],
      ),
      bottomNavigationBar: isImmersiveTab
          ? null
          : NavigationBar(
              selectedIndex: _tabIndex,
              onDestinationSelected: (index) => unawaited(_setTabIndex(index)),
              destinations: const [
                NavigationDestination(
                    icon: Icon(Icons.bolt_rounded), label: 'Actions'),
                NavigationDestination(
                    icon: Icon(Icons.touch_app_rounded), label: 'Remote'),
                NavigationDestination(
                    icon: Icon(Icons.graphic_eq_rounded), label: 'Media'),
                NavigationDestination(
                    icon: Icon(Icons.screenshot_monitor_rounded),
                    label: 'Mirror'),
                NavigationDestination(
                    icon: Icon(Icons.lan_rounded), label: 'Connect'),
              ],
            ),
    );
  }

  Widget _buildGlobalAudioControl() {
    return Positioned(
      top: 12,
      right: _tabIndex == _mirrorTab ? 180 : 12,
      child: SafeArea(
        child: Material(
          color: Colors.transparent,
          child: _buildAudioControlButton(size: 46, shadow: true),
        ),
      ),
    );
  }

  Widget _buildAudioControlButton({double size = 42, bool shadow = false}) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(7),
        onTap: _showAudioControls,
        child: Container(
          height: size,
          width: size,
          decoration: BoxDecoration(
            color: _successSoft.withValues(alpha: 0.18),
            borderRadius: BorderRadius.circular(7),
            border: Border.all(color: _successSoft, width: 1.2),
            boxShadow: shadow
                ? [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.24),
                      blurRadius: 12,
                    ),
                  ]
                : const [],
          ),
          child: const Icon(
            Icons.graphic_eq_rounded,
            color: _successSoft,
          ),
        ),
      ),
    );
  }

  void _showAudioControls() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            return SafeArea(
              child: Container(
                margin: const EdgeInsets.all(12),
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: _panelColor,
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(color: _panelBorder, width: 1.2),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.graphic_eq_rounded,
                            color: _successSoft),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _audioStatus,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    _buildVolumeSlider(
                      compact: true,
                      onPreview: (value) {
                        _previewPcVolume(value);
                        setSheetState(() {});
                      },
                      onCommit: _commitPcVolume,
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _isTrusted
                                ? () => unawaited(_refreshAudio())
                                : null,
                            icon: const Icon(Icons.sync_rounded),
                            label: const Text('Refresh'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () {
                              Navigator.of(context).pop();
                              unawaited(_stopAudio());
                            },
                            icon: const Icon(Icons.volume_off_rounded),
                            label: const Text('Stop'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildBootPage() {
    return Scaffold(
      backgroundColor: _appBackground,
      body: Center(
        child: Container(
          width: 220,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 26),
          decoration: BoxDecoration(
            color: _panelColor,
            borderRadius: BorderRadius.circular(7),
            border: Border.all(color: _panelBorder, width: 1.2),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(
                height: 34,
                width: 34,
                child: CircularProgressIndicator(
                  strokeWidth: 3,
                  color: _accentSoft,
                ),
              ),
              const SizedBox(height: 18),
              const Text(
                'Smart MPC',
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w800,
                  fontSize: 18,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                _bootstrapStatus,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: _mutedText,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _exitMirrorPage() async {
    await _setTabIndex(_actionsTab);
  }

  Widget _buildConnectPage() {
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        _HeroPanel(
          trusted: _isTrusted,
          pcName: _pcName,
          status: _status,
        ),
        const SizedBox(height: 10),
        _SectionCard(
          title: 'PC Server',
          child: Column(
            children: [
              TextField(
                controller: _baseUrlController,
                decoration: const InputDecoration(
                  labelText: 'PC Address',
                  hintText: 'http://192.168.1.10:8765',
                  prefixIcon: Icon(Icons.dns_rounded),
                ),
                keyboardType: TextInputType.url,
                onSubmitted: (_) => _saveConfig(showStatus: true),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _pairingTokenController,
                decoration: const InputDecoration(
                  labelText: 'Pairing Token',
                  prefixIcon: Icon(Icons.key_rounded),
                ),
                obscureText: true,
                onSubmitted: (_) => _saveConfig(showStatus: true),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _busy ? null : _discoverPcs,
                      icon: const Icon(Icons.radar_rounded),
                      label: const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text('Find PC'),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _busy ? null : _pairWithPc,
                      icon: const Icon(Icons.verified_user_rounded),
                      label: const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text('Trust Phone'),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed:
                          _busy ? null : () => _saveConfig(showStatus: true),
                      icon: const Icon(Icons.save_rounded),
                      label: const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text('Save'),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _SectionCard(
          title: 'Device',
          child: Column(
            children: [
              _InfoRow(label: 'Phone', value: _deviceName),
              _InfoRow(label: 'Device ID', value: _deviceId),
              _InfoRow(label: 'PC ID', value: _pcId),
              _InfoRow(
                  label: 'Device Token',
                  value:
                      _deviceToken.isEmpty ? 'Not trusted' : 'Saved locally'),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: _busy || !_isTrusted ? null : _clearTrust,
                  icon: const Icon(Icons.link_off_rounded),
                  label: const Text('Clear Local Trust'),
                ),
              ),
            ],
          ),
        ),
        if (_discoveredPcs.isNotEmpty) ...[
          const SizedBox(height: 14),
          _SectionCard(
            title: 'Discovered PCs',
            child: Column(
              children: _discoveredPcs
                  .map(
                    (pc) => ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.desktop_windows_rounded),
                      title: Text(pc.name),
                      subtitle: Text(pc.baseUrl),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () {
                        setState(() => _applyDiscoveredPc(pc));
                        _saveConfig(showStatus: true);
                      },
                    ),
                  )
                  .toList(),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildActionsPage() {
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Material(
          color: _panelColor,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(7),
            side: const BorderSide(color: _panelBorder, width: 1.2),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(7),
            onTap: _busy ? null : _openMemoDialog,
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Memo Prioritas',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Icon(Icons.chevron_right_rounded, size: 18, color: _mutedText),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        _SectionCard(
          title: 'Tap Action',
          child: Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  initialValue: _quickAction,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Quick Action',
                    prefixIcon: Icon(Icons.nfc_rounded, size: 18),
                  ),
                  items: const [
                    DropdownMenuItem(
                        value: 'send_file', child: Text('Send file')),
                    DropdownMenuItem(
                        value: 'send_phone_clipboard',
                        child: Text('Send phone clipboard')),
                    DropdownMenuItem(
                        value: 'pull_clipboard',
                        child: Text('Pull PC clipboard')),
                    DropdownMenuItem(
                        value: 'request_files', child: Text('Request PC files')),
                    DropdownMenuItem(
                        value: 'open_chrome', child: Text('Open Chrome')),
                    DropdownMenuItem(value: 'lock_pc', child: Text('Lock PC')),
                    DropdownMenuItem(value: 'sleep_pc', child: Text('Sleep PC')),
                    DropdownMenuItem(
                        value: 'flush_media',
                        child: Text('Flush Antrean Foto/Media')),
                  ],
                  onChanged: _busy ? null : _setQuickAction,
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed: _busy ? null : _runTapAction,
                icon: const Icon(Icons.touch_app_rounded),
                label: const Text('Run'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _SectionCard(
          title: 'Files',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed:
                          _busy || !_isTrusted ? null : _pickAndUploadFiles,
                      icon: const Icon(Icons.upload_file_rounded),
                      label: const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text('Send File'),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _busy ? null : _openCameraCapture,
                      icon: const Icon(Icons.camera_alt_rounded),
                      label: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(_queuedMediaCount > 0
                            ? 'Camera (${_queuedMediaCount})'
                            : 'Camera'),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _busy || !_isTrusted ? null : _loadRequestFiles,
                      icon: const Icon(Icons.folder_copy_rounded),
                      label: const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text('Request'),
                      ),
                    ),
                  ),
                ],
              ),
              if (_queuedMediaCount > 0) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: _warningSoft.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: _warningSoft.withValues(alpha: 0.3)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.archive_rounded, size: 18, color: _warningSoft),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _queuedMediaCount.toString() +
                              ' media di antrean HP (' +
                              (_remoteConnected ? 'siap kirim' : 'menunggu PC on') +
                              ')',
                          style: const TextStyle(
                              fontSize: 12,
                              color: _warningSoft,
                              fontWeight: FontWeight.w500),
                        ),
                      ),
                      TextButton(
                        onPressed: _isFlushingMedia
                            ? null
                            : () async {
                                if (!_remoteConnected) {
                                  await _autoConnectToTrustedPc(forceDiscovery: true);
                                }
                                await _flushQueuedMedia();
                              },
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: Text(
                          _isFlushingMedia ? 'Mengirim...' : 'Kirim Sekarang',
                          style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: _accentSoft),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 8),
              if (_fileTransferStatus.isNotEmpty) ...[
                _FileTransferIndicator(
                  status: _fileTransferStatus,
                  progress: _fileTransferProgress,
                  active: _fileTransferActive,
                ),
                const SizedBox(height: 8),
              ],
              if (_requestFiles.isEmpty)
                const Text('No PC files loaded',
                    style: TextStyle(color: _mutedText, fontSize: 12.5))
              else
                for (final file in _requestFiles)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.insert_drive_file_rounded),
                    title: Text(file.name),
                    subtitle: Text(_formatBytes(file.bytes)),
                    trailing: IconButton(
                      tooltip: 'Download',
                      onPressed:
                          _busy ? null : () => _downloadRequestFile(file),
                      icon: const Icon(Icons.download_rounded),
                    ),
                  ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _SectionCard(
          title: 'Kamera HP & CCTV',
          child: _buildCameraStreamingCardContent(),
        ),
        const SizedBox(height: 10),
        _SectionCard(
          title: 'Clipboard',
          child: Column(
            children: [
              TextField(
                controller: _clipboardController,
                decoration: const InputDecoration(
                  labelText: 'Clipboard Text',
                  prefixIcon: Icon(Icons.content_paste_rounded, size: 18),
                ),
                minLines: 1,
                maxLines: 4,
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _busy ? null : _readPhoneClipboard,
                      icon: const Icon(Icons.phone_android_rounded),
                      label: const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text('Read'),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _busy ? null : _sendClipboard,
                      icon: const Icon(Icons.send_rounded),
                      label: const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text('Send'),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _busy || !_isTrusted ? null : _pullPcClipboard,
                      icon: const Icon(Icons.download_rounded),
                      label: const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text('Pull'),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _SectionCard(
          title: 'URL',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _urlController,
                      decoration: const InputDecoration(
                        labelText: 'URL',
                        prefixIcon: Icon(Icons.public_rounded, size: 18),
                      ),
                      keyboardType: TextInputType.url,
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: _busy ? null : _sendUrl,
                    icon: const Icon(Icons.open_in_browser_rounded),
                    label: const Text('Kirim'),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Expanded(
                    child: Text(
                      'Buka otomatis di Chrome PC (Profil Default)',
                      style: TextStyle(fontSize: 12, color: _mutedText),
                    ),
                  ),
                  Switch(
                    value: _autoLaunchChrome,
                    activeThumbColor: _accentSoft,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    onChanged: (val) => setState(() => _autoLaunchChrome = val),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _SectionCard(
          title: 'Tautan dari PC' + (_incomingLinks.any((l) => !l.opened) ? ' (${_incomingLinks.where((l) => !l.opened).length} Baru)' : ''),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_incomingLinks.isEmpty)
                const Text(
                  'Belum ada tautan yang diterima dari PC',
                  style: TextStyle(color: _mutedText, fontSize: 13),
                )
              else ...[
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Total ${_incomingLinks.length} tautan tersimpan',
                      style: const TextStyle(color: _mutedText, fontSize: 12),
                    ),
                    TextButton.icon(
                      onPressed: _clearAllIncomingLinks,
                      icon: const Icon(Icons.clear_all_rounded, size: 16, color: _dangerSoft),
                      label: const Text('Hapus Semua', style: TextStyle(color: _dangerSoft, fontSize: 12)),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                for (final item in _incomingLinks) ...[
                  Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: item.opened ? _panelColor : _fieldFill,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: item.opened ? _panelBorder : _accentSoft.withValues(alpha: 0.5),
                        width: item.opened ? 1 : 1.2,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: item.opened
                                    ? Colors.white10
                                    : _accentSoft.withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(
                                  color: item.opened
                                      ? _panelBorder
                                      : _accentSoft.withValues(alpha: 0.4),
                                ),
                              ),
                              child: Text(
                                item.opened ? 'Dibaca' : 'Baru',
                                style: TextStyle(
                                  color: item.opened ? _mutedText : _accentSoft,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              _formatIncomingTimestamp(item.timestamp),
                              style: const TextStyle(color: _mutedText, fontSize: 11),
                            ),
                            const Spacer(),
                            IconButton(
                              onPressed: () => _deleteIncomingLink(item.id),
                              icon: const Icon(Icons.delete_outline_rounded, size: 18, color: _mutedText),
                              tooltip: 'Hapus tautan',
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        SelectableText(
                          item.url,
                          style: TextStyle(
                            color: item.opened ? _mutedText : Colors.white,
                            fontSize: 13,
                            fontWeight: item.opened ? FontWeight.normal : FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            OutlinedButton.icon(
                              onPressed: () {
                                Clipboard.setData(ClipboardData(text: item.url));
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text('Tautan disalin ke clipboard'),
                                    duration: Duration(seconds: 1),
                                  ),
                                );
                              },
                              icon: const Icon(Icons.copy_rounded, size: 14),
                              label: const Text('Salin', style: TextStyle(fontSize: 12)),
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                            ),
                            const SizedBox(width: 8),
                            FilledButton.icon(
                              onPressed: () {
                                _markLinkAsOpened(item.id);
                                _openUrlInBrowser(item.url);
                              },
                              icon: const Icon(Icons.open_in_browser_rounded, size: 14),
                              label: const Text('Buka', style: TextStyle(fontSize: 12)),
                              style: FilledButton.styleFrom(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
        const SizedBox(height: 10),
        _SectionCard(
          title: 'PC Commands',
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _CommandButton(
                  label: 'Inbox',
                  icon: Icons.inventory_2_rounded,
                  onTap: () => _sendCommand('open_inbox'),
                  busy: _busy,
                  trusted: _isTrusted),
              _CommandButton(
                  label: 'Outbox',
                  icon: Icons.folder_copy_rounded,
                  onTap: () => _sendCommand('open_outbox'),
                  busy: _busy,
                  trusted: _isTrusted),
              _CommandButton(
                  label: 'Chrome',
                  icon: Icons.language_rounded,
                  onTap: () => _sendCommand('open_chrome'),
                  busy: _busy,
                  trusted: _isTrusted),
              _CommandButton(
                  label: 'Lock',
                  icon: Icons.lock_rounded,
                  onTap: () => _sendCommand('lock_pc'),
                  busy: _busy,
                  trusted: _isTrusted),
              _CommandButton(
                  label: 'Sleep',
                  icon: Icons.bedtime_rounded,
                  onTap: () => _sendCommand('sleep_pc'),
                  busy: _busy,
                  trusted: _isTrusted),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _SectionCard(
          title: 'Monitor Profiles',
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: _CommandButton(
                        label: 'Utama',
                        icon: Icons.looks_one_rounded,
                        onTap: () => _sendCommand('monitor_profile_1'),
                        busy: _busy,
                        trusted: _isTrusted),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _CommandButton(
                        label: 'Utama + Vertikal',
                        icon: Icons.looks_two_rounded,
                        onTap: () => _sendCommand('monitor_profile_2'),
                        busy: _busy,
                        trusted: _isTrusted),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: _CommandButton(
                        label: 'Utama + Landscape',
                        icon: Icons.looks_3_rounded,
                        onTap: () => _sendCommand('monitor_profile_3'),
                        busy: _busy,
                        trusted: _isTrusted),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _CommandButton(
                        label: 'Semua',
                        icon: Icons.looks_4_rounded,
                        onTap: () => _sendCommand('monitor_profile_4'),
                        busy: _busy,
                        trusted: _isTrusted),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: _CommandButton(
                        label: 'Hanya Vertikal',
                        icon: Icons.looks_5_rounded,
                        onTap: () => _sendCommand('monitor_profile_5'),
                        busy: _busy,
                        trusted: _isTrusted),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _CommandButton(
                        label: 'Hanya Landscape',
                        icon: Icons.looks_6_rounded,
                        onTap: () => _sendCommand('monitor_profile_6'),
                        busy: _busy,
                        trusted: _isTrusted),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildRemotePage() {
    return GestureDetector(
      onTap: () => FocusScope.of(context).unfocus(),
      behavior: HitTestBehavior.translucent,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Column(
          children: [
            Row(
              children: [
                Tooltip(
                  message: 'Back to Actions',
                  child: IconButton.filledTonal(
                    visualDensity: VisualDensity.compact,
                    onPressed: () => unawaited(_setTabIndex(_actionsTab)),
                    icon: const Icon(Icons.arrow_back_rounded),
                  ),
                ),
                const Spacer(),
                Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (_audioEnabled) _buildAudioControlButton(size: 38),
                    Icon(
                      _remoteConnected ? Icons.wifi : Icons.wifi_off,
                      color: _remoteConnected ? _successSoft : _dangerSoft,
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _remoteStatus,
                    style: TextStyle(
                      color: _remoteConnected ? _successSoft : _mutedText,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            TextField(
              controller: _liveTextController,
              decoration: _remoteInputDecoration(
                'Live Type to PC...',
                suffixIcon: IconButton(
                  icon: const Icon(Icons.clear, color: Colors.grey, size: 20),
                  onPressed: () {
                    _liveTextController.clear();
                    _lastLiveText = '';
                    FocusManager.instance.primaryFocus?.unfocus();
                  },
                ),
              ),
              style: const TextStyle(color: Colors.white),
              textInputAction: TextInputAction.send,
              onChanged: _onLiveTextChanged,
              onSubmitted: (_) => _sendRemoteCommand({
                'type': 'SPECIAL_KEY',
                'key': 'enter',
              }),
            ),
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, constraints) {
                final buttonWidth =
                    ((constraints.maxWidth - 24) / 4).clamp(64.0, 76.0);
                return SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _remoteSpecialKeyButton(
                          'Alt+Tab', Icons.compare_arrows_rounded, 'alttab',
                          width: buttonWidth),
                      _remoteSpecialKeyButton(
                          'Enter', Icons.keyboard_return_rounded, 'enter',
                          width: buttonWidth),
                      _remoteSpecialKeyButton(
                          'Left', Icons.keyboard_arrow_left_rounded, 'left',
                          width: buttonWidth),
                      _remoteSpecialKeyButton(
                          'Right', Icons.keyboard_arrow_right_rounded, 'right',
                          width: buttonWidth),
                      _remoteSpecialKeyButton(
                          'Up', Icons.keyboard_arrow_up_rounded, 'up',
                          width: buttonWidth),
                      _remoteSpecialKeyButton(
                          'Down', Icons.keyboard_arrow_down_rounded, 'down',
                          width: buttonWidth),
                      _remoteSpecialKeyButton(
                          'Bksp', Icons.backspace_rounded, 'backspace',
                          width: buttonWidth),
                      _remoteSpecialKeyButton(
                          'Refresh', Icons.refresh_rounded, 'f5',
                          width: buttonWidth),
                      _remoteSpecialKeyButton(
                          'Copy', Icons.content_copy_rounded, 'copy',
                          width: buttonWidth),
                      _remoteSpecialKeyButton(
                          'Paste', Icons.content_paste_rounded, 'paste',
                          width: buttonWidth),
                    ],
                  ),
                );
              },
            ),
            const SizedBox(height: 16),
            GestureDetector(
              onLongPressStart: (_) => _startVoiceUi(),
              onLongPressEnd: (_) => _stopVoiceUi(),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                height: 120,
                width: double.infinity,
                decoration: BoxDecoration(
                  color: _voiceListening
                      ? _dangerSoft.withValues(alpha: 0.9)
                      : _panelColor,
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(
                    color: _voiceListening ? _dangerSoft : _panelBorder,
                    width: 1.2,
                  ),
                  boxShadow: _voiceListening
                      ? [
                          BoxShadow(
                            color: _dangerSoft.withValues(alpha: 0.24),
                            blurRadius: 12,
                          )
                        ]
                      : [],
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.mic_rounded,
                      size: 40,
                      color: _voiceListening ? Colors.white : _accentSoft,
                    ),
                    const SizedBox(width: 12),
                    Text(
                      _voiceListening
                          ? 'Listening... (Release to Stop)'
                          : 'Hold for Voice Command',
                      style: TextStyle(
                        color: _voiceListening ? Colors.white : Colors.white70,
                        fontWeight: FontWeight.w700,
                        fontSize: 16,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),
            Expanded(
              child: Stack(
                children: [
                  Positioned.fill(
                    child: Listener(
                      onPointerDown: _onTrackpadPointerDown,
                      onPointerMove: _onTrackpadPointerMove,
                      onPointerUp: _onTrackpadPointerUp,
                      onPointerCancel: _onTrackpadPointerUp,
                      child: Container(
                        width: double.infinity,
                        decoration: BoxDecoration(
                          color: _fieldFill,
                          borderRadius: BorderRadius.circular(7),
                          border: Border.all(
                            color: _panelBorder,
                            width: 1.2,
                          ),
                        ),
                        child: const Center(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.touch_app_rounded,
                                color: Colors.white24,
                                size: 48,
                              ),
                              SizedBox(height: 12),
                              Text(
                                'TOUCHPAD',
                                style: TextStyle(
                                  color: Colors.white30,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0,
                                ),
                              ),
                              SizedBox(height: 4),
                              Text(
                                'Tap - 2-Finger Tap - 2-Finger Swipe',
                                style: TextStyle(
                                  color: Colors.white24,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 14,
                    bottom: 14,
                    child: Listener(
                      onPointerDown: _startTrackpadDragHold,
                      onPointerUp: _stopTrackpadDragHold,
                      onPointerCancel: _stopTrackpadDragHold,
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 120),
                        height: 54,
                        width: 54,
                        decoration: BoxDecoration(
                          color: _trackpadDragging
                              ? _accentSoft.withValues(alpha: 0.22)
                              : _panelColor.withValues(alpha: 0.92),
                          borderRadius: BorderRadius.circular(7),
                          border: Border.all(
                            color:
                                _trackpadDragging ? _accentSoft : _panelBorder,
                            width: 1.2,
                          ),
                          boxShadow: _trackpadDragging
                              ? [
                                  BoxShadow(
                                    color: _accentSoft.withValues(alpha: 0.18),
                                    blurRadius: 10,
                                  )
                                ]
                              : const [],
                        ),
                        child: Icon(
                          Icons.back_hand_rounded,
                          color:
                              _trackpadDragging ? _accentSoft : Colors.white54,
                          size: 26,
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 76,
                    bottom: 19,
                    child: IgnorePointer(
                      child: AnimatedOpacity(
                        opacity: _trackpadDragging ? 1 : 0.58,
                        duration: const Duration(milliseconds: 120),
                        child: Text(
                          _trackpadDragging ? 'Dragging' : 'Hold to drag',
                          style: TextStyle(
                            color: _trackpadDragging
                                ? _accentSoft
                                : Colors.white38,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
          ],
        ),
      ),
    );
  }

  Widget _buildMediaPage() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _SectionCard(
          title: 'PC Audio',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    _isTrusted ? Icons.verified_rounded : Icons.wifi_off,
                    color: _isTrusted ? _successSoft : _dangerSoft,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _isTrusted ? 'Trusted PC ready' : 'Trust a PC first',
                      style: TextStyle(
                        color: _isTrusted ? _successSoft : _mutedText,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton.filledTonal(
                    tooltip: 'Refresh connection',
                    onPressed: () => unawaited(
                        _autoConnectToTrustedPc(forceDiscovery: true)),
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                _audioStatus,
                style: const TextStyle(color: _mutedText),
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _isTrusted ? _toggleAudio : null,
                  style: FilledButton.styleFrom(
                    backgroundColor: _audioEnabled ? _successSoft : _fieldFill,
                    foregroundColor: _audioEnabled ? Colors.black : _accentSoft,
                    disabledBackgroundColor: _fieldFill.withValues(alpha: 0.72),
                    disabledForegroundColor: _mutedText,
                    side: BorderSide(
                      color: _audioEnabled ? _successSoft : _panelBorder,
                      width: 1.2,
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(7),
                    ),
                  ),
                  icon: Icon(_audioEnabled
                      ? Icons.volume_off_rounded
                      : Icons.speaker_group_rounded),
                  label: Text(_audioEnabled
                      ? 'Stop PC Audio'
                      : 'Start PC Audio Stream'),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _SectionCard(
          title: 'Media Controls',
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: _MediaControlButton(
                      label: 'Previous',
                      icon: Icons.skip_previous_rounded,
                      enabled: _remoteConnected,
                      onTap: () => _sendMediaAction('previous'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: _MediaControlButton(
                      label: 'Play / Pause',
                      icon: Icons.play_arrow_rounded,
                      enabled: _remoteConnected,
                      prominent: true,
                      onTap: () => _sendMediaAction('playpause'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _MediaControlButton(
                      label: 'Next',
                      icon: Icons.skip_next_rounded,
                      enabled: _remoteConnected,
                      onTap: () => _sendMediaAction('next'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: _MediaControlButton(
                      label: 'Stop',
                      icon: Icons.stop_rounded,
                      enabled: _remoteConnected,
                      onTap: () => _sendMediaAction('stop'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _MediaControlButton(
                      label: 'Mute',
                      icon: Icons.volume_off_rounded,
                      enabled: _remoteConnected,
                      onTap: () => _sendMediaAction('mute'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              _buildVolumeSlider(),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildVolumeSlider({
    bool compact = false,
    ValueChanged<double>? onPreview,
    ValueChanged<double>? onCommit,
  }) {
    final enabled = _remoteConnected;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 10 : 12,
        vertical: compact ? 10 : 12,
      ),
      decoration: BoxDecoration(
        color: _fieldFill,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: _panelBorder, width: 1.2),
      ),
      child: Row(
        children: [
          Icon(
            _pcVolumeLevel <= 0
                ? Icons.volume_off_rounded
                : _pcVolumeLevel < 50
                    ? Icons.volume_down_rounded
                    : Icons.volume_up_rounded,
            color: enabled ? _accentSoft : _mutedText,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Slider(
              min: 0,
              max: 100,
              divisions: 50,
              value: _pcVolumeLevel,
              onChanged: enabled ? (onPreview ?? _previewPcVolume) : null,
              onChangeEnd: enabled ? (onCommit ?? _commitPcVolume) : null,
            ),
          ),
          SizedBox(
            width: 42,
            child: Text(
              '${_pcVolumeLevel.round()}%',
              textAlign: TextAlign.right,
              style: TextStyle(
                color: enabled ? Colors.white : _mutedText,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }

  InputDecoration _remoteInputDecoration(String label, {Widget? suffixIcon}) {
    return InputDecoration(
      suffixIcon: suffixIcon,
      labelText: label,
      labelStyle: const TextStyle(color: _mutedText),
      filled: true,
      fillColor: _fieldFill,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(7),
        borderSide: const BorderSide(color: _panelBorder),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(7),
        borderSide: const BorderSide(color: _panelBorder),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(7),
        borderSide: const BorderSide(color: _accentSoft, width: 1.4),
      ),
    );
  }

  Widget _remoteSpecialKeyButton(String label, IconData icon, String keyId,
      {double width = 76}) {
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: SizedBox(
        height: 54,
        width: width,
        child: ElevatedButton(
          onPressed: () => _sendRemoteCommand({
            'type': 'SPECIAL_KEY',
            'key': keyId,
          }),
          style: ElevatedButton.styleFrom(
            padding: const EdgeInsets.all(4),
            backgroundColor: _panelColor,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(7),
            ),
            side: const BorderSide(color: _panelBorder),
            elevation: 0,
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 22, color: _accentSoft),
              const SizedBox(height: 2),
              Text(
                label,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 10,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMirrorPage() {
    final renderer = _videoRenderer;
    if (renderer == null) {
      return ColoredBox(
        color: Colors.black,
        child: Stack(
          children: [
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const CircularProgressIndicator(color: Color(0xFFEF4444)),
                  const SizedBox(height: 16),
                  Text(
                    _mirrorStatus,
                    style: const TextStyle(color: Colors.white70),
                  ),
                ],
              ),
            ),
            Positioned(
              top: 20,
              left: 20,
              child: SafeArea(
                child: DecoratedBox(
                  decoration: const BoxDecoration(
                    color: Colors.black54,
                    shape: BoxShape.circle,
                  ),
                  child: IconButton(
                    icon: const Icon(Icons.arrow_back, color: Colors.white),
                    onPressed: () => unawaited(_exitMirrorPage()),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    return WebRtcMirrorView(
      renderer: renderer.renderer,
      renderState: _videoRenderState,
      mediaState: _mediaState,
      selectedDisplay: _selectedDisplay,
      displayCount: _availableDisplays.length,
      onSwitchDisplay: _availableDisplays.length > 1
          ? () => unawaited(_switchMirrorDisplay())
          : null,
      onExit: () => unawaited(_exitMirrorPage()),
      onRestartServer: _confirmAndRestartServer,
      onRetry: () {
        final lifecycle = _mirrorLifecycle;
        if (lifecycle != null) {
          unawaited(_queueMediaRuntime(lifecycle.retry));
        }
      },
      onSendCommand: _sendMirrorCommand,
    );
  }
}

class _DiscoveredPc {
  const _DiscoveredPc({
    required this.name,
    required this.baseUrl,
    required this.pcId,
    required this.host,
  });

  final String name;
  final String baseUrl;
  final String pcId;
  final String host;

  static _DiscoveredPc? tryParse(Datagram datagram) {
    final text = utf8.decode(datagram.data, allowMalformed: true).trim();
    if (text.isEmpty) return null;

    final payload = _decodePayload(text);
    if (payload == null) return null;

    final type = payload['type']?.toString() ?? '';
    if (type != 'SMART_MPC_SERVER' && type != 'MOBILEPC_SERVER') return null;

    final baseUrls = (payload['base_urls'] as List<dynamic>? ?? [])
        .map((value) => value.toString())
        .where((value) => value.startsWith('http://'))
        .toList();
    final port = int.tryParse(payload['port']?.toString() ?? '') ?? 8765;
    final fallbackUrl = 'http://${datagram.address.address}:$port';
    final matchingUrl = _matchingBaseUrl(baseUrls, datagram.address.address);
    final baseUrl =
        matchingUrl ?? (baseUrls.isEmpty ? fallbackUrl : baseUrls.first);
    final pcName = payload['pc_name']?.toString().trim() ?? '';

    return _DiscoveredPc(
      name: pcName.isEmpty ? datagram.address.address : pcName,
      baseUrl: baseUrl,
      pcId: payload['pc_id']?.toString() ?? '',
      host: datagram.address.address,
    );
  }

  static Map<String, dynamic>? _decodePayload(String text) {
    try {
      if (text.startsWith('{')) {
        return jsonDecode(text) as Map<String, dynamic>;
      }
      if (text.startsWith('MOBILEPC_SERVER') ||
          text.startsWith('SMART_MPC_SERVER')) {
        final jsonStart = text.indexOf('{');
        if (jsonStart >= 0) {
          return jsonDecode(text.substring(jsonStart)) as Map<String, dynamic>;
        }
        return {
          'type': text.startsWith('SMART_MPC_SERVER')
              ? 'SMART_MPC_SERVER'
              : 'MOBILEPC_SERVER',
        };
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  static String? _matchingBaseUrl(List<String> urls, String host) {
    for (final url in urls) {
      if (Uri.tryParse(url)?.host == host) return url;
    }
    return null;
  }
}

class _PcRequestFile {
  const _PcRequestFile({
    required this.name,
    required this.bytes,
  });

  final String name;
  final int bytes;

  factory _PcRequestFile.fromJson(Map<String, dynamic> json) {
    return _PcRequestFile(
      name: json['name']?.toString() ?? 'file',
      bytes: int.tryParse(json['bytes']?.toString() ?? '') ?? 0,
    );
  }
}

class _FileTransferIndicator extends StatelessWidget {
  const _FileTransferIndicator({
    required this.status,
    required this.progress,
    required this.active,
  });

  final String status;
  final double? progress;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final isError = status.toLowerCase().contains('failed') ||
        status.toLowerCase().contains('cancelled');
    final color = isError
        ? _dangerSoft
        : active
            ? _accentSoft
            : _successSoft;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _fieldFill,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: color.withValues(alpha: 0.5), width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isError
                    ? Icons.error_outline_rounded
                    : active
                        ? Icons.cloud_upload_rounded
                        : Icons.check_circle_outline_rounded,
                color: color,
                size: 18,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  status,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: color,
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                  ),
                ),
              ),
            ],
          ),
          if (active || progress != null) ...[
            const SizedBox(height: 10),
            LinearProgressIndicator(
              value: progress,
              minHeight: 5,
              backgroundColor: Colors.white10,
              color: color,
            ),
          ],
        ],
      ),
    );
  }
}

class _MediaControlButton extends StatelessWidget {
  const _MediaControlButton({
    required this.label,
    required this.icon,
    required this.enabled,
    required this.onTap,
    this.prominent = false,
  });

  final String label;
  final IconData icon;
  final bool enabled;
  final VoidCallback onTap;
  final bool prominent;

  @override
  Widget build(BuildContext context) {
    return FilledButton.tonal(
      onPressed: enabled ? onTap : null,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: prominent ? 28 : 22),
          const SizedBox(height: 4),
          Text(
            label,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
          ),
        ],
      ),
      style: FilledButton.styleFrom(
        minimumSize: Size.fromHeight(prominent ? 76 : 64),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
        backgroundColor:
            prominent ? _accentSoft.withValues(alpha: 0.18) : _fieldFill,
        foregroundColor: prominent ? Colors.white : _accentSoft,
        disabledBackgroundColor: _fieldFill.withValues(alpha: 0.72),
        disabledForegroundColor: _mutedText,
        side: BorderSide(
          color: prominent ? _accentSoft : _panelBorder,
          width: 1.2,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
      ),
    );
  }
}

class _CommandButton extends StatelessWidget {
  const _CommandButton({
    required this.label,
    required this.icon,
    required this.onTap,
    required this.busy,
    required this.trusted,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool busy;
  final bool trusted;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      onPressed: busy || !trusted ? null : onTap,
      icon: Icon(icon),
      label: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(label),
      ),
    );
  }
}

String _formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(1)} KB';
  final mb = kb / 1024;
  if (mb < 1024) return '${mb.toStringAsFixed(1)} MB';
  return '${(mb / 1024).toStringAsFixed(1)} GB';
}

class _HeroPanel extends StatelessWidget {
  const _HeroPanel({
    required this.trusted,
    required this.pcName,
    required this.status,
  });

  final bool trusted;
  final String pcName;
  final String status;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(7),
        color: _panelColor,
        border: Border.all(color: _panelBorder, width: 1.2),
      ),
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                height: 44,
                width: 44,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(7),
                  color: _accentSoft.withValues(alpha: 0.12),
                ),
                child: const Icon(Icons.devices_rounded, color: _accentSoft),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      trusted ? 'Ready for PC actions' : 'Connect to your PC',
                      style: Theme.of(context)
                          .textTheme
                          .titleMedium
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      pcName.isEmpty ? 'Local Wi-Fi connection' : pcName,
                      style: const TextStyle(color: _mutedText),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(status, style: const TextStyle(color: _mutedText)),
        ],
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(7),
        color: _panelColor,
        border: Border.all(color: _panelBorder, width: 1.2),
      ),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.w800,
                ),
          ),
          const SizedBox(height: 6),
          const Divider(height: 1, color: _panelBorder),
          const SizedBox(height: 9),
          child,
        ],
      ),
    );
  }
}

class _StateChip extends StatelessWidget {
  const _StateChip({
    required this.label,
    required this.active,
    this.connected = false,
  });

  final String label;
  final bool active;
  final bool connected;

  @override
  Widget build(BuildContext context) {
    final color = active ? _successSoft : _warningSoft;
    final dotColor = connected ? const Color(0xFF4CAF50) : const Color(0xFFE53935);
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        color: color.withValues(alpha: 0.1),
        border: Border.all(color: color.withValues(alpha: 0.72)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: dotColor,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style:
                TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 104,
            child: Text(label, style: const TextStyle(color: _mutedText)),
          ),
          Expanded(child: SelectableText(value.isEmpty ? '-' : value)),
        ],
      ),
    );
  }
}


class _IncomingLink {
  const _IncomingLink({
    required this.id,
    required this.url,
    required this.timestamp,
    this.opened = false,
  });

  final String id;
  final String url;
  final int timestamp;
  final bool opened;

  _IncomingLink copyWith({
    String? id,
    String? url,
    int? timestamp,
    bool? opened,
  }) {
    return _IncomingLink(
      id: id ?? this.id,
      url: url ?? this.url,
      timestamp: timestamp ?? this.timestamp,
      opened: opened ?? this.opened,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'url': url,
    'timestamp': timestamp,
    'opened': opened,
  };

  factory _IncomingLink.fromJson(Map<String, dynamic> json) {
    return _IncomingLink(
      id: json['id']?.toString() ?? '',
      url: json['url']?.toString() ?? '',
      timestamp: (json['timestamp'] as num?)?.toInt() ?? 0,
      opened: json['opened'] == true,
    );
  }
}

String _formatIncomingTimestamp(int millis) {
  if (millis <= 0) return '';
  final dt = DateTime.fromMillisecondsSinceEpoch(millis);
  final now = DateTime.now();
  final padH = dt.hour.toString().padLeft(2, '0');
  final padM = dt.minute.toString().padLeft(2, '0');
  final timeStr = '$padH:$padM';
  if (dt.year == now.year && dt.month == now.month && dt.day == now.day) {
    return 'Hari ini, $timeStr';
  }
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun',
    'Jul', 'Agu', 'Sep', 'Okt', 'Nov', 'Des'
  ];
  return '${dt.day} ${months[dt.month - 1]}, $timeStr';
}
