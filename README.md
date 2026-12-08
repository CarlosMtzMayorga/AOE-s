# Age of Realms: Guerras Míticas

Videojuego **RTS (Estrategia en Tiempo Real) multijugador nativo para Android (`.apk`)**, inspirado en **Age of Empires** y **Age of Mythology**, diseñado para partidas rápidas entre familia y amigos sin campaña ni fricción: abre la app, crea o únete a una sala (por **WiFi Local LAN** o por **Internet con Código de Sala**), recolecta recursos, construye tu imperio y conquista el mapa.

---

## Características Principales

### Estética 2.5D Isométrica y HUD Táctil (Landscape)
- Orientación horizontal bloqueada (`sensorLandscape`) y pantalla completa inmersiva.
- Renderizado **2.5D isométrico nativo (Flutter Impeller/Skia a 60 FPS)** con terreno variado (praderas, bosques de pinos/cipreses, agua animada con reflejos, playas, acantilados, arbustos de bayas y vetas de oro brillantes).
- Edificios y unidades con siluetas claras, colores de estandarte por jugador, sombras suaves, humo de herrería, banderas animadas, muros conectables automáticamente, aros de selección, barras de vida, progreso de construcción y **Niebla de Guerra (Fog of War)** de 3 estados.
- HUD optimizado para pulgares: barra superior compacta de recursos y población, minimapa táctil interactivo en esquina inferior izquierda, botones rápidos (**Militares**, **Aldeano**, **Base**) y panel contextual inferior derecho.
- Efectos de sonido sintetizados incluidos (`.wav` originales sin licencias externas).

### Controles Táctiles RTS
- **Cámara:** arrastrar con 1 o 2 dedos para mover el mapa, **pellizcar (pinch-to-zoom)** con 2 dedos para acercar/alejar, o tocar/arrastrar en el **minimapa**.
- **Selección:**
  - Toque simple en unidad o edificio.
  - **Doble toque** en una unidad para seleccionar todas las del mismo tipo visibles en pantalla.
  - **Mantener presionado y arrastrar** para dibujar un recuadro de selección múltiple.
- **Órdenes contextuales:** con unidades seleccionadas, toque simple en terreno (mover), bosque/bayas/oro (recolectar), obra o edificio dañado (construir/reparar) o enemigo (atacar), con feedback animado en pantalla.

### Mecánicas Core RTS + IA
- **3 Recursos:** Madera, Alimento y Oro/Piedra (los aldeanos transportan y entregan recursos al Centro Urbano).
- **Edificios:**
  - `Centro Urbano` (entrena Aldeanos, punto de entrega y defensa con flechas).
  - `Casa` (+5 límite de población, hasta 60).
  - `Cuartel` (entrena **Hoplitas** y unidad mítica **Minotauro** con daño en área).
  - `Campo Militar` (entrena **Arqueros** y **Jinetes**).
  - `Herrería` (4 mejoras: *Forja de Bronce*, *Escudos Reforzados*, *Hachas y Picos*, *Flechas de Fuego*).
  - `Torre Defensiva` (disparo automático a enemigos cercanos).
  - `Muro` (barrera defensiva conectable en línea).
- **Bots IA deterministas:** agrega hasta 3 bots (*Fácil*, *Normal*, *Difícil*) en Escaramuza Solo, WiFi LAN o Sala Online.

### Multijugador Dual (WiFi Local + Internet con Código)
- **Simulación determinista por comandos (Lockstep 20 ticks/s):** solo se envían órdenes ligeras en turnos de 100 ms (~60 bytes por orden), ideal para datos móviles 4G/5G.
- **Modo 1 — WiFi Local (LAN):**
  - El anfitrión abre un servidor WebSocket integrado en su propio celular (puerto `45678`) y anuncia la sala por **UDP Broadcast** (puerto `45677`) usando `WifiManager.MulticastLock` nativo en Android.
  - Los demás jugadores tocan **WiFi Local (LAN)** y se unen con **un toque** sin escribir IPs (incluye respaldo por IP directa). Funciona incluso compartiendo datos con un Hotspot móvil.
- **Modo 2 — Online con Código de Sala (ej. `AOE-742`):**
  - Micro-servidor Node.js desacoplado incluido en `/server`, listo para desplegar gratis en **Render**, **Railway** o cualquier VPS por `WSS` (puerto 443), atravesando NAT y redes móviles 4G/5G.
- **Lobby Unificado:** nombre, color de estandarte, equipos (Todos contra todos o 2v2 / humanos vs IA), selección de mapa (*Valle Dorado*, *Ríos Gemelos*, *Paso de Titanes*) y modo *Inicio Rápido*.

---

## Arquitectura del Proyecto

```text
AOEs/
├── app/                              # Cliente nativo Android (Flutter / Dart 3)
│   ├── android/                      # Config Android (Landscape, MulticastLock, permisos, iconos)
│   ├── assets/
│   │   ├── images/                   # Arte de menú y launcher icon
│   │   └── audio/                    # Efectos de sonido .wav
│   ├── lib/
│   │   ├── engine/                   # Simulación RTS determinista pura (sin dependencia UI)
│   │   │   ├── models.dart           # Stats de unidades, edificios, mejoras y mapas
│   │   │   ├── commands.dart         # Comandos serializables para lockstep
│   │   │   ├── rng.dart              # PRNG determinista Mulberry32
│   │   │   ├── game_map.dart         # Generador de mapas 48x48 y pathfinding A*
│   │   │   ├── entities.dart         # Entidades runtime y VFX
│   │   │   ├── ai_controller.dart    # IA determinista (Fácil / Normal / Difícil)
│   │   │   └── simulation.dart       # Motor principal, combate, economía y Fog of War
│   │   ├── network/                  # Capa de red desacoplada
│   │   │   ├── transport.dart        # Interfaz GameSessionTransport y LobbyState
│   │   │   ├── offline_transport.dart# Escaramuza local
│   │   │   ├── lan_transport.dart    # Descubrimiento UDP + Host/Cliente WiFi LAN
│   │   │   └── online_transport.dart # Cliente WebSocket Online por Código de Sala
│   │   ├── renderer/                 # Motor gráfico 2.5D isométrico (60 FPS)
│   │   │   ├── iso_camera.dart       # Proyección isométrica, pan, zoom y culling
│   │   │   └── iso_world_painter.dart# Renderizado 2.5D de terreno, unidades, edificios y niebla
│   │   ├── audio/                    # SoundManager con throttling
│   │   └── ui/                       # Pantallas Home, Lobby Unificado, GameScreen y Minimap
│   └── test/                         # Pruebas unitarias de motor, LAN y UI
├── server/                           # Micro-servidor Relay / Matchmaking Online (Node.js)
│   ├── index.js                      # Salas privadas AOE-XXX y turnos lockstep
│   ├── Dockerfile                    # Contenedor listo para producción
│   ├── render.yaml                   # Despliegue gratuito en 1 clic en Render
│   └── test/server.test.js           # Prueba end-to-end WebSocket
├── scripts/
│   ├── build_apk.ps1                 # Script Windows para compilar el .apk Release
│   └── generate_sfx.js               # Generador procedural de efectos de sonido .wav
└── .github/workflows/build-apk.yml   # CI: pruebas + compilación automática del .apk en GitHub
```

---

## Cómo Obtener / Compilar el Archivo `.apk` para Android

### Opción A — Descarga Automática desde GitHub Actions (Sin instalar Android Studio)
Cada `push` a la rama `main` ejecuta automáticamente `.github/workflows/build-apk.yml`:
1. Abre tu repositorio en GitHub -> pestaña **Actions**.
2. Selecciona el último workflow **Build Android APK & Test** completado en verde.
3. En la sección **Artifacts**, descarga **`AgeOfRealms-Android-APK`**.
4. Descomprime `app-release.apk`, pásalo a tu celular (WhatsApp, Drive o USB) e instálalo activando *"Instalar apps de orígenes desconocidos"*.

> También puedes lanzar el workflow manualmente con **Run workflow** e ingresar tu `server_url` (`wss://tu-app.onrender.com`) para que el `.apk` ya traiga tu servidor online preconfigurado.

### Opción B — Compilación Local en Windows
Requisitos:
- **Flutter SDK** (`>= 3.24`)
- **JDK 17** y **Android SDK** (instalando Android Studio y ejecutando `flutter doctor --android-licenses`)

Luego ejecuta desde la raíz del repositorio en PowerShell:
```powershell
.\scripts\build_apk.ps1
```
O preconfigurando tu servidor Online dentro del `.apk`:
```powershell
.\scripts\build_apk.ps1 -ServerUrl "wss://tu-servidor.onrender.com"
```
El instalable quedará listo en: `dist/AgeOfRealms-v1.0.0.apk`.

---

## Configuración de Red Multijugador

### 1. WiFi Local (LAN) — Sin configuración extra
1. Todos los celulares deben estar en la misma red WiFi (o conectados al **Hotspot / Zona WiFi** de uno de los teléfonos).
2. Un jugador toca **WiFi Local (LAN) -> Crear Sala WiFi**.
3. Los demás tocan **WiFi Local (LAN)**: la sala aparecerá automáticamente en la lista (UDP) para unirse con un toque. Si el router bloquea broadcasts UDP, introduce la IP mostrada en la esquina superior del lobby del anfitrión.

### 2. Por Internet (Código de Sala `AOE-123`)
Para jugar a distancia (en distintas casas o con datos móviles 4G/5G), despliega la carpeta `/server` gratuitamente:

#### Despliegue gratuito en Render (2 minutos)
1. Crea una cuenta en [render.com](https://render.com) -> **New +** -> **Web Service**.
2. Conecta este repositorio `CarlosMtzMayorga/AOE-s`.
3. Configura:
   - **Root Directory:** `server`
   - **Build Command:** `npm install`
   - **Start Command:** `npm start`
   - **Plan:** `Free`
4. Render te dará una URL como `https://age-of-realms-relay.onrender.com`.
5. En el juego, entra a **Online (Código)** y pega `wss://age-of-realms-relay.onrender.com` (se guarda automáticamente en tu celular). ¡Listo! Crea una sala y comparte el código `AOE-XXX` por WhatsApp.

#### Prueba local del servidor `/server`
```powershell
cd server
npm install
npm start
# En otra terminal:
npm test
```

---

## Ejecutar Pruebas Automatizadas

```powershell
# Pruebas del motor RTS, determinismo, IA, LAN y pantallas (Flutter)
cd app
flutter analyze
flutter test

# Pruebas del servidor Online Relay (Node.js)
cd ..\server
npm test
```

---

## Créditos de Audio y Arte 3D
- **Sprites 3D isométricos animados (8 direcciones, Blender 3D — Aldeano, Hoplita, Arquero, Minotauro):** *"Isometric Hero"* y *"Minotaur"* por **Clint Bellanger** (proyecto Flare) — [OpenGameArt.org](https://opengameart.org/content/isometric-hero-and-heroine), licencia **CC-BY-SA 3.0**.
- **Edificios y árboles 3D isométricos (Blender 3D):** *"Isometric Medieval Buildings"* y *"Isometric Trees"* por **rubberduck** (y árboles CC0 de RedFrost / EugeneKiver / yughues) y pack de edificios medievales RTS **CC0** — [OpenGameArt.org](https://opengameart.org/content/isometric-trees-0).
- **Arbustos 3D:** *"Bushes"* por **varkalandar** — [OpenGameArt.org](https://opengameart.org/users/varkalandar), licencia **CC-BY 3.0**.
- **Rocas 3D (vetas de oro):** *"Large Rocks"* por **davidbv** — [OpenGameArt.org](https://opengameart.org/content/large-rocks), licencia **CC-BY 3.0**.
- **Música épica del menú:** *"Blackmoor Tides (Epic Pirate Battle Theme)"* por **Matthew Pablo** — [OpenGameArt.org](https://opengameart.org/content/blackmoor-tides-epic-pirate-battle-theme), licencia **CC-BY 3.0**.
- **Música tranquila de partida:** *"Woodland Fantasy"* por **Matthew Pablo** — [OpenGameArt.org](https://opengameart.org/content/woodland-fantasy), licencia **CC-BY 3.0**.
- **Efectos de sonido (`.wav`):** generados proceduralmente por `scripts/generate_sfx.js`.

