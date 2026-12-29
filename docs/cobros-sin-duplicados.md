# Cobros de cuotas: prevención de duplicados

Implementado en el padrón compartido de Güemes y TuSede.

- Al abrir el billete se requiere lectura del servidor; sin conexión no se cobra desde una ficha en caché.
- Un solo diálogo por pantalla. Mientras confirma/guarda se bloquean controles y cierre del formulario.
- Confirmación explícita de socio, período, importe y medio de pago. Advertencia para meses futuros.
- Transacción: lee el registro de la operación y el socio; compara estado del cobro con la ficha al abrir. Actualiza socio, movimientos y auditoría juntos.
- Identificador estable por formulario. Reintentos de la misma operación no agregan movimientos; después de un intento los valores quedan bloqueados para que el recibo corresponda al mismo cobro.
- Si otro cobro o cambio relevante ocurrió, se rechaza el formulario desactualizado. Se debe revisar Caja y Finanzas antes de iniciar otro.
- Primero se confirma el pago guardado; luego se ofrece emitir comprobante. Un fallo de PDF no se informa como fallo del cobro.

## Prueba manual con socio de prueba

1. Cobrar un mes y pulsar rápido varias veces: un único conjunto de movimientos y un solo mes aplicado.
2. Abrir el mismo socio en dos sesiones antes de cobrar. Confirmar en ambas: la segunda debe rechazar el estado desactualizado.
3. Abrir nuevamente tras cobrar: mostrar último cobro y advertir explícitamente si incluye meses futuros. Cancelar: no modifica nada.
4. Probar beca del 100%, descuentos y adelanto de varios meses.
5. Interrumpir conexión durante confirmación; reintentar desde el MISMO formulario: debe guardarse una sola vez o reconocer el ya guardado.
6. Cancelar descarga/compartir recibo: el pago permanece registrado. Reimprimir desde Caja y Finanzas.

Pruebas unitarias: test/control_cobro_socio_test.dart y test/descuentos_socio_test.dart.
No se modifican pagos históricos ni se corrigen automáticamente posibles duplicados anteriores.
Actualizar los clientes que usan los operadores: las versiones anteriores no incorporan estos controles. No es una nueva restricción de autorización en reglas del servidor.
