import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

class ClaveCuentaGuemes {
  static Future<void> enviarEnlace(String email) =>
      FirebaseAuth.instance.sendPasswordResetEmail(email: email.trim());

  static Future<void> restablecer({
    required String email,
    required String nueva,
    required String claveAdmin,
  }) async {
    final usuario = FirebaseAuth.instance.currentUser;
    final correoAdmin = usuario?.email;
    if (usuario == null || correoAdmin == null) {
      throw StateError('Volvé a iniciar sesión.');
    }
    await usuario.reauthenticateWithCredential(
      EmailAuthProvider.credential(email: correoAdmin, password: claveAdmin),
    );
    final token = await usuario.getIdToken(true);
    if (token == null) throw StateError('Volvé a iniciar sesión.');
    final respuesta = await http.post(
      Uri.parse('https://southamerica-east1-club-guemes-2.cloudfunctions.net/restablecerClaveGuemes'),
      headers: {'Authorization': 'Bearer $token', 'Content-Type': 'application/json'},
      body: jsonEncode({'email': email, 'clave': nueva}),
    ).timeout(const Duration(seconds: 35));
    if (respuesta.statusCode == 200) return;
    if (respuesta.statusCode == 401) throw StateError('Volvé a iniciar sesión como administrador.');
    if (respuesta.statusCode == 403) throw StateError('Solo un administrador activo puede restablecer contraseñas.');
    if (respuesta.statusCode == 404) throw StateError('No se encontró la cuenta de ese usuario.');
    if (respuesta.statusCode == 400) throw StateError('La contraseña debe tener entre 8 y 128 caracteres.');
    throw StateError('El servicio no confirmó el cambio. Verificá el acceso antes de reintentar.');
  }

  static Future<void> mostrarRestablecimiento(BuildContext context, String email) =>
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _DialogoRestablecerClave(email: email),
      );

  static Future<void> cambiar(String actual, String nueva) async {
    final usuario = FirebaseAuth.instance.currentUser;
    final email = usuario?.email;
    if (usuario == null || email == null || email.isEmpty) {
      throw StateError('No hay una cuenta de correo iniciada.');
    }
    await usuario.reauthenticateWithCredential(
      EmailAuthProvider.credential(email: email, password: actual),
    );
    await usuario.updatePassword(nueva);
  }

  static String mensajeError(Object error) {
    if (error is FirebaseAuthException) {
      switch (error.code) {
        case 'wrong-password':
        case 'invalid-credential':
          return 'La contraseña actual es incorrecta.';
        case 'weak-password':
          return 'La contraseña nueva no cumple los requisitos de seguridad.';
        case 'too-many-requests':
          return 'Hubo demasiados intentos. Esperá unos minutos antes de reintentar.';
        case 'network-request-failed':
          return 'No se pudo conectar. Revisá tu conexión.';
        case 'requires-recent-login':
          return 'Volvé a iniciar sesión e intentá nuevamente.';
        default:
          return 'No se pudo completar la operación. Intentá nuevamente.';
      }
    }
    if (error is StateError) return error.message;
    if (error is TimeoutException || error is http.ClientException) {
      return 'No se pudo confirmar el cambio. Verificá el acceso antes de reintentar.';
    }
    return 'No se pudo completar la operación. Intentá nuevamente.';
  }

  static Future<void> mostrarCambio(BuildContext context) =>
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => const _DialogoCambiarClave(),
      );
}

class _DialogoCambiarClave extends StatefulWidget {
  const _DialogoCambiarClave();

  @override
  State<_DialogoCambiarClave> createState() => _DialogoCambiarClaveState();
}

class _DialogoCambiarClaveState extends State<_DialogoCambiarClave> {
  final _actual = TextEditingController();
  final _nueva = TextEditingController();
  final _confirmacion = TextEditingController();
  bool _guardando = false;
  String? _error;

  @override
  void dispose() {
    _actual.dispose();
    _nueva.dispose();
    _confirmacion.dispose();
    super.dispose();
  }

  Future<void> _guardar() async {
    if (_guardando) return;
    if (_actual.text.isEmpty || _nueva.text.length < 8 ||
        _nueva.text != _confirmacion.text || _actual.text == _nueva.text) {
      setState(() => _error = 'Ingresá la clave actual y una nueva distinta de al menos 8 caracteres. Las confirmaciones deben coincidir.');
      return;
    }
    setState(() { _guardando = true; _error = null; });
    try {
      await ClaveCuentaGuemes.cambiar(_actual.text, _nueva.text);
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.of(context).pop();
      messenger.showSnackBar(
        const SnackBar(content: Text('Contraseña actualizada.')),
      );
    } catch (e) {
      if (mounted) setState(() => _error = ClaveCuentaGuemes.mensajeError(e));
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_guardando,
    child: AlertDialog(
      title: const Text('Cambiar mi contraseña'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: _actual, obscureText: true,
              decoration: const InputDecoration(labelText: 'Contraseña actual')),
            TextField(controller: _nueva, obscureText: true,
              decoration: const InputDecoration(labelText: 'Nueva contraseña')),
            TextField(controller: _confirmacion, obscureText: true,
              decoration: const InputDecoration(labelText: 'Repetir nueva contraseña')),
            if (_error != null) Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_error!, style: const TextStyle(color: Colors.red)),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: _guardando ? null : () => Navigator.pop(context),
          child: const Text('Cancelar')),
        FilledButton(onPressed: _guardando ? null : _guardar,
          child: Text(_guardando ? 'Guardando…' : 'Guardar')),
      ],
    ),
  );
}


class _DialogoRestablecerClave extends StatefulWidget {
  final String email;
  const _DialogoRestablecerClave({required this.email});

  @override
  State<_DialogoRestablecerClave> createState() => _DialogoRestablecerClaveState();
}

class _DialogoRestablecerClaveState extends State<_DialogoRestablecerClave> {
  final _admin = TextEditingController();
  final _nueva = TextEditingController();
  final _confirmacion = TextEditingController();
  bool _guardando = false;
  String? _error;

  @override
  void dispose() {
    _admin.dispose();
    _nueva.dispose();
    _confirmacion.dispose();
    super.dispose();
  }

  Future<void> _guardar() async {
    if (_guardando) return;
    if (_admin.text.isEmpty || _nueva.text.length < 8 ||
        _nueva.text.length > 128 || _nueva.text != _confirmacion.text) {
      setState(() => _error = 'Ingresá tu clave de administrador y repetí la nueva clave del usuario (8 a 128 caracteres).');
      return;
    }
    setState(() { _guardando = true; _error = null; });
    try {
      await ClaveCuentaGuemes.restablecer(
        email: widget.email, nueva: _nueva.text, claveAdmin: _admin.text,
      );
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.of(context).pop();
      messenger.showSnackBar(const SnackBar(
        content: Text('Contraseña restablecida. Comunicá la nueva clave al usuario por un medio seguro.'),
      ));
    } catch (e) {
      if (mounted) setState(() => _error = ClaveCuentaGuemes.mensajeError(e));
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_guardando,
    child: AlertDialog(
      title: const Text('Restablecer contraseña'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Usuario: ${widget.email}'),
            const SizedBox(height: 8),
            const Text('Asigná una nueva clave y comunicala al usuario por un medio seguro.'),
            TextField(controller: _nueva, obscureText: true,
              decoration: const InputDecoration(labelText: 'Nueva clave del usuario')),
            TextField(controller: _confirmacion, obscureText: true,
              decoration: const InputDecoration(labelText: 'Repetir nueva clave')),
            TextField(controller: _admin, obscureText: true,
              decoration: const InputDecoration(labelText: 'Tu contraseña de administrador')),
            if (_error != null) Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_error!, style: const TextStyle(color: Colors.red)),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: _guardando ? null : () => Navigator.pop(context),
          child: const Text('Cancelar')),
        FilledButton(onPressed: _guardando ? null : _guardar,
          child: Text(_guardando ? 'Guardando…' : 'Restablecer')),
      ],
    ),
  );
}
