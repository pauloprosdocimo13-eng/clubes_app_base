const functions = require('firebase-functions/v1');
const {getAuth} = require('firebase-admin/auth');
const {getFirestore, FieldValue} = require('firebase-admin/firestore');

// Solo Güemes. Las contraseñas se envían a Firebase Auth y nunca a Firestore.
exports.restablecerClaveGuemes = functions.region('southamerica-east1')
  .runWith({timeoutSeconds: 30, maxInstances: 5})
  .https.onRequest(async (req, res) => {
    res.set('Access-Control-Allow-Origin', '*');
    res.set('Access-Control-Allow-Methods', 'POST, OPTIONS');
    res.set('Access-Control-Allow-Headers', 'Authorization, Content-Type');
    res.set('Cache-Control', 'no-store');
    if (req.method === 'OPTIONS') return res.status(204).send('');
    if (req.method !== 'POST') return res.status(405).json({error: 'metodo'});
    const proyecto = process.env.GCLOUD_PROJECT || process.env.GOOGLE_CLOUD_PROJECT;
    if (proyecto !== 'club-guemes-2') return res.status(403).json({error: 'acceso'});

    const header = req.get('Authorization') || '';
    if (!/^Bearer [^ ]+$/.test(header)) return res.status(401).json({error: 'sesion'});
    const auth = getAuth();
    let identidad;
    try {
      identidad = await auth.verifyIdToken(header.slice(7), true);
    } catch {
      return res.status(401).json({error: 'sesion'});
    }
    const edad = Math.floor(Date.now() / 1000) - identidad.auth_time;
    if (typeof identidad.email !== 'string' || identidad.email.includes('/') ||
        !Number.isFinite(edad) || edad < 0 || edad > 300) {
      return res.status(401).json({error: 'reautenticar'});
    }

    const email = typeof req.body?.email === 'string' ? req.body.email.trim() : '';
    const clave = req.body?.clave;
    if (!email || email.includes('/') || typeof clave !== 'string' ||
        clave.length < 8 || clave.length > 128) {
      return res.status(400).json({error: 'datos'});
    }
    const db = getFirestore();
    try {
      const [actor, destino] = await Promise.all([
        db.collection('permisos_admin').doc(identidad.email).get(),
        db.collection('permisos_admin').doc(email).get(),
      ]);
      const perfil = actor.data();
      if (!perfil || perfil.rol !== 'admin' || (perfil.activo ?? true) !== true) {
        return res.status(403).json({error: 'acceso'});
      }
      if (!destino.exists) return res.status(404).json({error: 'usuario'});
      const cuenta = await auth.getUserByEmail(email);
      const auditoria = db.collection('auditoria_claves_admin').doc();
      await auditoria.create({
        accion: 'restablecer', estado: 'iniciado', actor_uid: identidad.uid,
        destino_uid: cuenta.uid, fecha: FieldValue.serverTimestamp(),
      });
      try {
        await auth.updateUser(cuenta.uid, {password: clave});
      } catch (e) {
        await auditoria.update({estado: 'fallido'}).catch(() => {});
        if (e.code === 'auth/invalid-password') return res.status(400).json({error: 'datos'});
        throw e;
      }
      await auditoria.update({estado: 'completado'}).catch(() => {
        console.error('No se pudo completar la auditoría de restablecimiento.');
      });
      return res.status(200).json({ok: true});
    } catch (e) {
      if (e.code === 'auth/user-not-found') return res.status(404).json({error: 'usuario'});
      // No registrar el cuerpo ni el error del SDK, que podrían contener datos sensibles.
      return res.status(503).json({error: 'servicio'});
    }
  });
