import '../../servicios/clave_cuenta_guemes.dart';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../../configuracion/configuracion_app.dart';
import '../../configuracion/admin_permisos.dart';
import '../../tusede/configuracion/modulos_tusede.dart';
import '../../tusede/servicios/contexto_club.dart';
import '../../tusede/servicios/servicio_datos_club.dart';
import '../../tusede/servicios/servicio_modulos_tusede.dart';
import '../../tusede/servicios/servicio_sesion_tusede.dart';

// --- IMPORTAMOS TODOS LOS MÓDULOS DE GESTIÓN ---
import '../admin/pantalla_admin_socios.dart';
import '../admin/pantalla_admin_precios.dart';
import '../admin/pantalla_admin_pagos_config.dart';
import '../admin/pantalla_admin_espacios.dart';
import '../admin/pantalla_admin_calendario.dart';
import '../admin/pantalla_admin_tienda.dart';
import '../admin/pantalla_admin_sorteos.dart';
import '../pantalla_admin_noticias.dart';
import '../admin/pantalla_admin_aviso_entrada.dart';
import '../pantalla_admin_deportes.dart';
import '../admin/pantalla_admin_scanner.dart';
import '../admin/pantalla_admin_finanzas.dart';
import '../admin/pantalla_admin_asistencia.dart';
import '../admin/pantalla_admin_stream.dart';
import '../admin/votacion/pantalla_admin_votacion.dart';

// --- EL MÓDULO QUE FALTABA IMPORTAR ---
import '../pantalla_admin_publicidad.dart';

// --- IMPORTAMOS LOS MÓDULOS DE SEGURIDAD Y USUARIOS ---
import '../admin/pantalla_admin_usuarios.dart';
import '../admin/pantalla_admin_matriz_permisos.dart';
import '../admin/pantalla_admin_config_club.dart';

class PantallaAdminDesktop extends StatefulWidget {
  final ConfiguracionApp config;
  const PantallaAdminDesktop({super.key, required this.config});

  @override
  State<PantallaAdminDesktop> createState() => _PantallaAdminDesktopState();
}

class _PantallaAdminDesktopState extends State<PantallaAdminDesktop> {
  int _selectedIndex = 0;
  String _rolUsuario = '';

  bool get _usaCentral => ServicioDatosClub.usaTuSedeCentral;

  Color get _colorPrimario =>
      _usaCentral ? ContextoClub.colorPrimario : widget.config.colorPrimario;

  String get _nombreClub {
    if (_usaCentral) {
      final nombre = ContextoClub.nombreClub.trim();
      if (nombre.isNotEmpty) {
        return nombre;
      }
    }

    return widget.config.nombreApp;
  }

  Widget _logoClub() {
    if (_usaCentral) {
      final logoUrl = ContextoClub.logoUrlCentral.trim();

      if (logoUrl.isNotEmpty) {
        return ClipOval(
          child: Image.network(
            logoUrl,
            width: 70,
            height: 70,
            fit: BoxFit.contain,
            errorBuilder: (context, error, stackTrace) {
              return Image.asset(
                widget.config.rutaLogo,
                width: 70,
                height: 70,
                fit: BoxFit.contain,
              );
            },
          ),
        );
      }
    }

    return ClipOval(
      child: Image.asset(
        widget.config.rutaLogo,
        width: 70,
        height: 70,
        fit: BoxFit.contain,
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _cargarRol();
  }

  Future<void> _cargarRol() async {
    await AdminPermisos.inicializarMatriz();
    String rol = await AdminPermisos.obtenerRol();
    if (mounted) {
      setState(() {
        _rolUsuario = rol;
      });
    }
  }

  Future<void> _cerrarSesion() async {
    if (_usaCentral) {
      await ServicioSesionTuSede.cerrarSesion();
    } else {
      await FirebaseAuth.instance.signOut();
    }

    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: ServicioDatosClub.configuracionDoc('general').snapshots(),
        builder: (context, snapshot) {
          Map<String, dynamic> modulosActivos = {};

          if (snapshot.hasData && snapshot.data!.exists) {
            final data = snapshot.data!.data() ?? <String, dynamic>{};
            final raw = data['modulos_activos'];

            if (raw is Map) {
              modulosActivos = Map<String, dynamic>.from(raw);
            }
          }

          if (_usaCentral) {
            final modulosCentral = ContextoClub.modulos;

            modulosActivos = <String, dynamic>{
              ...modulosActivos,
              'institucional': modulosCentral['socios'] == true,
              'reservas': modulosCentral['reservas'] == true,
              'minuto_a_minuto':
                  modulosCentral['deportes'] == true &&
                  modulosCentral['partidos'] == true,
              'tienda': modulosCentral['productos'] == true,
              'sorteos': modulosCentral['sorteos'] == true,
              'prode': modulosCentral['prode'] == true,
              'votacion': modulosCentral['votacion'] == true,
            };
          }

          final List<Widget> pantallas = [];
          final List<_MenuItemData> menuItems = [];

          void agregarModulo(
            Widget pantalla,
            IconData icon,
            String label, {
            bool requiereModulo = false,
            String? keyModulo,
            String? moduloTuSede,
          }) {
            // 1. Permisos del rol actual.
            if (!AdminPermisos.puedeVer(_rolUsuario, label)) return;

            // 2. Configuración efectiva del módulo (Central o Legacy).
            if (requiereModulo && keyModulo != null) {
              if (modulosActivos[keyModulo] != true) return;
            }

            // 3. Configuración central TuSede.
            if (moduloTuSede != null &&
                !ServicioModulosTuSede.activo(moduloTuSede)) {
              return;
            }

            pantallas.add(pantalla);
            menuItems.add(_MenuItemData(icon, label));
          }

          // --- 1. DASHBOARD PRINCIPAL ---
          agregarModulo(
            _DashboardResumen(
              nombreClub: _nombreClub,
              colorPrimario: _colorPrimario,
            ),
            Icons.dashboard,
            'Inicio',
          );

          // --- 2. OPERATIVA DIARIA ---
          agregarModulo(
            PantallaAdminAsistencia(config: widget.config),
            Icons.checklist,
            'Tomar Asistencia',
            moduloTuSede: ModulosTuSede.asistencias,
          );
          agregarModulo(
            PantallaAdminCalendario(config: widget.config),
            Icons.calendar_month,
            'Agenda / Reservas',
            moduloTuSede: ModulosTuSede.reservas,
          );
          agregarModulo(
            PantallaAdminScanner(config: widget.config),
            Icons.qr_code_scanner,
            'Escanear Ingreso',
            moduloTuSede: ModulosTuSede.socios,
          );
          agregarModulo(
            PantallaAdminFinanzas(config: widget.config),
            Icons.attach_money,
            'Caja y Finanzas',
            moduloTuSede: ModulosTuSede.finanzas,
          );

          // --- 3. ADMINISTRACIÓN DE SOCIOS ---
          agregarModulo(
            PantallaAdminSocios(config: widget.config),
            Icons.groups,
            'Padrón Socios',
            moduloTuSede: ModulosTuSede.socios,
          );
          agregarModulo(
            PantallaAdminPrecios(config: widget.config),
            Icons.price_change,
            'Config. Precios',
            moduloTuSede: ModulosTuSede.cuotas,
          );
          agregarModulo(
            PantallaAdminPagosConfig(config: widget.config),
            Icons.account_balance,
            'Configurar Pagos',
            moduloTuSede: ModulosTuSede.cuotas,
          );

          // --- 4. GESTIÓN DEL CLUB ---
          agregarModulo(
            PantallaAdminEspacios(config: widget.config),
            Icons.stadium,
            'Configurar Espacios',
            moduloTuSede: ModulosTuSede.espacios,
          );

          agregarModulo(
            PantallaAdminTienda(config: widget.config),
            Icons.store,
            'Tienda Oficial',
            requiereModulo: true,
            keyModulo: 'tienda',
            moduloTuSede: ModulosTuSede.productos,
          );

          agregarModulo(
            PantallaAdminSorteos(config: widget.config),
            Icons.local_activity,
            'Gestionar Rifas',
            requiereModulo: true,
            keyModulo: 'sorteos',
            moduloTuSede: ModulosTuSede.sorteos,
          );

          // --- 5. COMUNICACIÓN Y CONTENIDO ---
          agregarModulo(
            PantallaAdminNoticias(config: widget.config),
            Icons.newspaper,
            'Publicar Noticia',
            moduloTuSede: ModulosTuSede.noticias,
          );
          agregarModulo(
            PantallaAdminAvisoEntrada(config: widget.config),
            Icons.campaign,
            'Configurar Pop-up',
            moduloTuSede: ModulosTuSede.avisos,
          );

          // --- MÓDULO PUBLICIDAD AGREGADO ---
          agregarModulo(
            PantallaAdminPublicidad(config: widget.config),
            Icons.monetization_on,
            'Sponsors / Banners',
            requiereModulo: true,
            keyModulo: 'publicidad',
          );

          agregarModulo(
            PantallaAdminStream(config: widget.config),
            Icons.live_tv,
            'Configurar Streaming',
            requiereModulo: true,
            keyModulo: 'stream',
          );

          agregarModulo(
            PantallaAdminVotacion(config: widget.config),
            Icons.how_to_vote,
            'Votación Figura',
            requiereModulo: true,
            keyModulo: 'votacion',
            moduloTuSede: ModulosTuSede.votacion,
          );

          // --- 6. CONFIGURACIÓN TÉCNICA ---
          agregarModulo(
            PantallaAdminDeportes(config: widget.config),
            Icons.settings,
            'Configurar Tiras',
            moduloTuSede: ModulosTuSede.deportes,
          );

          // --- 7. SEGURIDAD Y USUARIOS ---
          if (_rolUsuario == 'admin') {
            pantallas.add(PantallaAdminConfigClub(config: widget.config));
            menuItems.add(_MenuItemData(Icons.tune, 'Configuración Club'));

            pantallas.add(PantallaAdminUsuarios(config: widget.config));
            menuItems.add(
              _MenuItemData(Icons.admin_panel_settings, 'Gestión de Usuarios'),
            );

            pantallas.add(PantallaAdminMatrizPermisos(config: widget.config));
            menuItems.add(_MenuItemData(Icons.security, 'Matriz de Permisos'));
          }

          if (_selectedIndex >= pantallas.length) {
            _selectedIndex = 0;
          }

          return Row(
            children: [
              // --- SIDEBAR LATERAL (MENÚ) ---
              Container(
                width: 260,
                color: const Color(0xFF1E1E2C),
                child: Column(
                  children: [
                    const SizedBox(height: 30),
                    CircleAvatar(
                      backgroundColor: Colors.white,
                      radius: 35,
                      child: _logoClub(),
                    ),
                    const SizedBox(height: 10),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      child: Text(
                        _nombreClub.toUpperCase(),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 12,
                        ),
                      ),
                    ),
                    if (_rolUsuario.isNotEmpty && _rolUsuario != 'admin')
                      Padding(
                        padding: const EdgeInsets.only(top: 5),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white24,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            _rolUsuario.toUpperCase(),
                            style: const TextStyle(
                              color: Colors.orangeAccent,
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),

                    const SizedBox(height: 20),

                    Expanded(
                      child: ListView.builder(
                        padding: EdgeInsets.zero,
                        itemCount: menuItems.length,
                        itemBuilder: (context, index) {
                          final item = menuItems[index];
                          final isSelected = index == _selectedIndex;

                          return Container(
                            margin: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: isSelected
                                  ? _colorPrimario.withValues(alpha: 0.2)
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: ListTile(
                              dense: true,
                              leading: Icon(
                                item.icon,
                                color: isSelected
                                    ? _colorPrimario
                                    : Colors.white54,
                                size: 22,
                              ),
                              title: Text(
                                item.label,
                                style: TextStyle(
                                  color: isSelected
                                      ? Colors.white
                                      : Colors.white60,
                                  fontWeight: isSelected
                                      ? FontWeight.bold
                                      : FontWeight.normal,
                                  fontSize: 14,
                                ),
                              ),
                              onTap: () =>
                                  setState(() => _selectedIndex = index),
                            ),
                          );
                        },
                      ),
                    ),

                    const Divider(color: Colors.white10),
                    if (!_usaCentral && widget.config.clubIdTuSede == 'guemes')
                      ListTile(
                        leading: const Icon(Icons.lock_outline, color: Colors.white54),
                        title: const Text('Cambiar mi contraseña',
                          style: TextStyle(color: Colors.white54, fontSize: 14)),
                        onTap: () => ClaveCuentaGuemes.mostrarCambio(context),
                      ),
                    ListTile(
                      leading: const Icon(Icons.logout, color: Colors.white54),
                      title: const Text(
                        "Cerrar Sesión",
                        style: TextStyle(color: Colors.white54, fontSize: 14),
                      ),
                      onTap: _cerrarSesion,
                    ),
                    const Padding(
                      padding: EdgeInsets.only(bottom: 10),
                      child: Text(
                        "v3.5 Panel Admin",
                        style: TextStyle(color: Colors.white24, fontSize: 10),
                      ),
                    ),
                  ],
                ),
              ),

              // --- ÁREA DE CONTENIDO ---
              Expanded(
                child: Container(
                  color: Colors.grey[100],
                  child: pantallas.isNotEmpty
                      ? pantallas[_selectedIndex]
                      : const Center(child: CircularProgressIndicator()),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _MenuItemData {
  final IconData icon;
  final String label;
  _MenuItemData(this.icon, this.label);
}

class _DashboardResumen extends StatelessWidget {
  final String nombreClub;
  final Color colorPrimario;

  const _DashboardResumen({
    required this.nombreClub,
    required this.colorPrimario,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.analytics,
            size: 80,
            color: colorPrimario.withValues(alpha: 0.5),
          ),
          const SizedBox(height: 20),
          Text(
            'Panel de Gestión: $nombreClub',
            style: const TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.bold,
              color: Colors.black87,
            ),
          ),
          const SizedBox(height: 10),
          const Text(
            'Selecciona una opción del menú lateral para comenzar.',
            style: TextStyle(fontSize: 16, color: Colors.grey),
          ),
        ],
      ),
    );
  }
}
