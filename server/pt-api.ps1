<#
  PT API - servidor REST local para controlar Cisco Packet Tracer.

  Arquitectura:
    cliente (curl / Invoke-RestMethod / Claude)  -->  http://localhost:54321/api/...
    pt-api.ps1 encola el comando como codigo JavaScript
    bridge.htm (Script Module dentro de PT) consulta /bridge/poll, ejecuta con la IPC de PT
    y devuelve el resultado en /bridge/result, que se reenvia al cliente.

  Uso:  powershell -ExecutionPolicy Bypass -File pt-api.ps1 [-Port 54321] [-TimeoutSec 30]
#>
param(
    [int]$Port = 54321,
    [int]$TimeoutSec = 30
)

$ErrorActionPreference = 'Stop'

$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add("http://localhost:$Port/")
try { $listener.Start() } catch {
    Write-Host "No se pudo abrir el puerto $Port : $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}

$queue     = New-Object 'System.Collections.Generic.Queue[object]'
$pending   = @{}            # id -> @{ ctx; deadline; code }
$nextId    = 1
$lastPoll  = [datetime]::MinValue
$utf8      = New-Object System.Text.UTF8Encoding($false)

function Write-Log($msg, $color = 'Gray') {
    Write-Host ("[{0:HH:mm:ss}] {1}" -f (Get-Date), $msg) -ForegroundColor $color
}

function Send-Response($ctx, [int]$status, [string]$body, [string]$type = 'application/json; charset=utf-8', [switch]$Cors) {
    try {
        $res = $ctx.Response
        $res.StatusCode = $status
        $res.ContentType = $type
        if ($Cors) {
            $res.Headers['Access-Control-Allow-Origin']  = '*'
            $res.Headers['Access-Control-Allow-Methods'] = 'GET, POST, OPTIONS'
            $res.Headers['Access-Control-Allow-Headers'] = 'Content-Type'
        }
        $bytes = $utf8.GetBytes($body)
        $res.ContentLength64 = $bytes.Length
        $res.OutputStream.Write($bytes, 0, $bytes.Length)
        $res.OutputStream.Close()
    } catch {
        Write-Log "Error enviando respuesta: $($_.Exception.Message)" 'DarkYellow'
    }
}

function Send-Json($ctx, [int]$status, $obj) {
    Send-Response $ctx $status (ConvertTo-Json -InputObject $obj -Depth 20 -Compress)
}

function Read-Body($ctx) {
    $sr = New-Object System.IO.StreamReader($ctx.Request.InputStream, $utf8)
    $txt = $sr.ReadToEnd(); $sr.Close()
    if ([string]::IsNullOrWhiteSpace($txt)) { return $null }
    return $txt | ConvertFrom-Json
}

# Convierte un valor de PowerShell en un literal JavaScript (JSON es JS valido)
function JsLit($v) {
    if ($null -eq $v) { return 'null' }
    return (ConvertTo-Json -InputObject $v -Depth 20 -Compress)
}

# Construye "__ptapi.fn(arg1, arg2, ...)"
function JsCall([string]$fn, [object[]]$fnArgs) {
    $parts = @(); foreach ($a in $fnArgs) { $parts += (JsLit $a) }
    return "__ptapi.$fn(" + ($parts -join ', ') + ")"
}

function Submit-Job($ctx, [string]$code) {
    $script:nextId++
    $id = $script:nextId
    $script:queue.Enqueue(@{ id = $id; code = $code })
    $script:pending[$id] = @{ ctx = $ctx; deadline = (Get-Date).AddSeconds($TimeoutSec); code = $code }
}

function Get-Prop($obj, [string]$name, $default = $null) {
    if ($null -ne $obj -and $obj.PSObject.Properties[$name]) { return $obj.$name }
    return $default
}

function Test-BridgeConnected { return ((Get-Date) - $script:lastPoll).TotalSeconds -lt 3 }

# --------------------------------------------------------------------- rutas /api
function Invoke-Api($ctx, [string]$method, [string[]]$seg) {
    $q = $ctx.Request.QueryString
    $b = $null
    if ($method -eq 'POST' -or $method -eq 'PUT') { $b = Read-Body $ctx }

    # GET /api/status
    if ($seg.Count -eq 1 -and $seg[0] -eq 'status') {
        Send-Json $ctx 200 @{ server = 'ok'; bridgeConnected = (Test-BridgeConnected); queued = $script:queue.Count; pending = $script:pending.Count; port = $Port }
        return
    }

    if (-not (Test-BridgeConnected)) {
        Send-Json $ctx 503 @{ ok = $false; error = 'Packet Tracer no esta conectado. Abre PT y verifica que el Script Module "PT API Bridge" este corriendo.' }
        return
    }

    $code = $null
    switch -regex (($method + ' ' + ($seg -join '/'))) {
        '^POST eval$'                 { $code = [string](Get-Prop $b 'code'); break }
        '^POST call$'                 { $code = JsCall (Get-Prop $b 'fn') @(Get-Prop $b 'args' @()); break }
        '^GET catalog$'               { $code = JsCall 'catalog' @(); break }
        '^GET devices$'               { $code = JsCall 'listDevices' @(($q['ports'] -eq '1' -or $q['ports'] -eq 'true')); break }
        '^POST devices$'              { $code = JsCall 'addDevice' @((Get-Prop $b 'type'), (Get-Prop $b 'model'), (Get-Prop $b 'x' 100), (Get-Prop $b 'y' 100), (Get-Prop $b 'name')); break }
        '^GET devices/[^/]+$'         { $code = JsCall 'getDevice' @($seg[1]); break }
        '^DELETE devices/[^/]+$'      { $code = JsCall 'removeDevice' @($seg[1]); break }
        '^POST devices/[^/]+/rename$' { $code = JsCall 'renameDevice' @($seg[1], (Get-Prop $b 'name')); break }
        '^POST devices/[^/]+/move$'   { $code = JsCall 'moveDevice' @($seg[1], (Get-Prop $b 'x'), (Get-Prop $b 'y')); break }
        '^POST devices/[^/]+/power$'  { $code = JsCall 'setPower' @($seg[1], (Get-Prop $b 'on' $true)); break }
        '^POST devices/[^/]+/cli$'    { $code = JsCall 'cli' @($seg[1], @(Get-Prop $b 'commands' @()), (Get-Prop $b 'mode' '')); break }
        '^POST devices/[^/]+/ip$'     { $code = JsCall 'setIp' @($seg[1], (Get-Prop $b 'port'), (Get-Prop $b 'ip'), (Get-Prop $b 'mask'), (Get-Prop $b 'gateway')); break }
        '^POST devices/[^/]+/dhcp$'   { $code = JsCall 'setDhcp' @($seg[1], (Get-Prop $b 'port'), (Get-Prop $b 'on' $true)); break }
        '^POST devices/[^/]+/terminal$' { $code = JsCall 'terminalSend' @($seg[1], (Get-Prop $b 'command')); break }
        '^GET devices/[^/]+/terminal$'  { $code = JsCall 'terminalRead' @($seg[1], ($q['clear'] -ne '0')); break }
        '^GET links$'                 { $code = JsCall 'listLinks' @(); break }
        '^POST links$'                { $code = JsCall 'addLink' @((Get-Prop $b 'device1'), (Get-Prop $b 'port1'), (Get-Prop $b 'device2'), (Get-Prop $b 'port2'), (Get-Prop $b 'type' 'auto')); break }
        '^POST links/delete$'         { $code = JsCall 'deleteLink' @((Get-Prop $b 'device'), (Get-Prop $b 'port')); break }
        '^POST file/new$'             { $code = JsCall 'fileNew' @(); break }
        '^POST file/open$'            { $code = JsCall 'fileOpen' @((Get-Prop $b 'path')); break }
        '^POST file/save$'            { $code = JsCall 'fileSave' @((Get-Prop $b 'path')); break }
    }

    if ([string]::IsNullOrWhiteSpace($code)) {
        Send-Json $ctx 404 @{ ok = $false; error = "Ruta no encontrada: $method /api/$($seg -join '/')" }
        return
    }
    Submit-Job $ctx $code
}

# --------------------------------------------------------------------- bucle principal
Write-Log "PT API escuchando en http://localhost:$Port/  (Ctrl+C para detener)" 'Cyan'
Write-Log "Esperando a que Packet Tracer se conecte..." 'Cyan'

$wasConnected = $false
$ctxTask = $listener.GetContextAsync()
try {
    while ($listener.IsListening) {
        if ($ctxTask.Wait(100)) {
            $ctx = $ctxTask.Result
            $ctxTask = $listener.GetContextAsync()
            try {
                $req = $ctx.Request
                $method = $req.HttpMethod.ToUpper()
                $seg = @($req.Url.AbsolutePath.Trim('/').Split('/') | Where-Object { $_ -ne '' } | ForEach-Object { [System.Uri]::UnescapeDataString($_) })
                $origin = $req.Headers['Origin']

                if ($method -eq 'OPTIONS') {
                    Send-Response $ctx 204 '' 'text/plain' -Cors
                }
                elseif ($seg.Count -ge 1 -and $seg[0] -eq 'bridge') {
                    # Solo el Script Module de PT. Se rechazan paginas web normales (http/https externas).
                    if ($origin -and $origin -match '^https?://' -and $origin -notmatch '^https?://localhost(:\d+)?$') {
                        Send-Response $ctx 403 '{"error":"origin no permitido"}' -Cors
                    }
                    elseif ($seg.Count -eq 2 -and $seg[1] -eq 'poll') {
                        $script:lastPoll = Get-Date
                        if (-not $wasConnected) { Write-Log "Packet Tracer conectado (origin: $origin)" 'Green'; $wasConnected = $true }
                        if ($queue.Count -gt 0) {
                            $job = $queue.Dequeue()
                            Send-Response $ctx 200 (ConvertTo-Json -InputObject $job -Compress) -Cors
                        } else {
                            Send-Response $ctx 204 '' 'text/plain' -Cors
                        }
                    }
                    elseif ($seg.Count -eq 2 -and $seg[1] -eq 'result' -and $method -eq 'POST') {
                        $b = Read-Body $ctx
                        $id = [int]$b.id
                        Send-Response $ctx 200 '{"ok":true}' -Cors
                        if ($pending.ContainsKey($id)) {
                            $p = $pending[$id]; $pending.Remove($id)
                            $resultText = [string]$b.result
                            $status = 200
                            try { if (-not ($resultText | ConvertFrom-Json).ok) { $status = 422 } } catch { $status = 500 }
                            $short = if ($p.code.Length -gt 80) { $p.code.Substring(0, 80) + '...' } else { $p.code }
                            Write-Log "#$id [$status] $short" $(if ($status -eq 200) { 'Gray' } else { 'Yellow' })
                            Send-Response $p.ctx $status $resultText
                        }
                    }
                    else { Send-Response $ctx 404 '{"error":"no encontrado"}' -Cors }
                }
                elseif ($seg.Count -ge 1 -and $seg[0] -eq 'api') {
                    # Bloquea peticiones hechas por paginas web en el navegador (proteccion CSRF).
                    if ($origin) {
                        Send-Json $ctx 403 @{ ok = $false; error = 'Las peticiones desde navegador no estan permitidas.' }
                    } else {
                        Invoke-Api $ctx $method @($seg | Select-Object -Skip 1)
                    }
                }
                elseif ($seg.Count -eq 0) {
                    Send-Response $ctx 200 "PT API activa. Prueba GET /api/status" 'text/plain; charset=utf-8'
                }
                else { Send-Json $ctx 404 @{ ok = $false; error = 'no encontrado' } }
            } catch {
                Write-Log "Error: $($_.Exception.Message)" 'Red'
                try { Send-Json $ctx 500 @{ ok = $false; error = $_.Exception.Message } } catch {}
            }
        }

        if ($wasConnected -and -not (Test-BridgeConnected)) {
            Write-Log "Packet Tracer desconectado" 'DarkYellow'; $wasConnected = $false
        }

        # Expirar peticiones sin respuesta
        $now = Get-Date
        foreach ($id in @($pending.Keys)) {
            if ($now -gt $pending[$id].deadline) {
                $p = $pending[$id]; $pending.Remove($id)
                Write-Log "#$id timeout" 'Yellow'
                Send-Json $p.ctx 504 @{ ok = $false; error = "Packet Tracer no respondio en $TimeoutSec s" }
            }
        }
    }
} finally {
    $listener.Stop(); $listener.Close()
    Write-Log "Servidor detenido" 'Cyan'
}
