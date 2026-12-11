# PT API: API REST para controlar Cisco Packet Tracer 9

```
 curl / PowerShell / Claude ──HTTP──▶ pt-api.ps1 (localhost:54321) ◀──polling── bridge.htm ──IPC──▶ Packet Tracer
                                                                     (Script Module dentro de PT)
```

No requiere instalar nada: el servidor es PowerShell y el puente usa la API IPC oficial de PT.

Sirve para crear y configurar topologías de red desde scripts: agregar dispositivos, cablearlos, enviar comandos IOS, asignar IP y hacer ping. También permite que un asistente de IA arme laboratorios automáticamente.

*English summary: a local REST API (PowerShell `HttpListener`) and a JavaScript Script Module running inside Cisco Packet Tracer 9. Together they let you create devices, links, IOS CLI configuration, IP settings and pings through HTTP requests. A command queue is relayed to Packet Tracer's IPC by polling. The API listens on localhost only and blocks browser-origin requests.*

## Instalación (una sola vez)

1. Abre Packet Tracer → **Extensions → Scripting → New PT Script Module**.
2. Pestaña **General**:
   - ID: `com.telematica.ptapi`, Name: `PT API Bridge`
   - Startup: **On Startup**
   - Security Privileges: marca **todos** (la API necesita leer y modificar la red, la GUI y los archivos).
3. Pestaña **Script Engine**: borra el archivo de ejemplo, pulsa **Import** y elige
   `packet-tracer-module\main.js`.
4. Pestaña **Custom Interfaces**: pulsa **Import** y elige `packet-tracer-module\bridge.htm`.
   El nombre debe quedar exactamente `bridge.htm`.
5. Guarda el módulo como `PTAPI.pts`, por ejemplo en `Documentos\Cisco Packet Tracer 9.0.0\extensions\`.
6. **Extensions → Scripting → Configure PT Script Modules** → **Add** → elige `PTAPI.pts` → **Start**.

Aparece una ventanita "PT API Bridge". Debe quedar abierta: si la cierras se corta la conexión.

## Uso diario

1. Doble clic en `iniciar-api.bat`.
2. Abre Packet Tracer. La ventanita debe decir **Conectado**.
3. Verifica: `Invoke-RestMethod http://localhost:54321/api/status` → `bridgeConnected: true`.
4. Prueba completa: `powershell -ExecutionPolicy Bypass -File ejemplo-topologia.ps1`.

## Endpoints

Todas las respuestas tienen la forma `{ "ok": true, "value": ... }` o `{ "ok": false, "error": "..." }`.

| Método | Ruta | Body (JSON) |
|---|---|---|
| GET | `/api/status` | |
| GET | `/api/catalog` | tipos de dispositivo y de cable |
| GET | `/api/devices?ports=1` | |
| GET | `/api/devices/{nombre}` | detalle con puertos, IP y enlaces |
| POST | `/api/devices` | `{type, model, x, y, name}` |
| DELETE | `/api/devices/{nombre}` | |
| POST | `/api/devices/{nombre}/rename` | `{name}` |
| POST | `/api/devices/{nombre}/move` | `{x, y}` |
| POST | `/api/devices/{nombre}/power` | `{on}` |
| POST | `/api/devices/{nombre}/cli` | `{commands: [...], mode}`: IOS en routers/switches, devuelve la salida |
| POST | `/api/devices/{nombre}/ip` | `{ip, mask, gateway, port}`: PCs/servidores |
| POST | `/api/devices/{nombre}/dhcp` | `{on, port}` |
| POST | `/api/devices/{nombre}/terminal` | `{command}`: Command Prompt de un PC (ping, ipconfig…) |
| GET | `/api/devices/{nombre}/terminal` | lee la salida acumulada (`?clear=0` para no borrarla) |
| GET | `/api/links` | |
| POST | `/api/links` | `{device1, port1, device2, port2, type}` |
| POST | `/api/links/delete` | `{device, port}` |
| POST | `/api/file/new` · `/api/file/open` · `/api/file/save` | `{path}` |
| POST | `/api/eval` | `{code}`: JavaScript arbitrario con acceso a `ipc` |
| POST | `/api/call` | `{fn, args}`: llama a cualquier función de `__ptapi` |

**Tipos de dispositivo:** `router`, `switch`, `multilayerswitch`, `hub`, `pc`, `laptop`, `server`, `printer`,
`accesspoint`, `wirelessrouter`, `cloud`, `ipphone`, `asa`… (o el número del enum).
**Modelos comunes:** `2911`, `1941`, `ISR4331`, `2960-24TT`, `3560-24PS`, `PC-PT`, `Server-PT`, `Laptop-PT`.
**Cables:** `straight`, `cross`, `rollover`, `fiber`, `serial`, `console`, `auto`…

### Ejemplos

```powershell
$api = 'http://localhost:54321/api'
Invoke-RestMethod "$api/devices" -Method Post -ContentType application/json -Body '{"type":"router","model":"2911","x":200,"y":150,"name":"R1"}'
Invoke-RestMethod "$api/devices/R1/cli" -Method Post -ContentType application/json -Body '{"commands":["enable","show version"]}'
Invoke-RestMethod "$api/eval" -Method Post -ContentType application/json -Body '{"code":"ipc.network().getDeviceCount()"}'
```

## Seguridad

- Solo escucha en `localhost`; no es accesible desde otras máquinas.
- Las rutas `/api/*` rechazan cualquier petición que venga de un navegador (cabecera `Origin`),
  así una página web no puede controlar tu PT mientras el servidor está activo.
- `/api/eval` ejecuta código arbitrario dentro de PT. Cierra el servidor cuando no lo uses.

## Problemas comunes

| Síntoma | Causa probable |
|---|---|
| `503 Packet Tracer no esta conectado` | PT cerrado, módulo detenido o ventanita cerrada |
| La ventanita dice "Sin servidor" | `iniciar-api.bat` no está corriendo |
| `422` con "permission"/"privilege" | faltan privilegios en la pestaña General del módulo |
| `addLink` falla | nombre de puerto incorrecto: mira `GET /api/devices/{nombre}` |
| `504 timeout` | PT ocupado o bloqueado por un diálogo modal |

## Autor

Jhonier Antonio Mena Walteros, Ingeniería Electrónica, UPTC Sogamoso. Proyecto de la asignatura de Telemática.

Cisco y Packet Tracer son marcas de Cisco Systems. Este proyecto no está afiliado a Cisco.
