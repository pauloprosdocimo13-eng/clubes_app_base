"""Personaliza build/web después de compilar lib/main_guemes.dart para Hostinger."""
from pathlib import Path
import hashlib
import json
import re
import shutil
import struct

raiz = Path(__file__).resolve().parents[1]
web = raiz / "build/web"
if not (web / "main.dart.js").exists():
    raise SystemExit("Primero compilar: flutter build web --release --target lib/main_guemes.dart --base-href /")
logo = raiz / "assets/icon/icono_guemes.png"
shutil.copy2(logo, web / "guemes_logo.png")
shutil.copy2(raiz / "assets/logo_guemes_navidad.png", web / "guemes_splash_logo.png")
ancho, alto = struct.unpack(">II", logo.read_bytes()[16:24])
p = web / "index.html"
s = p.read_text(encoding="utf-8")
s = s.replace("TuSede", "Club Martín Güemes")
s = s.replace("Plataforma de gestión para clubes e instituciones.", "Noticias, deportes y servicios para los socios.")
s = s.replace('src="tusede_logo.svg"', 'src="guemes_logo.png"')
s = s.replace('class="tusede-logo"\n        src="guemes_logo.png"', 'class="tusede-logo"\n        id="guemes-splash-logo"\n        src="guemes_logo.png"')
s = s.replace("Gestión para clubes e instituciones", "Club Martín Güemes")
s = re.sub(r'href="icons/Icon-192.png[^"]*"', 'href="guemes_logo.png"', s)
s = re.sub(r'href="favicon.png[^"]*"', 'href="guemes_logo.png"', s)
s = s.replace("#0b1f27", "#210805").replace("#20584f", "#9c1c15").replace("#07151c", "#100403").replace("#b7f6cc", "#ffffff")
s = s.replace("width: min(76vw, 560px)", "width: min(48vw, 180px)").replace("width: min(86vw, 430px)", "width: min(48vw, 180px)")
if "guemes-festive" not in s:
    estilo_festivo = """
    .guemes-festive {
      display: flex;
      flex-direction: column;
      align-items: center;
      gap: 4px;
      max-width: 100%;
      margin-top: 16px;
      padding: 11px 18px;
      box-sizing: border-box;
      border: 1px solid rgba(255, 209, 102, 0.72);
      border-radius: 16px;
      background: rgba(255, 255, 255, 0.1);
      color: #ffffff;
      text-align: center;
    }

    .guemes-festive[hidden] {
      display: none;
    }

    .guemes-festive-icons {
      color: #ffd166;
      font-size: 18px;
      letter-spacing: 8px;
      line-height: 1;
    }

    .guemes-festive strong {
      color: #ffd166;
      font-size: 13px;
      letter-spacing: 1.4px;
    }

    .guemes-festive span {
      font-size: 13px;
      line-height: 1.35;
    }
"""
    if "  </style>" not in s:
        raise SystemExit("No se encontró el cierre del estilo del splash web.")
    s = s.replace("  </style>", estilo_festivo + "  </style>", 1)

    marca = '      <div class="tusede-loader"></div>'
    saludo = """      <div class="guemes-festive" id="guemes-festive" aria-label="Felices fiestas" hidden>
        <div class="guemes-festive-icons" aria-hidden="true">✦　✧　✦</div>
        <strong>¡FELICES FIESTAS!</strong>
        <span>¡Feliz Navidad y próspero Año Nuevo!</span>
      </div>

"""
    if marca not in s:
        raise SystemExit("No se encontró el indicador de carga del splash web.")
    s = s.replace(marca, saludo + marca, 1)

    inicio_flutter = '  <script src="flutter_bootstrap.js" async></script>'
    script_festivo = """  <script id="guemes-seasonal-splash">
    const holidayDate = new Date();
    const holidaySeason = holidayDate.getMonth() === 11 ||
      (holidayDate.getMonth() === 0 && holidayDate.getDate() <= 7);
    if (holidaySeason) {
      document.getElementById("guemes-festive").hidden = false;
      document.getElementById("guemes-splash-logo").src = "guemes_splash_logo.png";
      document.getElementById("guemes-snow").hidden = false;
    }
  </script>
"""
    if inicio_flutter not in s:
        raise SystemExit("No se encontró el inicio de Flutter en la web.")
    s = s.replace(inicio_flutter, script_festivo + inicio_flutter, 1)

# La imagen de temporada y la nevada solo se activan en diciembre y hasta el 7 de enero.
if "#guemes-snow" not in s:
    estilos_nieve = """
    .tusede-splash-content {
      position: relative;
      z-index: 2;
    }

    #guemes-snow {
      position: absolute;
      inset: 0;
      overflow: hidden;
      pointer-events: none;
      z-index: 1;
    }

    #guemes-snow[hidden] {
      display: none;
    }

    .guemes-snowflake {
      position: absolute;
      top: -10vh;
      color: rgba(255, 255, 255, 0.82);
      line-height: 1;
      text-shadow: 0 0 8px rgba(255, 255, 255, 0.4);
      animation: guemes-snowfall linear infinite;
    }

    @keyframes guemes-snowfall {
      0% { transform: translate3d(0, -5vh, 0) rotate(0deg); }
      100% { transform: translate3d(24px, 115vh, 0) rotate(240deg); }
    }
"""
    if "  </style>" not in s:
        raise SystemExit("No se encontró el cierre del estilo para agregar la nevada.")
    s = s.replace("  </style>", estilos_nieve + "  </style>", 1)

if 'id="guemes-splash-logo"' not in s:
    s = s.replace(
        'class="tusede-logo"\n        src="guemes_logo.png"',
        'class="tusede-logo"\n        id="guemes-splash-logo"\n        src="guemes_logo.png"',
        1,
    )

if 'id="guemes-snow"' not in s:
    copos = []
    for i in range(20):
        izquierda = (i * 47 + 9) % 100
        duracion = 8 + (i * 7 % 10)
        demora = i * 3 % duracion
        tamano = 10 + (i * 5 % 13)
        opacidad = 0.45 + (i % 5) * 0.1
        copos.append(
            f'<span class="guemes-snowflake" style="left:{izquierda}%;animation-duration:{duracion}s;animation-delay:-{demora}s;font-size:{tamano}px;opacity:{opacidad:.2f}">❄</span>'
        )
    nieve = '    <div id="guemes-snow" aria-hidden="true" hidden>\n      ' + "\n      ".join(copos) + '\n    </div>\n'
    splash = '<div id="splash" aria-hidden="true">'
    if splash not in s:
        raise SystemExit("No se encontró el splash web para agregar la nevada.")
    s = s.replace(splash, splash + "\n" + nieve, 1)

# Actualiza también el HTML si se prepara dos veces sin recompilar Flutter.
script_festivo = """  <script id="guemes-seasonal-splash">
    const holidayDate = new Date();
    const holidaySeason = holidayDate.getMonth() === 11 ||
      (holidayDate.getMonth() === 0 && holidayDate.getDate() <= 7);
    if (holidaySeason) {
      document.getElementById("guemes-festive").hidden = false;
      document.getElementById("guemes-splash-logo").src = "guemes_splash_logo.png";
      document.getElementById("guemes-snow").hidden = false;
    }
  </script>
"""
patron_script = r'<script id="guemes-seasonal-splash">.*?</script>'
if re.search(patron_script, s, re.S):
    s = re.sub(patron_script, script_festivo.strip(), s, count=1, flags=re.S)
else:
    inicio_flutter = '  <script src="flutter_bootstrap.js" async></script>'
    if inicio_flutter not in s:
        raise SystemExit("No se encontró el inicio de Flutter para insertar el saludo festivo.")
    s = s.replace(inicio_flutter, script_festivo + inicio_flutter, 1)
p.write_text(s, encoding="utf-8")
p = web / "manifest.json"
manifest = json.loads(p.read_text(encoding="utf-8"))
manifest.update(name="Club Martín Güemes", short_name="Güemes", description="Noticias, deportes y servicios del Club Martín Güemes", background_color="#210805", theme_color="#d92316", icons=[{"src":"guemes_logo.png", "sizes":f"{ancho}x{alto}", "type":"image/png", "purpose":"any"}])
p.write_text(json.dumps(manifest, ensure_ascii=False, indent=2), encoding="utf-8")
# Si Flutter genera un service worker, actualizar los hashes tras personalizar.
sw = web / "flutter_service_worker.js"
if sw.exists():
    s = sw.read_text(encoding="utf-8")
    match = re.search(r"const RESOURCES = (\{.*?\});", s, re.S)
    if match:
        recursos = json.loads(match.group(1))
        for nombre in ["index.html", "manifest.json", "guemes_logo.png", "guemes_splash_logo.png"]:
            recursos[nombre] = hashlib.md5((web / nombre).read_bytes()).hexdigest()
        if "/" in recursos:
            recursos["/"] = recursos["index.html"]
        s = s[:match.start(1)] + json.dumps(recursos) + s[match.end(1):]
        sw.write_text(s, encoding="utf-8")
    elif "self.registration.unregister()" in s and not re.search(
        r"addEventListener\(\s*['\"]fetch['\"]", s
    ):
        # Flutter puede emitir únicamente un worker de desregistro.
        # No tiene un manifiesto de caché que debamos actualizar.
        print("Service worker de limpieza: se conserva sin cambios.")
    else:
        raise SystemExit("No se reconoce el service worker: revisar antes de publicar.")
print("Web de Güemes preparada en", web)
