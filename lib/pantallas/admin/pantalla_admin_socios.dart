import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:file_picker/file_picker.dart';
import 'package:excel/excel.dart' hide Border;
import 'package:file_saver/file_saver.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../configuracion/configuracion_app.dart';
import '../../servicios/actividades_baja_socio.dart';
import '../../servicios/descuentos_socio.dart';
import '../../servicios/control_cobro_socio.dart';
import '../../tusede/servicios/servicio_datos_club.dart';
import 'pantalla_admin_formulario_familia.dart';
import 'pantalla_admin_precios.dart';

DateTime? _fechaAltaSocio(Map<String, dynamic> data) {
  for (final campo in ['fecha_alta', 'creado_el']) {
    final valor = data[campo];
    if (valor is Timestamp) return valor.toDate();
    if (valor is DateTime) return valor;
    if (valor is String) {
      final fecha = DateTime.tryParse(valor);
      if (fecha != null) return fecha;
    }
  }
  return null;
}

String _textoAntiguedadSocio(Map<String, dynamic> data) {
  final alta = _fechaAltaSocio(data);
  if (alta == null) return 'Antigüedad: fecha de alta no registrada';

  final ahora = DateTime.now();
  final fechaAlta = DateTime(alta.year, alta.month, alta.day);
  final hoy = DateTime(ahora.year, ahora.month, ahora.day);
  final fechaTexto = DateFormat('dd/MM/yyyy').format(fechaAlta);
  if (fechaAlta.isAfter(hoy)) return 'Alta futura: $fechaTexto';

  var meses = (hoy.year - fechaAlta.year) * 12 + hoy.month - fechaAlta.month;
  if (hoy.day < fechaAlta.day) meses--;
  meses = meses < 0 ? 0 : meses;

  final anios = meses ~/ 12;
  final mesesRestantes = meses % 12;
  final duracion = <String>[];
  if (anios > 0) {
    duracion.add('$anios ${anios == 1 ? 'año' : 'años'}');
  }
  if (mesesRestantes > 0) {
    duracion.add('$mesesRestantes ${mesesRestantes == 1 ? 'mes' : 'meses'}');
  }
  final textoDuracion = duracion.isEmpty
      ? 'menos de un mes'
      : duracion.join(' y ');

  return 'Antigüedad: $textoDuracion • Alta: $fechaTexto';
}

class PantallaAdminSocios extends StatefulWidget {
  final ConfiguracionApp config;

  const PantallaAdminSocios({super.key, required this.config});

  @override
  State<PantallaAdminSocios> createState() => _PantallaAdminSociosState();
}

class _PantallaAdminSociosState extends State<PantallaAdminSocios> {
  String _busqueda = "";
  bool _procesando = false;
  bool _cobroAbierto = false;

  // Variables para los nuevos filtros
  String _filtroEstado = 'Todos'; // 'Todos', 'Al Día', 'Con Deuda'
  String _filtroActividad = 'Todas';

  Map<String, double> _preciosCache = {};

  @override
  void initState() {
    super.initState();
    _cargarPreciosEnMemoria();
  }

  Future<void> _cargarPreciosEnMemoria() async {
    try {
      final doc = await ServicioDatosClub.precios.get();
      if (doc.exists) {
        final data = doc.data() ?? {};
        final map = data['precios_cuotas'] ?? {};
        map.forEach((k, v) {
          if (v is num) _preciosCache[k] = v.toDouble();
        });
        if (mounted) setState(() {});
      }
    } catch (e) {
      print("Error cargando precios: $e");
    }
  }

  // --- HELPER CENTRALIZADO PARA OBTENER ACTIVIDADES ---
  List<String> _obtenerActividadesSocio(Map<String, dynamic> data) {
    Set<String> setActividades = {};
    if (data['actividades'] != null && data['actividades'] is List) {
      for (var a in data['actividades']) {
        setActividades.addAll(
          a.toString().split(RegExp(r'[,+]')).map((e) => e.trim()),
        );
      }
    } else if (data['actividad'] != null) {
      setActividades.addAll(
        (data['actividad'] ?? '')
            .toString()
            .split(RegExp(r'[,+]'))
            .map((e) => e.trim()),
      );
    }
    setActividades.removeWhere((e) => e.isEmpty || e == 'Ninguna');
    if (setActividades.isEmpty) {
      return ['Cuota Social'];
    }
    return setActividades.toList();
  }

  void _irAFormularioFamilia({String? familiaId}) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => PantallaAdminFormularioFamilia(
          config: widget.config,
          familiaIdEditar: familiaId,
        ),
      ),
    ).then((_) => setState(() {}));
  }

  Future<void> _cambiarFamilia(String socioId) async {
    if (_procesando) return;
    setState(() => _procesando = true);
    // Capturar las referencias mantiene toda la operación dentro del mismo club.
    final socios = ServicioDatosClub.socios;
    final auditoria = ServicioDatosClub.auditoriaSocios;
    final usuario = ServicioDatosClub.usuarioAuthActual;
    try {
      final origen = await socios
          .doc(socioId)
          .get(const GetOptions(source: Source.server));
      final datos = origen.data();
      if (datos == null || datos['eliminado'] == true) {
        throw StateError('Primero restaurá al socio desde la papelera.');
      }
      final dependientes = await socios
          .where('familia_id', isEqualTo: socioId)
          .get(const GetOptions(source: Source.server));
      if (dependientes.docs.any((doc) => doc.id != socioId)) {
        throw StateError(
          'Este socio tiene integrantes a cargo, incluso puede haberlos en la papelera. Reasignalos antes de cambiar su familia.',
        );
      }
      final titulares = await socios
          .where('es_titular', isEqualTo: true)
          .get(const GetOptions(source: Source.server));
      final opciones = titulares.docs
          .where(
            (doc) =>
                doc.id != socioId &&
                doc.id != datos['familia_id'] &&
                doc.data()['eliminado'] != true,
          )
          .toList();
      opciones.sort(
        (a, b) => '${a.data()['apellido']} ${a.data()['nombre']}'.compareTo(
          '${b.data()['apellido']} ${b.data()['nombre']}',
        ),
      );
      if (!mounted) return;
      if (opciones.isEmpty) throw StateError('No hay otro titular disponible.');
      String filtro = '';
      final destinoId = await showDialog<String>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, actualizar) {
            final visibles = opciones.where((doc) {
              final d = doc.data();
              return '${d['apellido']} ${d['nombre']} ${d['dni']}'
                  .toLowerCase()
                  .contains(filtro);
            }).toList();
            return AlertDialog(
              title: const Text('Elegir titular de la familia'),
              content: SizedBox(
                width: 460,
                height: 360,
                child: Column(
                  children: [
                    TextField(
                      decoration: const InputDecoration(
                        labelText: 'Buscar por nombre o DNI',
                      ),
                      onChanged: (valor) =>
                          actualizar(() => filtro = valor.trim().toLowerCase()),
                    ),
                    const SizedBox(height: 12),
                    Expanded(
                      child: visibles.isEmpty
                          ? const Center(child: Text('Sin coincidencias'))
                          : ListView.builder(
                              itemCount: visibles.length,
                              itemBuilder: (context, index) {
                                final doc = visibles[index];
                                final d = doc.data();
                                return ListTile(
                                  leading: const Icon(Icons.family_restroom),
                                  title: Text(
                                    '${d['apellido']}, ${d['nombre']}',
                                  ),
                                  subtitle: Text('DNI: ${d['dni']}'),
                                  onTap: () =>
                                      Navigator.pop(dialogContext, doc.id),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('Cancelar'),
                ),
              ],
            );
          },
        ),
      );
      if (destinoId == null || !mounted) return;
      final titular = opciones.firstWhere((doc) => doc.id == destinoId).data();
      final confirmar = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Cambiar de familia'),
          content: Text(
            '${datos['apellido']}, ${datos['nombre']} pasará a ser integrante de la familia de ${titular['apellido']}, ${titular['nombre']} (DNI ${titular['dni']}).\n\nConservará su DNI, pagos, actividades, descuentos e historial.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Confirmar cambio'),
            ),
          ],
        ),
      );
      if (confirmar != true) return;
      // Revalidar después del diálogo; no excluir integrantes eliminados.
      final asociados = await socios
          .where('familia_id', isEqualTo: socioId)
          .get(const GetOptions(source: Source.server));
      if (asociados.docs.any((doc) => doc.id != socioId)) {
        throw StateError(
          'El socio tiene integrantes a cargo. Actualizá el padrón.',
        );
      }
      await socios.firestore.runTransaction((tx) async {
        final actual = await tx.get(origen.reference);
        final destino = await tx.get(socios.doc(destinoId));
        final a = actual.data();
        final d = destino.data();
        if (a == null ||
            a['eliminado'] == true ||
            a['familia_id'] != datos['familia_id'] ||
            a['es_titular'] != datos['es_titular']) {
          throw StateError(
            'El socio cambió. Actualizá el padrón y volvé a intentar.',
          );
        }
        if (d == null || d['eliminado'] == true || d['es_titular'] != true) {
          throw StateError('El titular seleccionado ya no está disponible.');
        }
        tx.update(actual.reference, {
          'familia_id': destinoId,
          'es_titular': false,
          'modificado_en': FieldValue.serverTimestamp(),
          'modificado_por_uid': usuario?.uid ?? '',
          'modificado_por_email': usuario?.email ?? '',
        });
        tx.set(auditoria.doc(), {
          'accion': 'cambio_familia',
          'socio_id': socioId,
          'dni': a['dni'] ?? socioId,
          'nombre': a['nombre'] ?? '',
          'apellido': a['apellido'] ?? '',
          'familia_id': destinoId,
          'es_titular': false,
          'usuario_uid': usuario?.uid ?? '',
          'usuario_email': usuario?.email ?? '',
          'fecha': FieldValue.serverTimestamp(),
          'cambios': {
            'familia_id': {'anterior': a['familia_id'], 'nuevo': destinoId},
            'es_titular': {'anterior': a['es_titular'], 'nuevo': false},
          },
          'detalle':
              'Reasignación a una familia existente conservando el registro del socio',
        });
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Socio incorporado a la familia correctamente.'),
          ),
        );
      }
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo cambiar la familia: $e')),
        );
    } finally {
      if (mounted) setState(() => _procesando = false);
    }
  }

  void _irAConfigurarPrecios() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => PantallaAdminPrecios(config: widget.config),
      ),
    ).then((_) => _cargarPreciosEnMemoria());
  }

  void _agregarAuditoriaAlBatch({
    required WriteBatch batch,
    required FirebaseFirestore db,
    required String accion,
    required String socioId,
    required Map<String, dynamic> datosSocio,
    Map<String, dynamic>? cambios,
    String? detalle,
  }) {
    final user = ServicioDatosClub.usuarioAuthActual;

    batch.set(ServicioDatosClub.auditoriaSocios.doc(), {
      'accion': accion,
      'socio_id': socioId,
      'dni': (datosSocio['dni'] ?? socioId).toString(),
      'nombre': (datosSocio['nombre'] ?? '').toString(),
      'apellido': (datosSocio['apellido'] ?? '').toString(),
      'familia_id': (datosSocio['familia_id'] ?? '').toString(),
      'es_titular': datosSocio['es_titular'] == true,
      'usuario_email': user?.email ?? 'Desconocido',
      'usuario_uid': user?.uid ?? '',
      'fecha': FieldValue.serverTimestamp(),
      if (cambios != null && cambios.isNotEmpty) 'cambios': cambios,
      if (detalle != null && detalle.trim().isNotEmpty)
        'detalle': detalle.trim(),
    });
  }

  String _valorAuditoriaTexto(dynamic valor) {
    if (valor == null) return "-";
    if (valor is List) return valor.join(", ");
    if (valor is Map) return valor.toString();
    return valor.toString();
  }

  String _resumenCambiosAuditoria(Map<String, dynamic> cambios) {
    if (cambios.isEmpty) return "";

    final lineas = <String>[];

    cambios.forEach((campo, valor) {
      if (valor is Map) {
        final antes = _valorAuditoriaTexto(valor['anterior']);
        final despues = _valorAuditoriaTexto(valor['nuevo']);
        lineas.add("$campo: $antes → $despues");
      }
    });

    return lineas.join("\n");
  }

  final Set<String> _guardandoConvivencia = {};

  Future<void> _registrarConvivencia(
    String socioId, Map<String, dynamic> socio,
  ) async {
    if (_guardandoConvivencia.contains(socioId)) return;
    final anterior = socio['reglas_convivencia_firmadas'] == true;
    final nuevo = !anterior;
    // Capturar referencias antes del diálogo evita cambiar de club al guardar.
    final referencia = ServicioDatosClub.socios.doc(socioId);
    final auditoria = ServicioDatosClub.auditoriaSocios.doc();
    final usuario = ServicioDatosClub.usuarioAuthActual;
    if (usuario == null) return;
    setState(() => _guardandoConvivencia.add(socioId));
    try {
      final confirmar = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(nuevo ? 'Registrar firma de convivencia' : 'Marcar firma pendiente'),
          content: Text(
            '${socio['apellido'] ?? ''}, ${socio['nombre'] ?? ''}\n\n'
            '${nuevo ? '¿Confirmás que este socio firmó las reglas de convivencia?' : '¿Confirmás que querés dejar la firma como pendiente?'}',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('CANCELAR')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('CONFIRMAR')),
          ],
        ),
      );
      if (confirmar != true || !mounted) return;
      await referencia.firestore.runTransaction((tx) async {
        final actual = await tx.get(referencia);
        final datos = actual.data();
        if (datos == null || datos['eliminado'] == true) {
          throw StateError('El socio ya no está disponible.');
        }
        if ((datos['reglas_convivencia_firmadas'] == true) != anterior) {
          throw StateError('Otra persona cambió el estado. Revisá el padrón antes de continuar.');
        }
        tx.update(referencia, {
          'reglas_convivencia_firmadas': nuevo,
          'convivencia_actualizada_en': FieldValue.serverTimestamp(),
          'convivencia_actualizada_por_uid': usuario.uid,
          'convivencia_actualizada_por_email': usuario.email ?? '',
          'modificado_en': FieldValue.serverTimestamp(),
          'modificado_por_uid': usuario.uid,
          'modificado_por_email': usuario.email ?? '',
        });
        tx.set(auditoria, {
          'accion': 'modificacion',
          'socio_id': socioId,
          'dni': datos['dni'] ?? socioId,
          'nombre': datos['nombre'] ?? '',
          'apellido': datos['apellido'] ?? '',
          'familia_id': datos['familia_id'] ?? '',
          'es_titular': datos['es_titular'] == true,
          'usuario_uid': usuario.uid,
          'usuario_email': usuario.email ?? '',
          'fecha': FieldValue.serverTimestamp(),
          'cambios': {'reglas_convivencia_firmadas': {'anterior': anterior, 'nuevo': nuevo}},
          'detalle': 'Registro de firma de reglas de convivencia',
        });
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(nuevo ? 'Firma de convivencia registrada.' : 'Firma de convivencia pendiente.'),
        ));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo guardar: $e')));
      }
    } finally {
      if (mounted) setState(() => _guardandoConvivencia.remove(socioId));
    }
  }

  Future<void> _toggleAptoFisico(String docId, bool valorActual) async {
    try {
      final db = ServicioDatosClub.firestore;
      final doc = await ServicioDatosClub.socios.doc(docId).get();

      if (!doc.exists) {
        throw "No se encontró el socio.";
      }

      final data = doc.data() ?? <String, dynamic>{};
      final nuevoValor = !valorActual;
      final batch = db.batch();

      batch.update(doc.reference, {
        'apto_fisico': nuevoValor,
        'modificado_en': FieldValue.serverTimestamp(),
        'modificado_por_email':
            ServicioDatosClub.usuarioAuthActual?.email ?? 'Desconocido',
        'modificado_por_uid': ServicioDatosClub.usuarioAuthActual?.uid ?? '',
      });

      _agregarAuditoriaAlBatch(
        batch: batch,
        db: db,
        accion: 'modificacion',
        socioId: docId,
        datosSocio: data,
        cambios: {
          'apto_fisico': {'anterior': valorActual, 'nuevo': nuevoValor},
        },
        detalle: 'Cambio de estado de apto físico',
      );

      await batch.commit();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              nuevoValor
                  ? "✅ Apto físico registrado"
                  : "❌ Apto físico marcado como pendiente",
            ),
            backgroundColor: nuevoValor ? Colors.green : Colors.orange,
            duration: const Duration(seconds: 1),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text("Error: $e"), backgroundColor: Colors.red),
        );
      }
    }
  }

  void _editarNotaInterna(String docId, String notaActual) {
    final TextEditingController notaCtrl = TextEditingController(
      text: notaActual,
    );

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text(
          "Nota Interna del Socio",
          style: TextStyle(fontSize: 16),
        ),
        content: TextField(
          controller: notaCtrl,
          maxLines: 3,
          decoration: const InputDecoration(
            hintText: "Ej: Pagó cuota anual, Solo viene martes, etc.",
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text("CANCELAR", style: TextStyle(color: Colors.grey)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: widget.config.colorPrimario,
              foregroundColor: Colors.white,
            ),
            onPressed: () async {
              try {
                final nuevoValor = notaCtrl.text.trim();

                if (nuevoValor == notaActual.trim()) {
                  if (ctx.mounted) Navigator.pop(ctx);
                  return;
                }

                final db = ServicioDatosClub.firestore;
                final doc = await ServicioDatosClub.socios.doc(docId).get();

                if (!doc.exists) {
                  throw "No se encontró el socio.";
                }

                final data = doc.data() ?? <String, dynamic>{};
                final batch = db.batch();

                batch.update(doc.reference, {
                  'notas_internas': nuevoValor,
                  'modificado_en': FieldValue.serverTimestamp(),
                  'modificado_por_email':
                      ServicioDatosClub.usuarioAuthActual?.email ??
                      'Desconocido',
                  'modificado_por_uid':
                      ServicioDatosClub.usuarioAuthActual?.uid ?? '',
                });

                _agregarAuditoriaAlBatch(
                  batch: batch,
                  db: db,
                  accion: 'modificacion',
                  socioId: docId,
                  datosSocio: data,
                  cambios: {
                    'notas_internas': {
                      'anterior': notaActual,
                      'nuevo': nuevoValor,
                    },
                  },
                  detalle: 'Edición de nota interna',
                );

                await batch.commit();

                if (mounted) {
                  if (ctx.mounted) Navigator.pop(ctx);
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text("Nota guardada"),
                      backgroundColor: Colors.green,
                      duration: Duration(seconds: 1),
                    ),
                  );
                }
              } catch (e) {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text("Error al guardar: $e")),
                  );
                }
              }
            },
            child: const Text("GUARDAR"),
          ),
        ],
      ),
    );
  }

  Future<void> _exportarAExcel() async {
    setState(() => _procesando = true);
    try {
      final query = await ServicioDatosClub.socios.get();
      if (query.docs.isEmpty) throw "No hay socios para exportar.";

      var excel = Excel.createExcel();
      String sheetName = "PadronSocios";
      Sheet sheet = excel[sheetName];
      excel.delete('Sheet1');

      List<String> headers = [
        "Apellido",
        "Nombre",
        "DNI",
        "Email",
        "Telefono",
        "Actividad",
        "DNI Titular",
        "Ultimo Pago",
        "Descuento %",
        "Apto Fisico",
        "Notas Internas",
        "Reglas de convivencia firmadas",
      ];
      sheet.appendRow(headers.map((e) => TextCellValue(e)).toList());

      for (var doc in query.docs) {
        var data = doc.data();

        // Los socios dados de baja permanecen en Firestore para auditoría,
        // pero no deben salir en el padrón activo exportado.
        if (data['eliminado'] == true) continue;

        String dni = data['dni'] ?? '';
        String familiaId = data['familia_id'] ?? '';
        bool esTitular = data['es_titular'] == true;
        String dniTitularCell = (!esTitular && familiaId != dni)
            ? familiaId
            : "";

        String descuento = (data['porcentaje_descuento'] ?? 0).toString();
        String aptoFisicoStr = data['apto_fisico'] == true ? "SI" : "NO";
        String notas = data['notas_internas'] ?? '';

        List<CellValue> row = [
          TextCellValue(data['apellido'] ?? ''),
          TextCellValue(data['nombre'] ?? ''),
          TextCellValue(dni),
          TextCellValue(data['email'] ?? ''),
          TextCellValue(data['telefono'] ?? ''),
          TextCellValue(data['actividad'] ?? ''),
          TextCellValue(dniTitularCell),
          TextCellValue(data['ultimo_mes_pago'] ?? ''),
          TextCellValue(descuento),
          TextCellValue(aptoFisicoStr),
          TextCellValue(notas),
          TextCellValue(data['reglas_convivencia_firmadas'] == true ? "SI" : "PENDIENTE"),
        ];
        sheet.appendRow(row);
      }

      var fileBytes = excel.save();
      if (fileBytes != null) {
        String nombreArchivo = 'padron_socios_${DateTime.now().year}.xlsx';

        if (kIsWeb) {
          await FileSaver.instance.saveFile(
            name: nombreArchivo,
            bytes: Uint8List.fromList(fileBytes),
            mimeType: MimeType.microsoftExcel,
          );
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text("✅ Excel descargado exitosamente"),
                backgroundColor: Colors.green,
              ),
            );
          }
        } else if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
          String? rutaSalida = await FilePicker.platform.saveFile(
            dialogTitle: 'Guardar Excel de Padrón',
            fileName: nombreArchivo,
            type: FileType.custom,
            allowedExtensions: ['xlsx'],
          );

          if (rutaSalida != null) {
            File(rutaSalida)
              ..createSync(recursive: true)
              ..writeAsBytesSync(fileBytes);
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text("✅ Excel guardado exitosamente"),
                  backgroundColor: Colors.green,
                ),
              );
            }
          }
        } else {
          final directory = await getApplicationDocumentsDirectory();
          final path = "${directory.path}/$nombreArchivo";
          File(path)
            ..createSync(recursive: true)
            ..writeAsBytesSync(fileBytes);

          await Share.shareXFiles([XFile(path)], text: "Padrón de Socios");
        }
      }
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text("Error: $e"), backgroundColor: Colors.red),
        );
    } finally {
      if (mounted) setState(() => _procesando = false);
    }
  }

  Future<void> _importarDesdeExcel() async {
    try {
      FilePickerResult? result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['xlsx'],
        withData: true,
      );
      if (result == null) return;

      setState(() => _procesando = true);

      var bytes = result.files.single.bytes;
      if (bytes == null && result.files.single.path != null) {
        bytes = File(result.files.single.path!).readAsBytesSync();
      }
      if (bytes == null) throw "No se pudo leer el archivo.";

      var excel = Excel.decodeBytes(bytes);
      var table = excel.tables[excel.tables.keys.first];
      if (table == null) throw "El Excel está vacío.";

      int importados = 0;
      int omitidosExistentes = 0;
      int omitidosInvalidos = 0;
      final dnisProcesados = <String>{};

      final db = ServicioDatosClub.firestore;
      final batchSize = 350;
      WriteBatch batch = db.batch();
      int contadorBatch = 0;

      String getVal(List<dynamic> row, int index) {
        if (index >= row.length) return '';
        var cell = row[index];
        var value = cell?.value;

        if (value == null) return '';
        if (value is double) return value.toInt().toString();
        if (value is int) return value.toString();
        return value.toString().trim();
      }

      for (var i = 1; i < table.rows.length; i++) {
        var row = table.rows[i];

        String apellido = getVal(row, 0);
        String nombre = getVal(row, 1);
        String dni = getVal(row, 2);
        String email = getVal(row, 3);
        String telefono = getVal(row, 4);
        String actividad = getVal(row, 5);
        String dniTitular = getVal(row, 6);
        String ultimoPago = getVal(row, 7);
        String descuentoStr = getVal(row, 8);

        String aptoFisicoStr = getVal(row, 9).toUpperCase();
        String notasInternasStr = getVal(row, 10);

        if (dni.isEmpty ||
            !RegExp(r'^\d+$').hasMatch(dni) ||
            RegExp(r'^0+$').hasMatch(dni)) {
          omitidosInvalidos++;
          continue;
        }

        if (!dnisProcesados.add(dni)) {
          omitidosExistentes++;
          continue;
        }

        final ref = ServicioDatosClub.socios.doc(dni);
        final docSocio = await ref.get();

        // IMPORTANTE:
        // La importación ya no modifica documentos que ya existen.
        // Así un Excel nunca puede pisar accidentalmente un socio activo
        // ni uno que esté en la papelera.
        if (docSocio.exists) {
          omitidosExistentes++;
          continue;
        }

        final queryMismoDni = await ServicioDatosClub.socios
            .where('dni', isEqualTo: dni)
            .limit(1)
            .get();

        if (queryMismoDni.docs.isNotEmpty) {
          omitidosExistentes++;
          continue;
        }

        bool esTitular = true;
        String familiaId = dni;
        if (dniTitular.isNotEmpty) {
          esTitular = false;
          familiaId = dniTitular;
        }

        bool estaAlDia = false;
        if (ultimoPago.isNotEmpty && ultimoPago.contains('-')) {
          try {
            DateTime fechaPago = DateTime.parse("$ultimoPago-01");
            DateTime ahora = DateTime.now();
            int diff =
                (ahora.year * 12 + ahora.month) -
                (fechaPago.year * 12 + fechaPago.month);
            if (diff <= 0) estaAlDia = true;
          } catch (_) {}
        }

        int descuento = int.tryParse(descuentoStr) ?? 0;

        final Map<String, dynamic> datosUsuario = {
          'nombre': nombre,
          'apellido': apellido,
          'dni': dni,
          'email': email,
          'telefono': telefono,
          'actividad': actividad.isEmpty ? 'Cuota Social' : actividad,
          'es_titular': esTitular,
          'familia_id': familiaId,
          'porcentaje_descuento': descuento,
          'busqueda': "$nombre $apellido $dni".toLowerCase(),
          'fecha_alta': FieldValue.serverTimestamp(),
          'creado_el': FieldValue.serverTimestamp(),
          'creado_por_email':
              ServicioDatosClub.usuarioAuthActual?.email ?? 'Desconocido',
          'creado_por_uid': ServicioDatosClub.usuarioAuthActual?.uid ?? '',
          'rol': 'socio',
          'nro_socio': dni,
          'actividades': [actividad.isEmpty ? 'Cuota Social' : actividad],
          'al_dia': false,
          'eliminado': false,
        };

        if (aptoFisicoStr == 'SI' || aptoFisicoStr == 'TRUE') {
          datosUsuario['apto_fisico'] = true;
        } else if (aptoFisicoStr == 'NO' || aptoFisicoStr == 'FALSE') {
          datosUsuario['apto_fisico'] = false;
        } else {
          datosUsuario['apto_fisico'] = false;
        }

        if (row.length > 10) {
          datosUsuario['notas_internas'] = notasInternasStr;
        }

        if (ultimoPago.isNotEmpty) {
          datosUsuario['ultimo_mes_pago'] = ultimoPago;
          datosUsuario['al_dia'] = estaAlDia;
        }

        batch.set(ref, datosUsuario);

        _agregarAuditoriaAlBatch(
          batch: batch,
          db: db,
          accion: 'alta',
          socioId: dni,
          datosSocio: datosUsuario,
          detalle: 'Alta mediante importación de Excel',
        );

        importados++;
        contadorBatch += 2;

        if (contadorBatch >= batchSize) {
          await batch.commit();
          batch = db.batch();
          contadorBatch = 0;
        }
      }

      if (contadorBatch > 0) await batch.commit();

      if (mounted) {
        setState(() => _procesando = false);
        _mostrarResultadoImportacion(
          importados,
          omitidosExistentes,
          omitidosInvalidos,
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _procesando = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text("Error: $e"), backgroundColor: Colors.red),
        );
      }
    }
  }

  void _mostrarResultadoImportacion(
    int importados,
    int omitidosExistentes,
    int omitidosInvalidos,
  ) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("Importación finalizada"),
        content: Text(
          "Nuevos socios importados: $importados\n"
          "Omitidos porque el DNI ya existía: $omitidosExistentes\n"
          "Omitidos por DNI inválido: $omitidosInvalidos\n\n"
          "Por seguridad, ningún DNI existente fue modificado.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text("OK"),
          ),
        ],
      ),
    );
  }

  Future<void> _borrarSocio(String docId, Map<String, dynamic> data) async {
    final bool esTitular = data['es_titular'] == true;
    final String familiaId = esTitular ? docId : (data['familia_id'] ?? docId);
    final motivoCtrl = TextEditingController();
    String? errorMotivo;

    final String? motivo = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setStateDialog) {
            return AlertDialog(
              title: const Text("Dar de baja al socio"),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      "${data['apellido'] ?? ''}, ${data['nombre'] ?? ''}",
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                      ),
                    ),
                    Text(
                      "DNI: ${data['dni'] ?? docId}",
                      style: const TextStyle(color: Colors.grey),
                    ),
                    const SizedBox(height: 15),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: esTitular ? Colors.red[50] : Colors.orange[50],
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: esTitular ? Colors.red : Colors.orange,
                        ),
                      ),
                      child: Text(
                        esTitular
                            ? "ATENCIÓN: es TITULAR. La baja se aplicará a toda su familia, pero ningún registro se borrará definitivamente."
                            : "El socio dejará de aparecer en el padrón activo, pero quedará guardado en la papelera y podrá restaurarse.",
                        style: TextStyle(
                          color: esTitular
                              ? Colors.red[900]
                              : Colors.orange[900],
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(height: 15),
                    TextField(
                      controller: motivoCtrl,
                      maxLines: 3,
                      autofocus: true,
                      decoration: InputDecoration(
                        labelText: "Motivo de la baja *",
                        hintText:
                            "Ej: duplicado, dejó la institución, dato incorrecto...",
                        border: const OutlineInputBorder(),
                        errorText: errorMotivo,
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      "La baja quedará registrada con fecha y usuario administrador.",
                      style: TextStyle(fontSize: 11, color: Colors.grey),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text("CANCELAR"),
                ),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.red,
                    foregroundColor: Colors.white,
                  ),
                  icon: const Icon(Icons.delete_outline),
                  label: const Text("DAR DE BAJA"),
                  onPressed: () {
                    final valor = motivoCtrl.text.trim();
                    if (valor.isEmpty) {
                      setStateDialog(() {
                        errorMotivo = "Ingresá un motivo para continuar";
                      });
                      return;
                    }
                    Navigator.pop(ctx, valor);
                  },
                ),
              ],
            );
          },
        );
      },
    );

    // No hacemos dispose() del controller inmediatamente después de
    // showDialog. En Flutter Web, el Future del diálogo puede completarse
    // mientras la animación de cierre todavía está desmontando widgets.
    // Disponer el controller en ese instante puede provocar assertions
    // del framework durante la desactivación del Overlay.
    if (motivo == null || motivo.trim().isEmpty) return;

    try {
      final db = ServicioDatosClub.firestore;
      final userAdmin = ServicioDatosClub.usuarioAuthActual;
      final String adminEmail = userAdmin?.email ?? 'Desconocido';
      final String adminUid = userAdmin?.uid ?? '';
      final String operacionId =
          '${DateTime.now().millisecondsSinceEpoch}_$docId';

      final Map<String, DocumentSnapshot<Map<String, dynamic>>> documentos = {};

      if (esTitular) {
        final queryFamilia = await ServicioDatosClub.socios
            .where('familia_id', isEqualTo: familiaId)
            .get();

        for (final doc in queryFamilia.docs) {
          documentos[doc.id] = doc;
        }

        final titularDoc = await ServicioDatosClub.socios.doc(docId).get();
        if (titularDoc.exists) {
          documentos[docId] = titularDoc;
        }
      } else {
        final socioDoc = await ServicioDatosClub.socios.doc(docId).get();
        if (socioDoc.exists) {
          documentos[docId] = socioDoc;
        }
      }

      if (documentos.isEmpty) {
        throw "No se encontró el socio a dar de baja.";
      }

      documentos.removeWhere((_, doc) => doc.data()?['eliminado'] == true);
      if (documentos.isEmpty) return;
      final batch = db.batch();

      for (final doc in documentos.values) {
        final datosSocio = doc.data() ?? <String, dynamic>{};

        batch.update(doc.reference, {
          ...cambiosActividadesBaja(datosSocio),
          'eliminado': true,
          'estado_baja': 'eliminado',
          'eliminado_en': FieldValue.serverTimestamp(),
          'eliminado_por_email': adminEmail,
          'eliminado_por_uid': adminUid,
          'motivo_eliminacion': motivo.trim(),
          'baja_operacion_id': operacionId,
        });

        _agregarAuditoriaAlBatch(
          batch: batch,
          db: db,
          accion: 'baja',
          socioId: doc.id,
          datosSocio: datosSocio,
          cambios: {
            'actividades': {
              'anterior': actividadesSocio(datosSocio),
              'nuevo': <String>[],
            },
            'eliminado': {
              'anterior': datosSocio['eliminado'] == true,
              'nuevo': true,
            },
          },
          detalle: motivo.trim(),
        );
      }

      await batch.commit();

      if (mounted) {
        final cantidad = documentos.length;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              cantidad == 1
                  ? "Socio dado de baja. Quedó disponible en la papelera."
                  : "$cantidad integrantes dados de baja. Quedaron disponibles en la papelera.",
            ),
            backgroundColor: Colors.orange[800],
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text("Error al dar de baja: $e")));
      }
    }
  }

  Future<void> _restaurarSocio(String docId, Map<String, dynamic> data) async {
    final bool esTitular = data['es_titular'] == true;
    try {
      final db = ServicioDatosClub.firestore;
      final userAdmin = ServicioDatosClub.usuarioAuthActual;
      final String adminEmail = userAdmin?.email ?? 'Desconocido';
      final String adminUid = userAdmin?.uid ?? '';
      final String operacionId = (data['baja_operacion_id'] ?? '')
          .toString()
          .trim();

      final Map<String, DocumentSnapshot<Map<String, dynamic>>> documentos = {};

      if (esTitular && operacionId.isNotEmpty) {
        final query = await ServicioDatosClub.socios
            .where('baja_operacion_id', isEqualTo: operacionId)
            .get();

        for (final doc in query.docs) {
          final d = doc.data();
          if (d['eliminado'] == true) {
            documentos[doc.id] = doc;
          }
        }
      }

      if (documentos.isEmpty) {
        final socioDoc = await ServicioDatosClub.socios.doc(docId).get();
        if (socioDoc.exists) {
          documentos[docId] = socioDoc;
        }
      }

      documentos.removeWhere((_, doc) => doc.data()?['eliminado'] != true);
      if (documentos.isEmpty) return;
      if (!mounted) return;
      final reinscribir = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Restaurar socios'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Se restaurarán estos socios. Actividades anteriores:',
                ),
                const SizedBox(height: 12),
                for (final doc in documentos.values)
                  Text(
                    "${doc.data()?['apellido'] ?? ''}, ${doc.data()?['nombre'] ?? ''}: ${actividadesAntesBaja(doc.data() ?? {}).where((a) => a.toLowerCase() != 'cuota social').join(', ').isEmpty ? 'Solo Cuota Social' : actividadesAntesBaja(doc.data() ?? {}).join(', ')}",
                  ),
                const SizedBox(height: 12),
                const Text(
                  '¿Querés reinscribirlos en sus actividades anteriores? Si elegís no, quedarán solo con Cuota Social. En ambos casos se conserva la deuda anterior a la baja; los meses completos de baja suman solo Cuota Social.',
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('CANCELAR'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('NO, SOLO CUOTA SOCIAL'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('SÍ, REINSCRIBIR'),
            ),
          ],
        ),
      );
      if (reinscribir == null) return;

      final batch = db.batch();

      for (final doc in documentos.values) {
        final datosSocio = doc.data() ?? <String, dynamic>{};

        final cambiosActividades = cambiosActividadesRestauracion(
          datosSocio,
          reinscribir: reinscribir,
        );
        final actividades = cambiosActividades['actividades'];

        batch.update(doc.reference, {
          ...cambiosActividades,
          'eliminado': false,
          'estado_baja': 'restaurado',
          'restaurado_en': FieldValue.serverTimestamp(),
          'restaurado_por_email': adminEmail,
          'restaurado_por_uid': adminUid,
        });

        _agregarAuditoriaAlBatch(
          batch: batch,
          db: db,
          accion: 'restauracion',
          socioId: doc.id,
          datosSocio: datosSocio,
          cambios: {
            'actividades': {
              'anterior': actividadesSocio(datosSocio),
              'nuevo': actividades,
            },
            'eliminado': {'anterior': true, 'nuevo': false},
          },
          detalle: reinscribir
              ? 'Socio restaurado con sus actividades anteriores'
              : 'Socio restaurado solo con Cuota Social',
        );
      }

      await batch.commit();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              documentos.length == 1
                  ? "Socio restaurado correctamente."
                  : "${documentos.length} integrantes restaurados correctamente.",
            ),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text("Error al restaurar: $e")));
      }
    }
  }

  Future<void> _eliminarSocioDefinitivamente(
    String docId,
    Map<String, dynamic> data,
  ) async {
    if (_procesando) return;

    final nombre = '${data['apellido'] ?? ''}, ${data['nombre'] ?? ''}'.trim();
    final dni = (data['dni'] ?? docId).toString();
    final confirmar = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Eliminar socio definitivamente'),
        content: Text(
          '$nombre\nDNI: $dni\n\n'
          'Se eliminará el registro de la papelera y no se podrá restaurar. '
          'El DNI quedará disponible para volver a dar de alta al socio. '
          'Los movimientos y el historial de auditoría se conservarán. '
          '¿Querés continuar?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: Colors.red,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(Icons.delete_forever),
            label: const Text('Eliminar definitivamente'),
          ),
        ],
      ),
    );
    if (confirmar != true || !mounted) return;

    setState(() => _procesando = true);
    try {
      final socios = ServicioDatosClub.socios;
      final socioRef = socios.doc(docId);
      final actual = await socioRef.get(
        const GetOptions(source: Source.server),
      );
      final actualData = actual.data();
      if (actualData == null || actualData['eliminado'] != true) {
        throw StateError(
          'El socio ya no está en la papelera. Actualizá la lista.',
        );
      }

      final dependientes = await socios
          .where('familia_id', isEqualTo: docId)
          .get(const GetOptions(source: Source.server));
      if (dependientes.docs.any((doc) => doc.id != docId)) {
        throw StateError(
          'Este socio tiene integrantes asociados, incluso puede haberlos en la papelera. '
          'Eliminalos definitivamente o reasignalos antes de borrar al titular.',
        );
      }

      final batch = ServicioDatosClub.firestore.batch();
      batch.delete(socioRef);
      _agregarAuditoriaAlBatch(
        batch: batch,
        db: ServicioDatosClub.firestore,
        accion: 'eliminacion_permanente',
        socioId: docId,
        datosSocio: actualData,
        cambios: {
          'eliminado': {'anterior': true, 'nuevo': 'permanente'},
        },
        detalle: 'Socio eliminado definitivamente desde la papelera',
      );
      await batch.commit();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Socio eliminado definitivamente. El DNI ya puede volver a utilizarse.',
            ),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo eliminar definitivamente: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _procesando = false);
    }
  }

  void _mostrarSociosEliminados() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => Scaffold(
          appBar: AppBar(
            title: const Text("Papelera de Socios"),
            backgroundColor: Colors.grey[900],
            foregroundColor: Colors.white,
          ),
          body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: ServicioDatosClub.socios.snapshots(),
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Text(
                      "No se pudo cargar la papelera:\n${snapshot.error}",
                      textAlign: TextAlign.center,
                    ),
                  ),
                );
              }

              if (!snapshot.hasData) {
                return const Center(child: CircularProgressIndicator());
              }

              final docs = snapshot.data!.docs
                  .where((doc) => doc.data()['eliminado'] == true)
                  .toList();

              docs.sort((a, b) {
                final fechaA = a.data()['eliminado_en'];
                final fechaB = b.data()['eliminado_en'];

                if (fechaA is Timestamp && fechaB is Timestamp) {
                  return fechaB.compareTo(fechaA);
                }
                if (fechaA is Timestamp) return -1;
                if (fechaB is Timestamp) return 1;
                return 0;
              });

              if (docs.isEmpty) {
                return const Center(
                  child: Padding(
                    padding: EdgeInsets.all(30),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.delete_outline,
                          size: 60,
                          color: Colors.grey,
                        ),
                        SizedBox(height: 12),
                        Text(
                          "No hay socios en la papelera.",
                          style: TextStyle(fontSize: 16, color: Colors.grey),
                        ),
                      ],
                    ),
                  ),
                );
              }

              return ListView.separated(
                padding: const EdgeInsets.all(10),
                itemCount: docs.length,
                separatorBuilder: (_, __) => const SizedBox(height: 4),
                itemBuilder: (context, index) {
                  final doc = docs[index];
                  final data = doc.data();
                  final fechaRaw = data['eliminado_en'];

                  String fechaTexto = "Fecha no disponible";
                  if (fechaRaw is Timestamp) {
                    fechaTexto = DateFormat(
                      'dd/MM/yyyy HH:mm',
                    ).format(fechaRaw.toDate());
                  }

                  final String eliminadoPor =
                      (data['eliminado_por_email'] ?? 'Desconocido').toString();
                  final String motivo =
                      (data['motivo_eliminacion'] ?? 'Sin motivo').toString();

                  return Card(
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor: Colors.red[50],
                        child: const Icon(Icons.person_off, color: Colors.red),
                      ),
                      title: Text(
                        "${data['apellido'] ?? ''}, ${data['nombre'] ?? ''}",
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      subtitle: Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text("DNI: ${data['dni'] ?? doc.id}"),
                            Text("Baja: $fechaTexto"),
                            Text("Por: $eliminadoPor"),
                            Text(
                              "Motivo: $motivo",
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                      trailing: Wrap(
                        spacing: 2,
                        children: [
                          IconButton(
                            icon: const Icon(Icons.restore, color: Colors.green),
                            tooltip: "Restaurar socio",
                            onPressed: _procesando
                                ? null
                                : () => _restaurarSocio(doc.id, data),
                          ),
                          IconButton(
                            icon: const Icon(
                              Icons.delete_forever,
                              color: Colors.red,
                            ),
                            tooltip: "Eliminar definitivamente y liberar DNI",
                            onPressed: _procesando
                                ? null
                                : () => _eliminarSocioDefinitivamente(
                                    doc.id,
                                    data,
                                  ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }

  void _mostrarHistorialAuditoria() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => Scaffold(
          appBar: AppBar(
            title: const Text("Historial de Socios"),
            backgroundColor: Colors.grey[900],
            foregroundColor: Colors.white,
          ),
          body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: ServicioDatosClub.auditoriaSocios.snapshots(),
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Text(
                      "No se pudo cargar el historial:\n${snapshot.error}",
                      textAlign: TextAlign.center,
                    ),
                  ),
                );
              }

              if (!snapshot.hasData) {
                return const Center(child: CircularProgressIndicator());
              }

              final docs = snapshot.data!.docs.toList();

              docs.sort((a, b) {
                final fechaA = a.data()['fecha'];
                final fechaB = b.data()['fecha'];

                if (fechaA is Timestamp && fechaB is Timestamp) {
                  return fechaB.compareTo(fechaA);
                }
                if (fechaA is Timestamp) return -1;
                if (fechaB is Timestamp) return 1;
                return 0;
              });

              if (docs.isEmpty) {
                return const Center(
                  child: Padding(
                    padding: EdgeInsets.all(30),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.history, size: 60, color: Colors.grey),
                        SizedBox(height: 12),
                        Text(
                          "Todavía no hay movimientos auditados.",
                          style: TextStyle(fontSize: 16, color: Colors.grey),
                        ),
                      ],
                    ),
                  ),
                );
              }

              return ListView.separated(
                padding: const EdgeInsets.all(10),
                itemCount: docs.length,
                separatorBuilder: (_, __) => const SizedBox(height: 4),
                itemBuilder: (context, index) {
                  final data = docs[index].data();
                  final accion = (data['accion'] ?? 'modificacion').toString();
                  final accionTexto = accion == 'eliminacion_permanente'
                      ? 'ELIMINACIÓN DEFINITIVA'
                      : accion.toUpperCase();
                  final fechaRaw = data['fecha'];

                  String fechaTexto = "Fecha no disponible";
                  if (fechaRaw is Timestamp) {
                    fechaTexto = DateFormat(
                      'dd/MM/yyyy HH:mm',
                    ).format(fechaRaw.toDate());
                  }

                  IconData icono = Icons.edit_note;
                  Color color = Colors.blue;

                  if (accion == 'alta') {
                    icono = Icons.person_add_alt_1;
                    color = Colors.green;
                  } else if (accion == 'baja') {
                    icono = Icons.person_off;
                    color = Colors.red;
                  } else if (accion == 'restauracion') {
                    icono = Icons.restore;
                    color = Colors.orange;
                  } else if (accion == 'eliminacion_permanente') {
                    icono = Icons.delete_forever;
                    color = Colors.red;
                  }

                  final cambiosRaw = data['cambios'];
                  final cambios = cambiosRaw is Map
                      ? Map<String, dynamic>.from(cambiosRaw)
                      : <String, dynamic>{};

                  final resumenCambios = _resumenCambiosAuditoria(cambios);
                  final detalle = (data['detalle'] ?? '').toString();

                  return Card(
                    child: ExpansionTile(
                      leading: CircleAvatar(
                        backgroundColor: color.withOpacity(0.12),
                        child: Icon(icono, color: color),
                      ),
                      title: Text(
                        "${data['apellido'] ?? ''}, ${data['nombre'] ?? ''}",
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      subtitle: Text(
                        "$accionTexto • DNI: ${data['dni'] ?? data['socio_id'] ?? '-'}\n"
                        "$fechaTexto • ${data['usuario_email'] ?? 'Desconocido'}",
                      ),
                      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                      children: [
                        if (detalle.isNotEmpty)
                          Align(
                            alignment: Alignment.centerLeft,
                            child: Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Text(
                                "Detalle: $detalle",
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        if (resumenCambios.isNotEmpty)
                          Align(
                            alignment: Alignment.centerLeft,
                            child: SelectableText(resumenCambios),
                          ),
                        if (detalle.isEmpty && resumenCambios.isEmpty)
                          const Align(
                            alignment: Alignment.centerLeft,
                            child: Text("Sin detalle adicional."),
                          ),
                      ],
                    ),
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }

  Future<void> _generarYCompartirReciboPDF(
    Map<String, dynamic> socioData,
    double montoPagado,
    String mesAbonado,
    String detalleActividades,
  ) async {
    try {
      final pdf = pw.Document();
      final fechaActual = DateFormat('dd/MM/yyyy HH:mm').format(DateTime.now());

      pw.ImageProvider? logoProvider;
      try {
        final ByteData bytes = await rootBundle.load(widget.config.rutaLogo);
        logoProvider = pw.MemoryImage(bytes.buffer.asUint8List());
      } catch (e) {
        print("Error al cargar el logo para el PDF: $e");
      }

      pdf.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a5,
          build: (pw.Context context) {
            return pw.Container(
              padding: const pw.EdgeInsets.all(20),
              decoration: pw.BoxDecoration(
                border: pw.Border.all(color: PdfColors.grey, width: 2),
                borderRadius: const pw.BorderRadius.all(pw.Radius.circular(10)),
              ),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  if (logoProvider != null)
                    pw.Center(
                      child: pw.Container(
                        height: 50,
                        margin: const pw.EdgeInsets.only(bottom: 10),
                        child: pw.Image(logoProvider),
                      ),
                    ),
                  pw.Center(
                    child: pw.Text(
                      widget.config.nombreApp.toUpperCase(),
                      style: pw.TextStyle(
                        fontSize: 24,
                        fontWeight: pw.FontWeight.bold,
                        color: PdfColors.blue900,
                      ),
                    ),
                  ),
                  pw.Center(
                    child: pw.Text(
                      "RECIBO DE PAGO",
                      style: const pw.TextStyle(
                        fontSize: 16,
                        color: PdfColors.grey700,
                      ),
                    ),
                  ),
                  pw.SizedBox(height: 20),
                  pw.Divider(),
                  pw.SizedBox(height: 10),
                  pw.Text(
                    "DATOS DEL SOCIO",
                    style: pw.TextStyle(
                      fontWeight: pw.FontWeight.bold,
                      fontSize: 12,
                    ),
                  ),
                  pw.SizedBox(height: 5),
                  pw.Text(
                    "Nombre: ${socioData['apellido']}, ${socioData['nombre']}",
                  ),
                  pw.Text("DNI / Nro Socio: ${socioData['dni']}"),
                  pw.SizedBox(height: 15),
                  pw.Text(
                    "DETALLE DEL PAGO",
                    style: pw.TextStyle(
                      fontWeight: pw.FontWeight.bold,
                      fontSize: 12,
                    ),
                  ),
                  pw.SizedBox(height: 5),
                  pw.Text("Fecha de Pago: $fechaActual"),
                  pw.Text("Mes Abonado: $mesAbonado"),
                  pw.Text("Conceptos: \n$detalleActividades"),
                  pw.SizedBox(height: 20),
                  pw.Divider(),
                  pw.SizedBox(height: 10),
                  pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Text(
                        "TOTAL ABONADO:",
                        style: pw.TextStyle(
                          fontSize: 18,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                      pw.Text(
                        "\$${montoPagado.toStringAsFixed(0)}",
                        style: pw.TextStyle(
                          fontSize: 18,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColors.green800,
                        ),
                      ),
                    ],
                  ),
                  pw.Spacer(),
                  pw.Divider(color: PdfColors.grey300),
                  pw.Center(
                    child: pw.Text(
                      "Este documento es un comprobante válido de pago.\nGracias por colaborar con el club.",
                      textAlign: pw.TextAlign.center,
                      style: const pw.TextStyle(
                        fontSize: 10,
                        color: PdfColors.grey600,
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      );

      final bytes = await pdf.save();
      String nombreArchivo = "Recibo_${socioData['dni']}_$mesAbonado.pdf";

      if (kIsWeb) {
        await FileSaver.instance.saveFile(
          name: nombreArchivo,
          bytes: bytes,
          mimeType: MimeType.pdf,
        );
      } else if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
        String? rutaSalida = await FilePicker.platform.saveFile(
          dialogTitle: 'Guardar Recibo de Pago',
          fileName: nombreArchivo,
          type: FileType.custom,
          allowedExtensions: ['pdf'],
        );

        if (rutaSalida != null) {
          File(rutaSalida)
            ..createSync(recursive: true)
            ..writeAsBytesSync(bytes);
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text("Recibo guardado exitosamente.")),
            );
          }
        }
      } else {
        final directory = await getApplicationDocumentsDirectory();
        final path = "${directory.path}/$nombreArchivo";
        File(path)
          ..createSync(recursive: true)
          ..writeAsBytesSync(bytes);

        await Share.shareXFiles([
          XFile(path),
        ], text: "Aquí tenés tu recibo de pago de ${widget.config.nombreApp}.");
      }
    } catch (e) {
      rethrow;
    }
  }

  Future<void> _abrirCobro(String docId) async {
    if (_cobroAbierto) return;
    setState(() => _cobroAbierto = true);
    try {
      final doc = await ServicioDatosClub.socios
          .doc(docId)
          .get(const GetOptions(source: Source.server));
      if (!mounted) return;
      final data = doc.data();
      if (data == null || data['eliminado'] == true) {
        throw StateError('El socio no está disponible para cobrar.');
      }
      await _mostrarDialogoCobro(docId, data);
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo abrir el cobro: $e')),
        );
    } finally {
      if (mounted) setState(() => _cobroAbierto = false);
    }
  }

  Future<void> _mostrarDialogoCobro(
    String docId,
    Map<String, dynamic> data,
  ) async {
    String ultimoMesPagoStr = data['ultimo_mes_pago'] ?? '';
    final esPrimerPago = ultimoMesPagoStr.isEmpty;
    final fechaBase = primerMesPendiente(data, DateTime.now());

    DateTime ahora = DateTime.now();
    DateTime mesActual = DateTime(ahora.year, ahora.month, 1);
    DateTime mesA_Pagar = DateTime(fechaBase.year, fechaBase.month, 1);
    bool esDeuda = mesA_Pagar.isBefore(mesActual);
    bool esAdelantado = mesA_Pagar.isAfter(mesActual);

    const meses = [
      "Ene",
      "Feb",
      "Mar",
      "Abr",
      "May",
      "Jun",
      "Jul",
      "Ago",
      "Sep",
      "Oct",
      "Nov",
      "Dic",
    ];
    String nombreMesBase = "${meses[fechaBase.month - 1]} ${fechaBase.year}";

    final listaActividades = conceptosCobroSocio(data);

    final descPorActividad = DescuentosSocio.paraCobro(
      data['descuentos_por_actividad'],
      listaActividades,
    );
    Map<String, TextEditingController> preciosEditables = {};

    for (String act in listaActividades) {
      String actividadLimpia = act.trim();

      double precioBase = 0;
      _preciosCache.forEach((key, value) {
        if (key.toLowerCase() == actividadLimpia.toLowerCase())
          precioBase = value;
      });

      preciosEditables[actividadLimpia] = TextEditingController(
        text: precioBase.toStringAsFixed(0),
      );
    }

    int cantidadMesesAPagar = 1;
    String metodoPago = 'Efectivo';
    bool guardando = false;
    bool intentoEnviado = false;
    final operacionId = ServicioDatosClub.movimientos.doc().id;

    await showDialog(
      barrierDismissible: false,
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setStateDialog) {
            final mesesCobrables = mesesPorActividad(
              data,
              fechaBase,
              cantidadMesesAPagar,
            );
            double montoTotalFinal = 0;
            descPorActividad.forEach((act, desc) {
              double precioIngresado =
                  double.tryParse(preciosEditables[act]?.text ?? '0') ?? 0;
              montoTotalFinal +=
                  (precioIngresado - (precioIngresado * desc / 100)) *
                  (mesesCobrables[act] ?? 0);
            });

            return PopScope(
              canPop: !guardando,
              child: AlertDialog(
                title: Row(
                  children: [
                    const Icon(Icons.payments, color: Colors.green),
                    const SizedBox(width: 10),
                    const Text("Registrar Cobro"),
                  ],
                ),
                content: AbsorbPointer(
                  absorbing: guardando || intentoEnviado,
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          "${data['apellido']}, ${data['nombre']}",
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
                          ),
                        ),
                        const Divider(),
                        if (data['fecha_ultimo_cobro_real'] is Timestamp)
                          Text(
                            'Último cobro registrado: ${DateFormat('dd/MM/yyyy HH:mm').format((data['fecha_ultimo_cobro_real'] as Timestamp).toDate())}. Si buscás el comprobante, reimprimilo desde Caja y Finanzas.',
                          ),
                        if (esPrimerPago)
                          Container(
                            margin: const EdgeInsets.only(bottom: 5),
                            padding: const EdgeInsets.all(5),
                            decoration: BoxDecoration(
                              color: Colors.blue[50],
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: const Text(
                              "🔵 Primer cobro (desde alta)",
                              style: TextStyle(
                                fontSize: 11,
                                color: Colors.blue,
                              ),
                            ),
                          ),

                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: Colors.yellow[50],
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: Colors.yellow[700]!),
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.calendar_month,
                                size: 20,
                                color: Colors.orange,
                              ),
                              const SizedBox(width: 8),
                              const Expanded(
                                child: Text(
                                  "Meses a cobrar:",
                                  style: TextStyle(fontWeight: FontWeight.bold),
                                ),
                              ),
                              DropdownButton<int>(
                                value: cantidadMesesAPagar,
                                underline: const SizedBox(),
                                items:
                                    List.generate(
                                      mesesCobroAnulados(data).isEmpty ? 12 : 1,
                                      (i) => i + 1,
                                    ).map((e) {
                                      return DropdownMenuItem<int>(
                                        value: e,
                                        child: Text(
                                          "$e mes${e > 1 ? 'es' : ''}",
                                          style: const TextStyle(
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      );
                                    }).toList(),
                                onChanged: (val) {
                                  setStateDialog(() {
                                    cantidadMesesAPagar = val!;
                                  });
                                },
                              ),
                            ],
                          ),
                        ),
                        if (mesesCobroAnulados(data).isNotEmpty)
                          const Padding(
                            padding: EdgeInsets.only(top: 8),
                            child: Text(
                              'Hay un mes anulado pendiente. Se cobrará de a un mes para evitar duplicar pagos.',
                            ),
                          ),
                        const SizedBox(height: 10),

                        Row(
                          children: [
                            const Text(
                              "Inicia desde: ",
                              style: TextStyle(fontSize: 14),
                            ),
                            Text(
                              nombreMesBase,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.bold,
                                color: widget.config.colorPrimario,
                              ),
                            ),
                          ],
                        ),
                        if (esDeuda)
                          const Text(
                            "⚠️ RECUPERANDO DEUDA",
                            style: TextStyle(
                              color: Colors.red,
                              fontWeight: FontWeight.bold,
                              fontSize: 12,
                            ),
                          ),
                        if (esAdelantado)
                          const Text(
                            "🟢 PAGO ADELANTADO",
                            style: TextStyle(
                              color: Colors.green,
                              fontWeight: FontWeight.bold,
                              fontSize: 12,
                            ),
                          ),
                        const SizedBox(height: 15),
                        const Text(
                          "Actividades (Precio x 1 Mes):",
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                            color: Colors.grey,
                          ),
                        ),
                        const SizedBox(height: 5),

                        if (historialBajas(data).isNotEmpty)
                          const Text(
                            'Se conserva la deuda previa. Durante la baja se suma solo Cuota Social; cada actividad muestra sus meses cobrables.',
                          ),
                        ...listaActividades.map((actividadCruda) {
                          String act = actividadCruda.trim();
                          int descActual = descPorActividad[act] ?? 0;

                          return Container(
                            margin: const EdgeInsets.symmetric(vertical: 4),
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: Colors.grey[100],
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: Colors.grey[300]!),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  flex: 2,
                                  child: Text(
                                    "$act (${mesesCobrables[act] ?? 0} mes/es)",
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 13,
                                    ),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                Expanded(
                                  flex: 2,
                                  child: Container(
                                    height: 35,
                                    margin: const EdgeInsets.symmetric(
                                      horizontal: 5,
                                    ),
                                    child: TextField(
                                      controller: preciosEditables[act],
                                      keyboardType: TextInputType.number,
                                      decoration: InputDecoration(
                                        prefixText: "\$ ",
                                        contentPadding:
                                            const EdgeInsets.symmetric(
                                              horizontal: 5,
                                              vertical: 0,
                                            ),
                                        filled: true,
                                        fillColor: Colors.white,
                                        border: OutlineInputBorder(
                                          borderRadius: BorderRadius.circular(
                                            5,
                                          ),
                                          borderSide: BorderSide(
                                            color: Colors.grey[400]!,
                                          ),
                                        ),
                                      ),
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                      ),
                                      onChanged: (val) {
                                        setStateDialog(() {});
                                      },
                                    ),
                                  ),
                                ),
                                Expanded(
                                  flex: 2,
                                  child: Container(
                                    height: 35,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      borderRadius: BorderRadius.circular(5),
                                      border: Border.all(
                                        color: Colors.grey[400]!,
                                      ),
                                    ),
                                    child: DropdownButtonHideUnderline(
                                      child: DropdownButton<int>(
                                        isExpanded: true,
                                        value: descActual,
                                        icon: const Icon(
                                          Icons.arrow_drop_down,
                                          size: 16,
                                        ),
                                        items: DescuentosSocio.opciones.map((
                                          d,
                                        ) {
                                          return DropdownMenuItem<int>(
                                            value: d,
                                            child: Text(
                                              d == 100
                                                  ? "Beca"
                                                  : (d == 0
                                                        ? "Sin Desc."
                                                        : "$d%"),
                                              style: TextStyle(
                                                fontSize: 11,
                                                color: d == 100
                                                    ? Colors.green
                                                    : Colors.black,
                                                fontWeight: d == 100
                                                    ? FontWeight.bold
                                                    : FontWeight.normal,
                                              ),
                                            ),
                                          );
                                        }).toList(),
                                        onChanged: (val) {
                                          setStateDialog(() {
                                            descPorActividad[act] = val!;
                                          });
                                        },
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        }).toList(),
                        const SizedBox(height: 10),
                        DropdownButtonFormField<String>(
                          initialValue: metodoPago,
                          decoration: const InputDecoration(
                            labelText: 'Medio de pago',
                            border: OutlineInputBorder(),
                          ),
                          items:
                              [
                                    'Efectivo',
                                    'Mercado Pago',
                                    'Transferencia',
                                    'Tarjeta',
                                  ]
                                  .map(
                                    (medio) => DropdownMenuItem(
                                      value: medio,
                                      child: Text(medio),
                                    ),
                                  )
                                  .toList(),
                          onChanged: (valor) {
                            if (valor != null)
                              setStateDialog(() => metodoPago = valor);
                          },
                        ),
                        const SizedBox(height: 10),
                        const Text(
                          'Al confirmar el pago, los descuentos y becas quedan guardados para los próximos cobros. Elegí "Sin Desc." para quitarlos.',
                          style: TextStyle(fontSize: 12),
                        ),
                        const SizedBox(height: 8),
                        const Divider(thickness: 2),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text(
                              "TOTAL A COBRAR:",
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 14,
                              ),
                            ),
                            Text(
                              "\$${montoTotalFinal.toStringAsFixed(0)}",
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 22,
                                color: Colors.green,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: guardando ? null : () => Navigator.pop(ctx),
                    child: const Text("CANCELAR"),
                  ),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.green,
                      foregroundColor: Colors.white,
                    ),
                    icon: const Icon(Icons.check),
                    label: Text(
                      guardando ? 'REGISTRANDO COBRO…' : 'CONFIRMAR PAGO',
                    ),
                    onPressed: guardando
                        ? null
                        : () async {
                            if (guardando ||
                                !montoTotalFinal.isFinite ||
                                montoTotalFinal < 0)
                              return;
                            setStateDialog(() => guardando = true);
                            final fin = DateTime(
                              fechaBase.year,
                              fechaBase.month + cantidadMesesAPagar - 1,
                            );
                            final periodo =
                                '$nombreMesBase a ${meses[fin.month - 1]} ${fin.year}';
                            final adelanta = fin.isAfter(mesActual);
                            final confirmar = await showDialog<bool>(
                              context: ctx,
                              builder: (confirmContext) => AlertDialog(
                                title: Text(
                                  adelanta
                                      ? 'Confirmar pago adelantado'
                                      : 'Confirmar cobro',
                                ),
                                content: Text(
                                  '${data['apellido']}, ${data['nombre']}\nPeríodo: $periodo\nTotal: \$${montoTotalFinal.toStringAsFixed(2)} · $metodoPago\n\n${adelanta ? "Incluye meses futuros. Verificá que el socio quiera adelantarlos.\n\n" : ""}Si ya registraste este pago, cancelá y buscá el comprobante en Caja y Finanzas.',
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () =>
                                        Navigator.pop(confirmContext, false),
                                    child: const Text('Volver'),
                                  ),
                                  FilledButton(
                                    onPressed: () =>
                                        Navigator.pop(confirmContext, true),
                                    child: const Text('Registrar este pago'),
                                  ),
                                ],
                              ),
                            );
                            if (!ctx.mounted) return;
                            if (confirmar != true) {
                              setStateDialog(() => guardando = false);
                              return;
                            }
                            setStateDialog(() => intentoEnviado = true);
                            final registrado = await _procesarPago(
                              docId,
                              data,
                              fechaBase,
                              Map<String, int>.from(descPorActividad),
                              preciosEditables,
                              nombreMesBase,
                              cantidadMesesAPagar,
                              metodoPago,
                              operacionId,
                            );
                            if (!ctx.mounted) return;
                            if (registrado) {
                              Navigator.pop(ctx);
                            } else {
                              setStateDialog(() => guardando = false);
                            }
                          },
                  ),
                ],
              ),
            );
          },
        );
      },
    );
    for (final controller in preciosEditables.values) {
      controller.dispose();
    }
  }

  Future<bool> _procesarPago(
    String docId,
    Map<String, dynamic> socioData,
    DateTime mesBasePagado,
    Map<String, int> descuentosActividades,
    Map<String, TextEditingController> preciosEditables,
    String nombreMesFormateado,
    int cantidadMeses,
    String metodoPago,
    String operacionId,
  ) async {
    bool pagoConfirmado = false;
    try {
      final db = ServicioDatosClub.firestore;
      final userAdmin = ServicioDatosClub.usuarioAuthActual;

      DateTime mesFinalCubierto = DateTime(
        mesBasePagado.year,
        mesBasePagado.month + (cantidadMeses - 1),
        1,
      );

      final mesFinalStr = mesCuota(mesFinalCubierto);
      final ultimoAnterior = (socioData['ultimo_mes_pago'] ?? '').toString();
      final nuevoUltimoMesStr = ultimoAnterior.compareTo(mesFinalStr) > 0
          ? ultimoAnterior
          : mesFinalStr;
      final mesesPagados = {
        for (var i = 0; i < cantidadMeses; i++)
          mesCuota(DateTime(mesBasePagado.year, mesBasePagado.month + i)),
      };
      final anuladosRestantes = mesesCobroAnulados(
        socioData,
      ).where((mes) => !mesesPagados.contains(mes)).toList();
      final siguientePendiente = primerMesPendiente({
        ...socioData,
        'ultimo_mes_pago': nuevoUltimoMesStr,
        'meses_cobro_anulados': anuladosRestantes,
      }, DateTime.now());
      final ahora = DateTime.now();
      final alDia = siguientePendiente.isAfter(
        DateTime(ahora.year, ahora.month),
      );

      final socioRef = ServicioDatosClub.socios.doc(docId);
      final movimientos = ServicioDatosClub.movimientos;
      final auditoria = ServicioDatosClub.auditoriaSocios;
      final escrituras =
          <DocumentReference<Map<String, dynamic>>, Map<String, dynamic>>{};

      final descuentosAnteriores = DescuentosSocio.leer(
        socioData['descuentos_por_actividad'],
      );
      final descuentosGuardados = {
        ...descuentosAnteriores,
        ...DescuentosSocio.leer(descuentosActividades),
      };
      final cambiosSocio = <String, dynamic>{
        'descuentos_por_actividad': descuentosGuardados,
        'ultimo_mes_pago': nuevoUltimoMesStr,
        'meses_cobro_anulados': anuladosRestantes,
        'al_dia': alDia,
        'porcentaje_descuento': 0,
        'fecha_ultimo_cobro_real': FieldValue.serverTimestamp(),
        'ultima_operacion_cobro': operacionId,
      };

      double montoTotalRecibo = 0;
      List<String> detallesParaElPDF = [];

      final mesesCobrables = mesesPorActividad(
        socioData,
        mesBasePagado,
        cantidadMeses,
      );
      descuentosActividades.forEach((actividad, descuento) {
        final mesesActividad = mesesCobrables[actividad] ?? 0;
        if (mesesActividad == 0) return;
        double precioElegido =
            double.tryParse(preciosEditables[actividad]?.text ?? '0') ?? 0;

        if (!precioElegido.isFinite || precioElegido < 0) {
          throw StateError('El precio de $actividad no es válido.');
        }
        double subtotalMensual =
            precioElegido - (precioElegido * descuento / 100);
        double subtotalTotal = subtotalMensual * mesesActividad;

        montoTotalRecibo += subtotalTotal;

        String etiquetaDescuento = descuento > 0 ? " ($descuento% OFF)" : "";
        String etiquetaMeses = mesesActividad > 1
            ? " (x$mesesActividad meses)"
            : "";

        detallesParaElPDF.add(
          "• $actividad$etiquetaMeses$etiquetaDescuento: \$${subtotalTotal.toStringAsFixed(0)}",
        );

        final mesesDelConcepto = mesesDeActividad(
          socioData,
          actividad,
          mesBasePagado,
          cantidadMeses,
        );
        escrituras[movimientos.doc()] = {
          'operacion_cobro': operacionId,
          'tipo': 'ingreso',
          'monto': subtotalTotal,
          'metodo': subtotalTotal == 0
              ? 'Sin movimiento de dinero'
              : metodoPago,
          'fecha_registro': FieldValue.serverTimestamp(),
          'admin_uid': userAdmin?.uid ?? '',
          'fecha': FieldValue.serverTimestamp(),
          'concepto':
              "Cobro de $mesesActividad mes(es) - $actividad$etiquetaDescuento",
          'categoria': 'Cuotas',
          'socio_id': docId,
          'socio_nombre': "${socioData['apellido']} ${socioData['nombre']}",
          'admin_email': userAdmin?.email ?? 'Desconocido',
          'mes_correspondiente': mesesDelConcepto.last,
          'meses_correspondientes': mesesDelConcepto,
        };
      });

      if (escrituras.isEmpty) throw StateError('No hay conceptos para cobrar.');
      await db.runTransaction((tx) async {
        final registro = await tx.get(auditoria.doc(operacionId));
        if (registro.exists) return;
        final actual = await tx.get(socioRef);
        final estado = ControlCobroSocio.validar(
          actual.data(),
          socioData,
          operacionId,
        );
        if (estado == EstadoCobro.yaRegistrado) return;
        tx.update(socioRef, cambiosSocio);
        for (final entrada in escrituras.entries) {
          tx.set(entrada.key, entrada.value);
        }
        tx.set(auditoria.doc(operacionId), {
          'accion': 'cobro',
          'socio_id': docId,
          'dni': socioData['dni'] ?? docId,
          'nombre': socioData['nombre'] ?? '',
          'apellido': socioData['apellido'] ?? '',
          'familia_id': socioData['familia_id'] ?? '',
          'es_titular': socioData['es_titular'] == true,
          'usuario_uid': userAdmin?.uid ?? '',
          'usuario_email': userAdmin?.email ?? '',
          'fecha': FieldValue.serverTimestamp(),
          'operacion_cobro': operacionId,
          'meses_cobrados': mesesPagados.toList()..sort(),
          'detalle':
              'Cobro confirmado: $nombreMesFormateado, $cantidadMeses mes(es)',
          'cambios': {
            'ultimo_mes_pago': {
              'anterior': socioData['ultimo_mes_pago'],
              'nuevo': nuevoUltimoMesStr,
            },
            'descuentos_por_actividad': {
              'anterior': descuentosAnteriores,
              'nuevo': descuentosGuardados,
            },
          },
        });
      });

      pagoConfirmado = true;
      if (!mounted) return true;
      final emitir = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: const Text('Pago registrado correctamente'),
          content: Text(
            'Se guardó el cobro de $nombreMesFormateado por $cantidadMeses mes(es).\n\nNo hace falta volver a cobrar. También podés reimprimir el comprobante desde Caja y Finanzas.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cerrar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Obtener comprobante'),
            ),
          ],
        ),
      );
      if (emitir != true) return true;

      String textoMesPdf = cantidadMeses == 1
          ? nombreMesFormateado
          : "$nombreMesFormateado (Adelanto de $cantidadMeses meses)";

      await _generarYCompartirReciboPDF(
        socioData,
        montoTotalRecibo,
        textoMesPdf,
        detallesParaElPDF.join("\n"),
      );
      return true;
    } catch (e) {
      if (mounted) {
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(
              pagoConfirmado
                  ? 'El pago ya está registrado'
                  : 'No se confirmó el cobro',
            ),
            content: Text(
              pagoConfirmado
                  ? 'No vuelvas a cobrar. Podés reimprimir el comprobante desde Caja y Finanzas.'
                  : '$e\n\nPodés reintentar esta misma operación. Si cerrás el formulario, revisá los movimientos antes de abrir un nuevo cobro.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Entendido'),
              ),
            ],
          ),
        );
      }
      return pagoConfirmado;
    }
  }

  Map<String, dynamic> _obtenerEstado(Map<String, dynamic> data) {
    String ultimoMes = data['ultimo_mes_pago'] ?? '';
    if (ultimoMes.isEmpty && mesesCobroAnulados(data).isEmpty) {
      return {'texto': 'SIN PAGO', 'color': Colors.grey};
    }
    try {
      final siguiente = primerMesPendiente(data, DateTime.now());
      DateTime fechaPago = DateTime(siguiente.year, siguiente.month - 1, 1);
      DateTime ahora = DateTime.now();
      int diff =
          (ahora.year * 12 + ahora.month) -
          (fechaPago.year * 12 + fechaPago.month);
      if (diff <= 0) return {'texto': 'AL DÍA', 'color': Colors.green};
      if (diff == 1 && ahora.day <= 10)
        return {'texto': 'VENCE EL 10', 'color': Colors.lightGreen};
      return {'texto': 'DEUDA ($diff meses)', 'color': Colors.red};
    } catch (e) {
      return {'texto': 'ERROR', 'color': Colors.grey};
    }
  }

  // --- NUEVA PANTALLA INFERIOR PARA FILTROS ---
  void _mostrarFiltros() {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setStateSheet) {
            // Se arman las opciones de actividades leyendo los precios configurados
            List<String> opcionesActividades = ['Todas', ..._preciosCache.keys];
            opcionesActividades = opcionesActividades
                .toSet()
                .toList(); // Evita repetidos

            if (!opcionesActividades.contains(_filtroActividad)) {
              _filtroActividad = 'Todas'; // Reset de seguridad
            }

            return Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    "Filtrar Padrón",
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 20),
                  const Text(
                    "Estado de Pago",
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: Colors.grey,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 10,
                    children: ['Todos', 'Al Día', 'Con Deuda'].map((estado) {
                      return ChoiceChip(
                        label: Text(estado),
                        selected: _filtroEstado == estado,
                        selectedColor: widget.config.colorPrimario.withOpacity(
                          0.3,
                        ),
                        onSelected: (val) {
                          setStateSheet(() => _filtroEstado = estado);
                          setState(
                            () {},
                          ); // Actualiza la pantalla principal atrás
                        },
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 20),
                  const Text(
                    "Actividad",
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: Colors.grey,
                    ),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    value: _filtroActividad,
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    isExpanded: true,
                    items: opcionesActividades.map((act) {
                      return DropdownMenuItem(value: act, child: Text(act));
                    }).toList(),
                    onChanged: (val) {
                      if (val != null) {
                        setStateSheet(() => _filtroActividad = val);
                        setState(
                          () {},
                        ); // Actualiza la pantalla principal atrás
                      }
                    },
                  ),
                  const SizedBox(height: 30),
                  SizedBox(
                    width: double.infinity,
                    height: 45,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: widget.config.colorPrimario,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text("APLICAR FILTROS"),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    bool hayFiltrosActivos =
        (_filtroEstado != 'Todos' || _filtroActividad != 'Todas');

    return Scaffold(
      appBar: AppBar(
        title: const Text("Gestión de Socios"),
        backgroundColor: Colors.grey[900],
        foregroundColor: Colors.white,
        actions: [
          if (_procesando)
            const Padding(
              padding: EdgeInsets.all(10),
              child: CircularProgressIndicator(color: Colors.white),
            )
          else ...[
            IconButton(
              icon: const Icon(Icons.download),
              tooltip: "Exportar",
              onPressed: _exportarAExcel,
            ),
            IconButton(
              icon: const Icon(Icons.upload_file),
              tooltip: "Importar",
              onPressed: _importarDesdeExcel,
            ),
          ],
          IconButton(
            icon: const Icon(Icons.history),
            tooltip: "Historial de cambios",
            onPressed: _mostrarHistorialAuditoria,
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline),
            tooltip: "Papelera de socios",
            onPressed: _mostrarSociosEliminados,
          ),
          IconButton(
            icon: const Icon(Icons.price_change),
            tooltip: "Precios",
            onPressed: _irAConfigurarPrecios,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: widget.config.colorPrimario,
        icon: const Icon(Icons.group_add),
        label: const Text("NUEVA FAMILIA"),
        onPressed: () => _irAFormularioFamilia(familiaId: null),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(10.0),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    decoration: const InputDecoration(
                      hintText: "Buscar por Apellido, Nombre o DNI...",
                      prefixIcon: Icon(Icons.search),
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: (val) =>
                        setState(() => _busqueda = val.toLowerCase()),
                  ),
                ),
                const SizedBox(width: 10),
                // Botón de Filtros
                Container(
                  decoration: BoxDecoration(
                    color: hayFiltrosActivos
                        ? widget.config.colorPrimario
                        : Colors.grey[200],
                    borderRadius: BorderRadius.circular(5),
                    border: Border.all(color: Colors.grey),
                  ),
                  child: IconButton(
                    icon: Icon(
                      Icons.filter_alt,
                      color: hayFiltrosActivos ? Colors.white : Colors.black87,
                    ),
                    tooltip: "Filtros",
                    onPressed: _mostrarFiltros,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: StreamBuilder<QuerySnapshot>(
              stream: ServicioDatosClub.socios.orderBy('apellido').snapshots(),
              builder: (context, snapshot) {
                if (!snapshot.hasData)
                  return const Center(child: CircularProgressIndicator());
                var docs = snapshot.data!.docs;

                // --- LÓGICA DE FILTRADO ---
                docs = docs.where((d) {
                  final data = d.data() as Map<String, dynamic>;

                  // Los socios dados de baja no se muestran en el padrón activo.
                  if (data['eliminado'] == true) return false;

                  // 1. Filtro por Búsqueda de Texto
                  if (_busqueda.isNotEmpty) {
                    String busquedaStr =
                        "${data['nombre']} ${data['apellido']} ${data['dni']} ${data['busqueda']}"
                            .toLowerCase();
                    if (!busquedaStr.contains(_busqueda)) return false;
                  }

                  // 2. Filtro por Estado de Pago
                  if (_filtroEstado != 'Todos') {
                    final estado = _obtenerEstado(data);
                    if (_filtroEstado == 'Al Día') {
                      if (estado['texto'] != 'AL DÍA' &&
                          estado['texto'] != 'VENCE EL 10') {
                        return false;
                      }
                    } else if (_filtroEstado == 'Con Deuda') {
                      if (!estado['texto'].toString().contains('DEUDA') &&
                          estado['texto'] != 'SIN PAGO') {
                        return false;
                      }
                    }
                  }

                  // 3. Filtro por Actividad
                  if (_filtroActividad != 'Todas') {
                    List<String> acts = _obtenerActividadesSocio(data);
                    bool tieneLaActividad = acts.any(
                      (a) => a.toLowerCase() == _filtroActividad.toLowerCase(),
                    );
                    if (!tieneLaActividad) return false;
                  }

                  return true;
                }).toList();

                if (docs.isEmpty)
                  return const Center(
                    child: Text("No se encontraron socios con esos filtros."),
                  );

                return ListView.builder(
                  padding: const EdgeInsets.only(bottom: 80),
                  itemCount: docs.length,
                  itemBuilder: (context, index) {
                    final doc = docs[index];
                    final data = doc.data() as Map<String, dynamic>;
                    final id = doc.id;
                    final estado = _obtenerEstado(data);
                    final esTitular = data['es_titular'] == true;
                    final familiaIdParaEditar = esTitular
                        ? id
                        : (data['familia_id'] ?? '');

                    int desc = (data['porcentaje_descuento'] ?? 0).toInt();
                    bool tieneAptoFisico = data['apto_fisico'] == true;
                    String notaInterna = data['notas_internas'] ?? '';

                    List<String> listaActs = _obtenerActividadesSocio(data);
                    String txtActividades = listaActs.join(', ');
                    final antiguedad = _textoAntiguedadSocio(data);

                    return Card(
                      margin: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      elevation: 3,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: esTitular
                            ? BorderSide(
                                color: widget.config.colorPrimario.withOpacity(
                                  0.5,
                                ),
                                width: 1.5,
                              )
                            : BorderSide.none,
                      ),
                      child: Column(
                        children: [
                          ListTile(
                            contentPadding: const EdgeInsets.only(
                              left: 10,
                              right: 10,
                              top: 5,
                              bottom: 0,
                            ),
                            leading: CircleAvatar(
                              backgroundColor: Colors.grey[200],
                              child:
                                  (data['foto_url'] != null &&
                                      data['foto_url'] != '')
                                  ? ClipOval(
                                      child: Image.network(
                                        data['foto_url'],
                                        width: 40,
                                        height: 40,
                                        fit: BoxFit.cover,
                                        errorBuilder:
                                            (context, error, stackTrace) {
                                              return Icon(
                                                esTitular
                                                    ? Icons.star
                                                    : Icons.person,
                                                color: esTitular
                                                    ? Colors.orange
                                                    : Colors.grey,
                                              );
                                            },
                                      ),
                                    )
                                  : Icon(
                                      esTitular ? Icons.star : Icons.person,
                                      color: esTitular
                                          ? Colors.orange
                                          : Colors.grey,
                                    ),
                            ),
                            title: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    "${data['apellido']}, ${data['nombre']}",
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      color: esTitular
                                          ? Colors.black
                                          : Colors.grey[700],
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                if (desc > 0) ...[
                                  const SizedBox(width: 5),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 4,
                                      vertical: 1,
                                    ),
                                    decoration: BoxDecoration(
                                      color: desc == 100
                                          ? Colors.green
                                          : Colors.orange,
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(
                                      desc == 100 ? "BECADO" : "-$desc%",
                                      style: const TextStyle(
                                        fontSize: 9,
                                        color: Colors.white,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            subtitle: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const SizedBox(height: 4),
                                Text(
                                  "$txtActividades • DNI: ${data['dni']}",
                                  style: const TextStyle(fontSize: 12),
                                ),
                                Text(
                                  antiguedad,
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: antiguedad.contains(
                                      'no registrada',
                                    )
                                        ? Colors.orange[800]
                                        : Colors.grey[700],
                                  ),
                                ),
                                if (esTitular) ...[
                                  const SizedBox(height: 2),
                                  Text(
                                    "TITULAR FAMILIA",
                                    style: TextStyle(
                                      fontSize: 10,
                                      color: widget.config.colorPrimario,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            trailing: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: estado['color'],
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                estado['texto'],
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ),

                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            child: InkWell(
                              onTap: () => _editarNotaInterna(id, notaInterna),
                              child: Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 8,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.yellow[100],
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: Colors.yellow[600]!,
                                    width: 0.5,
                                  ),
                                ),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Icon(
                                      Icons.sticky_note_2,
                                      size: 16,
                                      color: Colors.orange[800],
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        notaInterna.isEmpty
                                            ? "+ Agregar nota interna..."
                                            : notaInterna,
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontStyle: notaInterna.isEmpty
                                              ? FontStyle.italic
                                              : FontStyle.normal,
                                          color: notaInterna.isEmpty
                                              ? Colors.grey[600]
                                              : Colors.black87,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),

                          const Divider(height: 1, color: Colors.black12),
                          Container(
                            decoration: BoxDecoration(
                              color: Colors.grey[50],
                              borderRadius: const BorderRadius.vertical(
                                bottom: Radius.circular(12),
                              ),
                            ),
                            child: SizedBox(
                              width: double.infinity,
                              child: Wrap(
                              alignment: WrapAlignment.spaceEvenly,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                TextButton.icon(
                                  style: TextButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                    ),
                                    minimumSize: Size.zero,
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                  ),
                                  icon: Icon(
                                    tieneAptoFisico
                                        ? Icons.health_and_safety
                                        : Icons.health_and_safety_outlined,
                                    size: 18,
                                    color: tieneAptoFisico
                                        ? Colors.blue
                                        : Colors.grey,
                                  ),
                                  label: Text(
                                    "Apto",
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: tieneAptoFisico
                                          ? Colors.blue
                                          : Colors.grey,
                                      fontWeight: tieneAptoFisico
                                          ? FontWeight.bold
                                          : FontWeight.normal,
                                    ),
                                  ),
                                  onPressed: () =>
                                      _toggleAptoFisico(id, tieneAptoFisico),
                                ),
                                TextButton.icon(
                                  onPressed: _guardandoConvivencia.contains(id)
                                      ? null
                                      : () => _registrarConvivencia(id, data),
                                  icon: Icon(
                                    data['reglas_convivencia_firmadas'] == true
                                        ? Icons.assignment_turned_in
                                        : Icons.assignment_outlined,
                                    size: 18,
                                  ),
                                  label: Text(data['reglas_convivencia_firmadas'] == true
                                      ? 'Reglas: firmadas' : 'Reglas: pendiente'),
                                  style: TextButton.styleFrom(
                                    foregroundColor: data['reglas_convivencia_firmadas'] == true
                                        ? Colors.green.shade700 : Colors.grey.shade700,
                                    textStyle: const TextStyle(fontSize: 12),
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.payments, size: 22),
                                  color: Colors.green,
                                  tooltip: "Cobrar",
                                  onPressed: () =>
                                      _abrirCobro(id),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.edit, size: 22),
                                  color: Colors.blue,
                                  tooltip: "Editar",
                                  onPressed: () => _irAFormularioFamilia(
                                    familiaId: familiaIdParaEditar,
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.family_restroom, size: 22),
                                  tooltip: 'Cambiar de familia',
                                  onPressed: _procesando ? null : () => _cambiarFamilia(id),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.delete, size: 22),
                                  color: Colors.red,
                                  tooltip: "Eliminar",
                                  onPressed: () => _borrarSocio(id, data),
                                ),
                              ],
                            ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
