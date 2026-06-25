import 'package:flutter/material.dart' hide Route;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'dart:async';
import 'features/auth/data/datasources/biometric_datasource.dart';
import 'features/auth/domain/usecases/authenticate_user.dart';
import 'features/auth/presentation/bloc/auth_bloc.dart';
import 'features/auth/presentation/pages/login_page.dart';
import 'features/auth/data/datasources/accelerometer_datasource.dart';
import 'features/auth/domain/entities/step_data.dart';
import 'features/auth/domain/entities/fall_event.dart';
import 'features/tracking/data/datasources/gps_datasource.dart';
import 'features/tracking/domain/entities/location_point.dart';

const Color _greenPrimary = Color(0xFF2E7D32);
const Color _greenLight = Color(0xFF4CAF50);
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const FitnessApp());
}

class FitnessApp extends StatelessWidget {
  const FitnessApp({super.key});

  @override
  Widget build(BuildContext context) {
    final biometricDataSource = BiometricDataSourceImpl();
    final authenticateUser = AuthenticateUser(biometricDataSource);

    return MaterialApp(
      title: 'Fitness Tracker',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: _greenPrimary,
          primary: _greenPrimary,
          secondary: _greenLight,
        ),
        useMaterial3: true,
      ),
      home: BlocProvider(
        create: (_) => AuthBloc(authenticateUser),
        child: const AuthWrapper(),
      ),
    );
  }
}

class AuthWrapper extends StatefulWidget {
  const AuthWrapper({super.key});

  @override
  State<AuthWrapper> createState() => _AuthWrapperState();
}

class _AuthWrapperState extends State<AuthWrapper> {
  bool _isAuthenticated = false;
  final FlutterTts _tts = FlutterTts();

  void _onAuthSuccess() {
    setState(() {
      _isAuthenticated = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _speakWelcome();
    });
  }

  Future<void> _speakWelcome() async {
    try {
      await _tts.setLanguage("es-ES");
      await _tts.setSpeechRate(0.5);
      await _tts.speak("Iniciando monitoreo de actividad");
    } catch (e) {
      debugPrint('TTS error: $e');
    }
  }

  void _onLogout() {
    setState(() {
      _isAuthenticated = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_isAuthenticated) {
      return HomePage(onLogout: _onLogout);
    }
    return LoginPage(onAuthSuccess: _onAuthSuccess);
  }
}

class HomePage extends StatefulWidget {
  final VoidCallback onLogout;
  const HomePage({super.key, required this.onLogout});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final AccelerometerDataSource _accelDataSource = AccelerometerDataSourceImpl();
  final GpsDataSource _gpsDataSource = GpsDataSourceImpl();
  final Route _route = Route();

  StreamSubscription<StepData>? _stepSub;
  StreamSubscription<LocationPoint>? _gpsSub;
  StreamSubscription<FallEvent>? _fallSub;

  StepData? _currentStepData;
  bool _isTracking = false;
  final List<int> _stepHistory = [];
  Timer? _historyTimer;

  @override
  void initState() {
    super.initState();
    _fallSub = _accelDataSource.fallStream.listen(_onFallEvent);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _startStepTracking();
      _startGpsTracking();
    });
  }

  @override
  void dispose() {
    _stepSub?.cancel();
    _gpsSub?.cancel();
    _fallSub?.cancel();
    _historyTimer?.cancel();
    _accelDataSource.stopCounting();
    super.dispose();
  }

  Future<void> _startStepTracking() async {
    final hasPermission = await _accelDataSource.requestPermissions();
    if (!hasPermission) return;

    await _accelDataSource.startCounting();

    _stepSub = _accelDataSource.stepStream.listen(
      (data) {
        setState(() {
          _currentStepData = data;
        });
      },
      onError: (error) => debugPrint('Step error: $error'),
    );

    _historyTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      final s = _currentStepData?.stepCount ?? 0;
      _stepHistory.add(s);
      if (_stepHistory.length > 8) _stepHistory.removeAt(0);
      if (mounted) setState(() {});
    });

    setState(() => _isTracking = true);
  }

  Future<void> _startGpsTracking() async {
    final hasPermission = await _gpsDataSource.requestPermissions();
    if (!hasPermission) return;

    final gpsEnabled = await _gpsDataSource.isGpsEnabled();
    if (!gpsEnabled) return;

    _gpsSub = _gpsDataSource.locationStream.listen(
      (point) {
        setState(() {
          if (_route.points.isEmpty || _route.points.last.distanceTo(point) >= 2) {
            _route.addPoint(point);
          }
        });
      },
      onError: (error) => debugPrint('GPS error: $error'),
    );
  }

  void _stopTracking() {
    _gpsSub?.cancel();
    _stepSub?.cancel();
    _historyTimer?.cancel();
    _accelDataSource.stopCounting();
    setState(() => _isTracking = false);
  }

  void _logout() {
    _stopTracking();
    widget.onLogout();
  }

  void _onFallEvent(FallEvent event) {
    if (!mounted) return;
    switch (event.status) {
      case FallStatus.detected:
        _showFallDialog();
        break;
      case FallStatus.resolved:
        Navigator.of(context, rootNavigator: true).pop();
        break;
      default:
        break;
    }
  }

  void _showFallDialog() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _FallAlertDialog(dataSource: _accelDataSource),
    );
  }

  @override
  Widget build(BuildContext context) {
    final steps = _currentStepData?.stepCount ?? 0;
    final calories = _currentStepData?.estimatedCalories ?? _route.estimatedCalories;
    final activityType = _currentStepData?.activityType;

    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          image: DecorationImage(
            image: AssetImage('assets/images/login.png'),
            fit: BoxFit.cover,
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              _buildHeader(),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    children: [
                      _buildCardRow(
                        _StepChartCard(stepHistory: _stepHistory, currentSteps: steps, color: _greenLight),
                        _CalorieCircleCard(calories: calories, goal: 500, color: Colors.orange),
                      ),
                      const SizedBox(height: 18),
                      _buildCardRow(
                        _StatCard(icon: Icons.speed, label: 'Velocidad', value: '${_route.averageSpeed.toStringAsFixed(1)} km/h', color: Colors.purple, delayMs: 100),
                        _StatCard(icon: Icons.timer, label: 'Tiempo', value: _formatDuration(_route.duration), color: Colors.teal, delayMs: 300),
                      ),
                      const SizedBox(height: 18),
                      _buildCardRow(
                        _StatCard(icon: _getActivityIcon(activityType), label: 'Actividad', value: _getActivityLabel(activityType), color: Colors.blue, delayMs: 400),
                        _StatCard(icon: Icons.straighten, label: 'Distancia', value: '${_route.distanceKm.toStringAsFixed(2)} km', color: _greenPrimary, delayMs: 500),
                      ),
                      const SizedBox(height: 18),
                      _buildRouteMapCard(),
                      const SizedBox(height: 24),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCardRow(Widget left, Widget right) {
    return Row(
      children: [
        Expanded(child: left),
        const SizedBox(width: 12),
        Expanded(child: right),
      ],
    );
  }

  Widget _buildHeader() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: _greenPrimary.withValues(alpha: 0.9),
        borderRadius: const BorderRadius.vertical(bottom: Radius.circular(20)),
      ),
      child: Row(
        children: [
          const Icon(Icons.fitness_center, color: Colors.white, size: 28),
          const SizedBox(width: 12),
          const Text(
            'Fitness Tracker',
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w800,
              color: Colors.white,
              letterSpacing: 1.0,
            ),
          ),
          const Spacer(),
          if (_isTracking)
            GestureDetector(
              onTap: _stopTracking,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: Colors.red.withValues(alpha: 0.8),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.stop, color: Colors.white, size: 14),
                    SizedBox(width: 4),
                    Text('Detener', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                  ],
                ),
              ),
            ),
          if (_isTracking) const SizedBox(width: 8),
          GestureDetector(
            onTap: _logout,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.logout, color: Colors.white, size: 14),
                  SizedBox(width: 4),
                  Text('Salir', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRouteMapCard() {
    return Card(
      elevation: 4,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                const Icon(Icons.map, color: _greenPrimary),
                const SizedBox(width: 8),
                const Text('Ruta GPS', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                const Spacer(),
                Text(
                  '${_route.points.length} pts',
                  style: const TextStyle(color: Colors.grey, fontSize: 12),
                ),
              ],
            ),
          ),
          Container(
            height: 180,
            margin: const EdgeInsets.symmetric(horizontal: 16),
            decoration: BoxDecoration(
              color: Colors.grey[100],
              borderRadius: BorderRadius.circular(12),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: CustomPaint(
                painter: _RoutePainter(route: _route),
                size: Size.infinite,
              ),
            ),
          ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }

  IconData _getActivityIcon(ActivityType? type) {
    switch (type) {
      case ActivityType.walking: return Icons.directions_walk;
      case ActivityType.running: return Icons.directions_run;
      case ActivityType.stationary: return Icons.accessibility_new;
      default: return Icons.help_outline;
    }
  }

  String _getActivityLabel(ActivityType? type) {
    switch (type) {
      case ActivityType.walking: return 'Caminando';
      case ActivityType.running: return 'Corriendo';
      case ActivityType.stationary: return 'Quieto';
      default: return '...';
    }
  }

  String _formatDuration(Duration duration) {
    final hours = duration.inHours;
    final minutes = duration.inMinutes.remainder(60);
    final seconds = duration.inSeconds.remainder(60);
    if (hours > 0) return '${hours}h ${minutes}m';
    return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }
}

class _StatCard extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final Color color;
  final int delayMs;

  const _StatCard({
    required this.icon,
    required this.label,
    required this.value,
    required this.color,
    this.delayMs = 0,
  });

  @override
  Widget build(BuildContext context) {
    return _AnimatedCard(
      delayMs: delayMs,
      child: Card(
        elevation: 2,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            gradient: LinearGradient(
              colors: [color.withValues(alpha: 0.1), color.withValues(alpha: 0.05)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, color: color, size: 24),
                  const SizedBox(height: 8),
                  Text(
                    value,
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 18,
                      color: color,
                      letterSpacing: 0.5,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    label,
                    style: TextStyle(
                      color: Colors.grey[600],
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      letterSpacing: 0.3,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
        ),
      ),
    );
  }
}

class _StepChartCard extends StatelessWidget {
  final List<int> stepHistory;
  final int currentSteps;
  final Color color;

  const _StepChartCard({
    required this.stepHistory,
    required this.currentSteps,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final displayHistory = stepHistory.isEmpty ? [currentSteps] : stepHistory;
    return _AnimatedCard(
      delayMs: 0,
      child: Card(
        elevation: 2,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 14, 12, 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            gradient: LinearGradient(
              colors: [color.withValues(alpha: 0.1), color.withValues(alpha: 0.05)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.directions_walk, color: color, size: 20),
                  const SizedBox(width: 6),
                  Text(
                    '$currentSteps',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 18,
                      color: color,
                      letterSpacing: 0.5,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'Pasos',
                style: TextStyle(
                  color: Colors.grey[600],
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                  letterSpacing: 0.3,
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                height: 52,
                child: CustomPaint(
                  size: Size.infinite,
                  painter: _BarChartPainter(
                    values: displayHistory,
                    barColor: color,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CalorieCircleCard extends StatelessWidget {
  final double calories;
  final double goal;
  final Color color;

  const _CalorieCircleCard({
    required this.calories,
    required this.goal,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final progress = (calories / goal).clamp(0.0, 1.0);
    return _AnimatedCard(
      delayMs: 100,
      child: Card(
        elevation: 2,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            gradient: LinearGradient(
              colors: [color.withValues(alpha: 0.1), color.withValues(alpha: 0.05)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 70,
                height: 70,
                child: CustomPaint(
                  painter: _CircularProgressPainter(
                    progress: progress,
                    color: color,
                    backgroundColor: color.withValues(alpha: 0.15),
                    strokeWidth: 8,
                  ),
                  child: Center(
                    child: Text(
                      '${(progress * 100).toStringAsFixed(0)}%',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 14,
                        color: color,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Calorías',
                style: TextStyle(
                  color: Colors.grey[600],
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                  letterSpacing: 0.3,
                ),
              ),
              Text(
                '${calories.toStringAsFixed(0)} / ${goal.toStringAsFixed(0)}',
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 12,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BarChartPainter extends CustomPainter {
  final List<int> values;
  final Color barColor;

  _BarChartPainter({required this.values, required this.barColor});

  @override
  void paint(Canvas canvas, Size size) {
    if (values.isEmpty) return;

    final maxVal = values.reduce((a, b) => a > b ? a : b).toDouble();
    final barCount = values.length;
    final barWidth = (size.width / barCount) * 0.6;
    final gap = (size.width / barCount) * 0.4;

    for (int i = 0; i < barCount; i++) {
      final barHeight = maxVal > 0 ? (values[i] / maxVal) * size.height : 0.0;
      final x = i * (barWidth + gap) + gap / 2;
      final y = size.height - barHeight;

      final paint = Paint()
        ..color = barColor.withValues(alpha: 0.5 + 0.5 * (values[i] / (maxVal > 0 ? maxVal : 1)))
        ..style = PaintingStyle.fill;

      final rrect = RRect.fromRectAndRadius(
        Rect.fromLTWH(x, y, barWidth, barHeight),
        const Radius.circular(3),
      );
      canvas.drawRRect(rrect, paint);
    }
  }

  @override
  bool shouldRepaint(_BarChartPainter old) => old.values != values;
}

class _CircularProgressPainter extends CustomPainter {
  final double progress;
  final Color color;
  final Color backgroundColor;
  final double strokeWidth;

  _CircularProgressPainter({
    required this.progress,
    required this.color,
    required this.backgroundColor,
    this.strokeWidth = 8,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.width - strokeWidth) / 2;

    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = backgroundColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round,
    );

    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -1.5 * 3.141592653589793,
      2 * 3.141592653589793 * progress,
      false,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_CircularProgressPainter old) => old.progress != progress;
}

class _AnimatedCard extends StatefulWidget {
  final Widget child;
  final int delayMs;
  const _AnimatedCard({required this.child, this.delayMs = 0});

  @override
  State<_AnimatedCard> createState() => _AnimatedCardState();
}

class _AnimatedCardState extends State<_AnimatedCard>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _animation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: const Duration(milliseconds: 500),
      vsync: this,
    );
    _animation = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutBack,
    );
    Future.delayed(Duration(milliseconds: widget.delayMs), _controller.forward);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _animation,
      builder: (context, child) {
        return Opacity(
          opacity: _animation.value,
          child: Transform.scale(
            scale: 0.6 + (0.4 * _animation.value),
            child: child,
          ),
        );
      },
      child: widget.child,
    );
  }
}

class _FallAlertDialog extends StatefulWidget {
  final AccelerometerDataSource dataSource;
  const _FallAlertDialog({required this.dataSource});

  @override
  State<_FallAlertDialog> createState() => _FallAlertDialogState();
}

class _FallAlertDialogState extends State<_FallAlertDialog> {
  int _countdown = 15;

  @override
  void initState() {
    super.initState();
    _startCountdown();
  }

  void _startCountdown() {
    Future.doWhile(() async {
      await Future.delayed(const Duration(seconds: 1));
      if (!mounted) return false;
      setState(() => _countdown--);
      return _countdown > 0;
    });
  }

  void _onOkay() => widget.dataSource.confirmFallResolved();

  @override
  Widget build(BuildContext context) {
    final isUrgent = _countdown <= 0;
    return AlertDialog(
      title: Icon(
        isUrgent ? Icons.warning_amber_rounded : Icons.healing,
        size: 48,
        color: isUrgent ? Colors.red : Colors.orange,
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            isUrgent ? 'Confirmanos que te encuentras bien por favor' : 'Te encuentras bien',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 18,
              fontWeight: isUrgent ? FontWeight.bold : FontWeight.normal,
              color: isUrgent ? Colors.red : null,
            ),
          ),
          if (!isUrgent) ...[
            const SizedBox(height: 16),
            Text('$_countdown', style: const TextStyle(fontSize: 48, fontWeight: FontWeight.bold, color: _greenPrimary)),
            const Text('segundos', style: TextStyle(fontSize: 14, color: Colors.grey)),
          ],
        ],
      ),
      actions: [
        SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            onPressed: _onOkay,
            style: ElevatedButton.styleFrom(
              backgroundColor: _greenPrimary,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            child: const Text('Estoy bien', style: TextStyle(fontSize: 16)),
          ),
        ),
      ],
    );
  }
}

class _RoutePainter extends CustomPainter {
  final Route route;
  _RoutePainter({required this.route});

  @override
  void paint(Canvas canvas, Size size) {
    if (route.points.isEmpty) {
      final tp = TextPainter(
        text: const TextSpan(text: 'Sin datos de ruta', style: TextStyle(color: Colors.grey, fontSize: 14)),
        textDirection: TextDirection.ltr,
      );
      tp.layout();
      tp.paint(canvas, Offset((size.width - tp.width) / 2, (size.height - tp.height) / 2));
      return;
    }

    double minLat = route.points.first.latitude, maxLat = route.points.first.latitude;
    double minLon = route.points.first.longitude, maxLon = route.points.first.longitude;
    for (final p in route.points) {
      if (p.latitude < minLat) minLat = p.latitude;
      if (p.latitude > maxLat) maxLat = p.latitude;
      if (p.longitude < minLon) minLon = p.longitude;
      if (p.longitude > maxLon) maxLon = p.longitude;
    }

    const pad = 20.0;
    final drawW = size.width - pad * 2;
    final drawH = size.height - pad * 2;

    Offset toPixel(LocationPoint p) {
      final latR = maxLat - minLat;
      final lonR = maxLon - minLon;
      final x = lonR == 0 ? drawW / 2 : ((p.longitude - minLon) / lonR) * drawW;
      final y = latR == 0 ? drawH / 2 : ((maxLat - p.latitude) / latR) * drawH;
      return Offset(x + pad, y + pad);
    }

    final paint = Paint()
      ..color = _greenPrimary
      ..strokeWidth = 4
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final path = Path();
    path.moveTo(toPixel(route.points.first).dx, toPixel(route.points.first).dy);
    for (int i = 1; i < route.points.length; i++) {
      final px = toPixel(route.points[i]);
      path.lineTo(px.dx, px.dy);
    }
    canvas.drawPath(path, paint);
    canvas.drawCircle(toPixel(route.points.first), 8, Paint()..color = Colors.green);
    canvas.drawCircle(toPixel(route.points.last), 8, Paint()..color = Colors.red);
  }

  @override
  bool shouldRepaint(_RoutePainter old) => old.route.points.length != route.points.length;
}
