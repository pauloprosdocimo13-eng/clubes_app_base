import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../configuracion/configuracion_app.dart';
import '../tusede/servicios/contexto_club.dart';
import '../tusede/servicios/servicio_configuracion_publica.dart';
import '../widgets/logo_club_tusede.dart';
import 'pantalla_seleccion.dart';
import 'pantalla_seleccion_actividad.dart';

class PantallaSplash extends StatefulWidget {
  final ConfiguracionApp config;
  final VoidCallback? onNavegacionLista;

  const PantallaSplash({
    super.key,
    required this.config,
    this.onNavegacionLista,
  });

  @override
  State<PantallaSplash> createState() => _PantallaSplashState();
}

class _PantallaSplashState extends State<PantallaSplash> {
  double _opacidad = 0.0;

  bool get _mostrarSaludoFestivo {
    final hoy = DateTime.now();
    final esGuemes = widget.config.nombreSabor == 'guemes';
    final esTemporada = hoy.month == 12 || (hoy.month == 1 && hoy.day <= 7);
    return esGuemes && esTemporada;
  }

  @override
  void initState() {
    super.initState();

    // 1. Iniciamos la animación visual (Estética)
    Future.delayed(const Duration(milliseconds: 500), () {
      if (mounted) {
        setState(() {
          _opacidad = 1.0;
        });
      }
    });

    // 2. Iniciamos la lógica de decisión protegida
    _decidirNavegacion();
  }

  Future<void> _decidirNavegacion() async {
    bool activarMultiActividad = false;

    // Ejecutamos en paralelo los 3 segundos estéticos mínimos del Splash
    // y la consulta protegida con timeout a nuestro servicio.
    await Future.wait([
      Future.delayed(Duration(seconds: _mostrarSaludoFestivo ? 4 : 3)),
      ServicioConfiguracionPublica().consultarModoMultiActividad().then((
        resultado,
      ) {
        activarMultiActividad = resultado;
      }),
    ]);

    if (!mounted) return;

    if (activarMultiActividad) {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (context) =>
              PantallaSeleccionActividad(config: widget.config),
        ),
      );
    } else {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (context) => PantallaSeleccion(config: widget.config),
        ),
      );
    }
    final onLista = widget.onNavegacionLista;
    WidgetsBinding.instance.addPostFrameCallback((_) => onLista?.call());
  }

  @override
  Widget build(BuildContext context) {
    // ============================================================
    // ETAPA 4E-1C - IDENTIDAD DINAMICA EN SPLASH
    // ============================================================
    final String nombreClub = ContextoClub.nombreClub.trim().isNotEmpty
        ? ContextoClub.nombreClub.trim()
        : widget.config.nombreApp;
    final String lemaClub = ContextoClub.lema.trim();
    final Color colorPrimario = ContextoClub.colorPrimario;
    final Color colorSecundario = ContextoClub.colorSecundario;

    final Color colorFondoInferior = Color.alphaBlend(
      Colors.black.withAlpha(150),
      colorSecundario,
    );

    return Scaffold(
      body: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          // Fondo institucional limpio y premium
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [colorPrimario, colorFondoInferior],
          ),
        ),
        child: Stack(
          children: [
            if (_mostrarSaludoFestivo)
              const Positioned.fill(
                child: IgnorePointer(child: _NevadaFestiva()),
              ),
            Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  AnimatedOpacity(
                    duration: const Duration(seconds: 1),
                    opacity: _opacidad,
                    curve: Curves.easeOut,
                    child: Column(
                      children: [
                        // Logo del Club con sombra profunda
                        Container(
                          width: 160,
                          height: 160,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.4),
                                blurRadius: 20,
                                spreadRadius: 5,
                                offset: const Offset(0, 10),
                              ),
                            ],
                          ),
                          child: _mostrarSaludoFestivo
                              ? Image.asset(
                                  'assets/logo_guemes_navidad.png',
                                  width: 160,
                                  height: 160,
                                  fit: BoxFit.contain,
                                )
                              : LogoClubTuSede(
                                  config: widget.config,
                                  width: 160,
                                  height: 160,
                                  fit: BoxFit.contain,
                                ),
                        ),
                        const SizedBox(height: 35),

                        // Nombre del Club
                        Text(
                          nombreClub.toUpperCase(),
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 28,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 1.5,
                            shadows: [
                              Shadow(
                                color: Colors.black54,
                                blurRadius: 6,
                                offset: Offset(0, 3),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),

                        // Subtítulo de autoridad
                        const Text(
                          "SISTEMA OFICIAL",
                          style: TextStyle(
                            color: Colors.white70,
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 4.0,
                          ),
                        ),
                        if (lemaClub.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 24),
                            child: Text(
                              lemaClub,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 12,
                                fontStyle: FontStyle.italic,
                              ),
                            ),
                          ),
                        ],
                        if (_mostrarSaludoFestivo) ...[
                          const SizedBox(height: 22),
                          _SaludoFestivo(),
                        ],
                      ],
                    ),
                  ),
                  SizedBox(height: _mostrarSaludoFestivo ? 42 : 70),

                  // INDICADOR DE CARGA
                  const CircularProgressIndicator(
                    color: Colors.white,
                    strokeWidth: 3,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NevadaFestiva extends StatefulWidget {
  const _NevadaFestiva();

  @override
  State<_NevadaFestiva> createState() => _NevadaFestivaState();
}

class _NevadaFestivaState extends State<_NevadaFestiva>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animacion = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 12),
  )..repeat();

  @override
  void dispose() {
    _animacion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _animacion,
      builder: (context, child) => CustomPaint(
        painter: _NevadaFestivaPainter(_animacion.value),
        size: Size.infinite,
      ),
    );
  }
}

class _NevadaFestivaPainter extends CustomPainter {
  final double avance;

  const _NevadaFestivaPainter(this.avance);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    for (var i = 0; i < 30; i++) {
      final semilla = ((i * 37) % 101) / 101;
      final velocidad = 0.38 + (i % 5) * 0.09;
      final y = ((semilla + avance * velocidad) % 1) * size.height;
      final xBase = ((i * 53) % 97) / 97 * size.width;
      final deriva = math.sin(avance * math.pi * 2 + i) * 13;
      final radio = 2.6 + (i % 5) * 0.7;
      final opacidad = 0.35 + (i % 4) * 0.12;
      final pincel = Paint()
        ..color = Colors.white.withValues(alpha: opacidad)
        ..strokeWidth = 0.8
        ..strokeCap = StrokeCap.round;
      final centro = Offset(xBase + deriva, y);
      for (var brazo = 0; brazo < 6; brazo++) {
        final angulo = brazo * math.pi / 3;
        final punta = Offset(
          centro.dx + math.cos(angulo) * radio,
          centro.dy + math.sin(angulo) * radio,
        );
        canvas.drawLine(centro, punta, pincel);

        final baseRama = Offset(
          centro.dx + math.cos(angulo) * radio * 0.62,
          centro.dy + math.sin(angulo) * radio * 0.62,
        );
        for (final lado in [-1, 1]) {
          final anguloRama = angulo + lado * 0.72;
          final finRama = Offset(
            baseRama.dx + math.cos(anguloRama) * radio * 0.34,
            baseRama.dy + math.sin(anguloRama) * radio * 0.34,
          );
          canvas.drawLine(baseRama, finRama, pincel);
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _NevadaFestivaPainter oldDelegate) =>
      oldDelegate.avance != avance;
}

class _SaludoFestivo extends StatelessWidget {
  const _SaludoFestivo();

  @override
  Widget build(BuildContext context) {
    const dorado = Color(0xFFFFD166);
    return Container(
      constraints: const BoxConstraints(maxWidth: 360),
      margin: const EdgeInsets.symmetric(horizontal: 24),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: dorado.withValues(alpha: 0.72)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.auto_awesome_rounded, color: dorado, size: 19),
              SizedBox(width: 12),
              Icon(Icons.card_giftcard_rounded, color: Colors.white, size: 22),
              SizedBox(width: 12),
              Icon(Icons.auto_awesome_rounded, color: dorado, size: 19),
            ],
          ),
          const SizedBox(height: 7),
          const Text(
            '¡FELICES FIESTAS!',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: dorado,
              fontSize: 14,
              fontWeight: FontWeight.w900,
              letterSpacing: 1.5,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            '¡Feliz Navidad y próspero Año Nuevo!',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
