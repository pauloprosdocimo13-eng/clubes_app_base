enum EstadoCobro { pendiente, yaRegistrado }

/// Se evalúa dentro de la transacción, contra la ficha leída del servidor.
class ControlCobroSocio {
  static EstadoCobro validar(
    Map<String, dynamic>? actual,
    Map<String, dynamic> alAbrir,
    String operacionId,
  ) {
    if (actual == null) throw StateError('El socio ya no existe');
    if (actual['ultima_operacion_cobro'] == operacionId) {
      return EstadoCobro.yaRegistrado;
    }
    if (actual['eliminado'] == true) {
      throw StateError('El socio fue dado de baja');
    }
    for (final campo in [
      'ultimo_mes_pago',
      'meses_cobro_anulados',
      'fecha_ultimo_cobro_real',
      'ultima_operacion_cobro',
      'actividades',
      'actividad',
      'descuentos_por_actividad',
      'historial_actividades_baja',
      'primer_mes_cobro',
      'fecha_alta',
      'creado_el',
      'familia_id',
    ]) {
      if (!_iguales(actual[campo], alAbrir[campo])) {
        throw StateError(
          'La ficha o los pagos del socio cambiaron. Cerrá este formulario, revisá los movimientos y volvé a abrir el cobro',
        );
      }
    }
    return EstadoCobro.pendiente;
  }

  static bool _iguales(dynamic a, dynamic b) {
    if (a is Map && b is Map) {
      return a.length == b.length &&
          a.keys.every((k) => b.containsKey(k) && _iguales(a[k], b[k]));
    }
    if (a is List && b is List) {
      if (a.length != b.length) return false;
      for (var i = 0; i < a.length; i++) {
        if (!_iguales(a[i], b[i])) return false;
      }
      return true;
    }
    return a == b;
  }
}
