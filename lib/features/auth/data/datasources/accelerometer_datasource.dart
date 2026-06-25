import 'dart:async';
import 'dart:math';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:sensors_plus/sensors_plus.dart';
import 'package:permission_handler/permission_handler.dart';
import '../../domain/entities/step_data.dart';
import '../../domain/entities/fall_event.dart';

abstract class AccelerometerDataSource {
  Stream<StepData> get stepStream;
  Stream<FallEvent> get fallStream;
  Future<void> startCounting();
  Future<void> stopCounting();
  Future<bool> requestPermissions();
  void confirmFallResolved();
}

class AccelerometerDataSourceImpl implements AccelerometerDataSource {
  final FlutterTts _tts = FlutterTts();
  StreamController<StepData>? _stepController;
  StreamController<FallEvent>? _fallController;
  StreamSubscription<UserAccelerometerEvent>? _subscription;

  DateTime _lastStepTime = DateTime.now();
  int _stepCount = 0;

  DateTime? _lastWalkTime;
  DateTime? _lastRunTime;

  ActivityType? _lastAnnouncedActivity;

  bool _isFallPending = false;
  Timer? _fallTimer;

  bool _ttsInitialized = false;

  @override
  Stream<StepData> get stepStream {
    _stepController ??= StreamController<StepData>.broadcast();
    return _stepController!.stream;
  }

  @override
  Stream<FallEvent> get fallStream {
    _fallController ??= StreamController<FallEvent>.broadcast();
    return _fallController!.stream;
  }

  @override
  Future<bool> requestPermissions() async {
    final activityStatus = await Permission.activityRecognition.request();
    final sensorsStatus = await Permission.sensors.request();
    return activityStatus.isGranted && sensorsStatus.isGranted;
  }

  @override
  Future<void> startCounting() async {
    if (!_ttsInitialized) {
      await _tts.setLanguage("es-ES");
      await _tts.setSpeechRate(0.5);
      _ttsInitialized = true;
    }

    await _tts.speak("Iniciando monitoreo de actividad");

    _subscription = userAccelerometerEventStream().listen(_processReading);
  }

  @override
  Future<void> stopCounting() async {
    await _subscription?.cancel();
    _subscription = null;
    _fallTimer?.cancel();
    _fallTimer = null;
    _isFallPending = false;
    _lastAnnouncedActivity = null;
    _lastWalkTime = null;
    _lastRunTime = null;
  }

  void _processReading(UserAccelerometerEvent event) {
    final magnitude = sqrt(
      event.x * event.x + event.y * event.y + event.z * event.z,
    );

    final now = DateTime.now();

    if (magnitude > 35.0 && !_isFallPending) {
      _handleFallDetection();
    }

    if (magnitude > 17.0) {
      _lastRunTime = now;
    }

    if (magnitude > 11.0) {
      _lastWalkTime = now;

      if (now.difference(_lastStepTime).inMilliseconds > 300) {
        _stepCount++;
        _lastStepTime = now;
      }
    }

    ActivityType activity;
    if (_lastRunTime != null && now.difference(_lastRunTime!).inSeconds < 3) {
      activity = ActivityType.running;
    } else if (_lastWalkTime != null &&
        now.difference(_lastWalkTime!).inSeconds < 3) {
      activity = ActivityType.walking;
    } else {
      activity = ActivityType.stationary;
    }

    _announceActivity(activity);

    _stepController?.add(StepData(
      stepCount: _stepCount,
      activityType: activity,
      magnitude: magnitude,
    ));
  }

  void _handleFallDetection() {
    _isFallPending = true;

    _tts.speak("Te encuentras bien");
    _fallController?.add(const FallEvent(status: FallStatus.detected));

    _fallTimer?.cancel();
    _fallTimer = Timer(const Duration(seconds: 15), () {
      if (_isFallPending) {
        _tts.speak("Confirmanos que te encuentras bien por favor");
        _fallController?.add(
          const FallEvent(status: FallStatus.confirmationRequired),
        );
      }
    });
  }

  @override
  void confirmFallResolved() {
    _fallTimer?.cancel();
    _fallTimer = null;
    _isFallPending = false;

    _tts.speak("Me alegra que te encuentres bien");
    _fallController?.add(const FallEvent(status: FallStatus.resolved));
  }

  void _announceActivity(ActivityType type) async {
    if (_isFallPending) return;
    if (type == _lastAnnouncedActivity) return;
    _lastAnnouncedActivity = type;

    switch (type) {
      case ActivityType.stationary:
        await _tts.speak("Te has detenido");
        break;
      case ActivityType.walking:
        await _tts.speak("Estas caminando");
        break;
      case ActivityType.running:
        await _tts.speak("Estas corriendo");
        break;
    }
  }
}
