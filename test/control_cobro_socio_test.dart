import 'package:flutter_test/flutter_test.dart';
import '../lib/servicios/control_cobro_socio.dart';

void main() {
  final inicial = <String, dynamic>{
    'ultimo_mes_pago': '2026-10',
    'actividades': ['Cuota Social'],
    'descuentos_por_actividad': {'Cuota Social': 100},
  };
  test('permite ficha actual y conserva una beca sin importe', () {
    expect(
      ControlCobroSocio.validar({...inicial}, inicial, 'a'),
      EstadoCobro.pendiente,
    );
  });
  test('segundo cobro desde la misma ficha desactualizada se rechaza', () {
    final pagado = {
      ...inicial,
      'ultimo_mes_pago': '2026-11',
      'ultima_operacion_cobro': 'a',
    };
    expect(
      () => ControlCobroSocio.validar(pagado, inicial, 'b'),
      throwsStateError,
    );
  });
  test('reintento de la misma operación reconoce pago confirmado', () {
    final pagado = {
      ...inicial,
      'ultimo_mes_pago': '2026-11',
      'ultima_operacion_cobro': 'a',
    };
    expect(
      ControlCobroSocio.validar(pagado, inicial, 'a'),
      EstadoCobro.yaRegistrado,
    );
  });
  test('nuevo adelanto con ficha actualizada es permitido', () {
    final pagado = {
      ...inicial,
      'ultimo_mes_pago': '2026-11',
      'ultima_operacion_cobro': 'a',
    };
    expect(
      ControlCobroSocio.validar(pagado, pagado, 'b'),
      EstadoCobro.pendiente,
    );
  });
  test('rechaza socio eliminado o inexistente', () {
    expect(
      () => ControlCobroSocio.validar(null, inicial, 'a'),
      throwsStateError,
    );
    expect(
      () => ControlCobroSocio.validar(
        {...inicial, 'eliminado': true},
        inicial,
        'a',
      ),
      throwsStateError,
    );
  });
  test('cambio de actividad o beca obliga a revisar antes de cobrar', () {
    expect(
      () => ControlCobroSocio.validar(
        {
          ...inicial,
          'actividades': ['Futbol'],
        },
        inicial,
        'a',
      ),
      throwsStateError,
    );
    expect(
      () => ControlCobroSocio.validar(
        {
          ...inicial,
          'descuentos_por_actividad': {'Cuota Social': 0},
        },
        inicial,
        'a',
      ),
      throwsStateError,
    );
  });
  test('notas internas no invalidan el cobro', () {
    expect(
      ControlCobroSocio.validar(
        {...inicial, 'notas_internas': 'Nueva nota'},
        inicial,
        'a',
      ),
      EstadoCobro.pendiente,
    );
  });
}
