import 'package:cloud_firestore/cloud_firestore.dart';

import '../tusede/servicios/servicio_datos_club.dart';
import 'actividades_baja_socio.dart';

/// Los cobros nuevos agrupan sus conceptos mediante operacion_cobro.
class AnulacionCobroSocio {
  static bool esCobro(Map<String, dynamic> data) =>
      (data['operacion_cobro'] is String &&
          (data['operacion_cobro'] as String).isNotEmpty) ||
      (data['tipo'] == 'ingreso' &&
          data['categoria'] == 'Cuotas' &&
          data['socio_id'] is String);

  static List<String> meses(Map<String, dynamic> data) {
    final raw = data['meses_correspondientes'];
    final valores = raw is List && raw.isNotEmpty
        ? raw
        : [data['mes_correspondiente']];
    return valores
        .whereType<String>()
        .where((m) => RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(m))
        .toSet()
        .toList()
      ..sort();
  }

  static Future<void> anular({
    required String movimientoId,
    required String operacionId,
    required String socioId,
    required String mes,
    required String motivo,
  }) async {
    final user = ServicioDatosClub.usuarioAuthActual;
    if (user == null ||
        motivo.trim().isEmpty ||
        operacionId.isEmpty ||
        socioId.isEmpty) {
      throw StateError('Faltan datos para identificar el cobro.');
    }
    final db = ServicioDatosClub.firestore;
    final movimientos = ServicioDatosClub.movimientos;
    final auditoria = ServicioDatosClub.auditoriaSocios;
    final consulta = await movimientos
        .where('operacion_cobro', isEqualTo: operacionId)
        .get(const GetOptions(source: Source.server));
    if (consulta.docs.isEmpty ||
        consulta.docs.length > 100 ||
        !consulta.docs.any((d) => d.id == movimientoId)) {
      throw StateError(
        'El cobro cambió. Actualizá la lista antes de continuar.',
      );
    }
    final reemplazos = {for (final d in consulta.docs) d.id: movimientos.doc()};
    final socioRef = ServicioDatosClub.socios.doc(socioId);
    final operacionAnulacion = auditoria.doc().id;
    await db.runTransaction((tx) async {
      final socio = await tx.get(socioRef);
      final original = await tx.get(auditoria.doc(operacionId));
      final leidos = <DocumentSnapshot<Map<String, dynamic>>>[];
      for (final d in consulta.docs) {
        leidos.add(await tx.get(d.reference));
      }
      final datos = socio.data();
      final registro = original.data();
      if (datos == null ||
          registro == null ||
          registro['accion'] != 'cobro' ||
          registro['socio_id'] != socioId) {
        throw StateError('No se encontró la auditoría original del cobro.');
      }
      final pendientes = mesesCobroAnulados(datos).toSet();
      if (pendientes.contains(mes)) {
        throw StateError('Ese mes ya está pendiente de cobro.');
      }
      final afectados = <DocumentSnapshot<Map<String, dynamic>>>[];
      for (final d in leidos) {
        final m = d.data();
        if (m == null ||
            m['operacion_cobro'] != operacionId ||
            m['socio_id'] != socioId) {
          throw StateError('El cobro cambió. Actualizá la lista.');
        }
        final periodos = meses(m);
        if (periodos.isEmpty) {
          throw StateError('Hay un concepto sin meses identificados.');
        }
        if (periodos.contains(mes)) afectados.add(d);
      }
      if (!afectados.any((d) => d.id == movimientoId)) {
        throw StateError('El mes ya no pertenece a este movimiento.');
      }

      final ultimo = (datos['ultimo_mes_pago'] ?? '').toString();
      if (!RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(ultimo) ||
          mes.compareTo(ultimo) > 0) {
        throw StateError('El período de la ficha no coincide con el cobro.');
      }
      // Se conserva el límite de meses procesados. Los meses anulados se
      // cobran primero sin volver a cobrar meses posteriores ya pagados.
      pendientes.add(mes);
      final pendientesGuardados = pendientes.toList()..sort();
      final cambios = <String, dynamic>{
        'meses_cobro_anulados': pendientesGuardados,
        'ultima_anulacion_cobro': operacionAnulacion,
      };
      final ahora = DateTime.now();
      cambios['al_dia'] = primerMesPendiente({
        ...datos,
        ...cambios,
      }, ahora).isAfter(DateTime(ahora.year, ahora.month));
      tx.update(socioRef, cambios);

      for (final d in afectados) {
        final m = d.data()!;
        final periodos = meses(m);
        final sobrantes = periodos.where((p) => p != mes).toList();
        final monto = m['monto'];
        if (monto is! num || !monto.isFinite || monto < 0) {
          throw StateError('El importe del concepto no es válido.');
        }
        final importeAnulado =
            (monto.toDouble() / periodos.length * 100).round() / 100;
        final reemplazo = reemplazos[d.id]!;
        tx.set(auditoria.doc('anulacion_${d.id}'), {
          'accion': 'anulacion_cobro',
          'movimiento_id': d.id,
          'operacion_cobro': operacionId,
          'operacion_anulacion': operacionAnulacion,
          'socio_id': socioId,
          'mes_anulado': mes,
          'monto_anulado': importeAnulado,
          'motivo': motivo.trim(),
          'usuario_uid': user.uid,
          'usuario_email': user.email ?? '',
          'fecha': FieldValue.serverTimestamp(),
          if (sobrantes.isNotEmpty) 'movimiento_reemplazo_id': reemplazo.id,
        });
        tx.set(ServicioDatosClub.movimientosEliminados.doc(d.id), {
          ...m,
          'motivo_eliminacion': motivo.trim(),
          'usuario_auth_uid': user.uid,
          'usuario_auth_email': user.email ?? '',
          'fecha_eliminacion': FieldValue.serverTimestamp(),
          'mes_anulado': mes,
          'monto_anulado': importeAnulado,
          'operacion_anulacion': operacionAnulacion,
        });
        tx.delete(d.reference);
        if (sobrantes.isNotEmpty) {
          final concepto = (m['concepto'] ?? '').toString().replaceFirst(
            RegExp(r'Cobro de \d+ mes\(es\)'),
            'Cobro de ${sobrantes.length} mes(es)',
          );
          tx.set(reemplazo, {
            ...m,
            'monto': ((monto.toDouble() - importeAnulado) * 100).round() / 100,
            'concepto': concepto,
            'mes_correspondiente': sobrantes.last,
            'meses_correspondientes': sobrantes,
            'movimiento_reemplazado_id': d.id,
          });
        }
      }
    });
  }
}
