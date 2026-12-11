# Ejemplo: crea R1 + S1 + 2 PCs, los cablea, configura IPs y prueba ping.
# Requisitos: iniciar-api.bat corriendo y PT con el Script Module "PT API Bridge" conectado.

$API = 'http://localhost:54321/api'

function PT([string]$method, [string]$path, $body = $null) {
    $params = @{ Uri = "$API/$path"; Method = $method; ContentType = 'application/json' }
    if ($null -ne $body) { $params.Body = (ConvertTo-Json -InputObject $body -Depth 10) }
    try { (Invoke-RestMethod @params).value }
    catch { Write-Host "ERROR $method /$path -> $($_.ErrorDetails.Message)" -ForegroundColor Red }
}

$st = Invoke-RestMethod "$API/status"
if (-not $st.bridgeConnected) { Write-Host 'Packet Tracer no esta conectado.' -ForegroundColor Red; exit 1 }

Write-Host '1) Creando dispositivos...' -ForegroundColor Cyan
PT POST devices @{ type = 'router'; model = '2911';       x = 300; y = 100; name = 'R1' }   | Out-Null
PT POST devices @{ type = 'switch'; model = '2960-24TT';  x = 300; y = 250; name = 'S1' }   | Out-Null
PT POST devices @{ type = 'pc';     model = 'PC-PT';      x = 180; y = 400; name = 'PC1' }  | Out-Null
PT POST devices @{ type = 'pc';     model = 'PC-PT';      x = 420; y = 400; name = 'PC2' }  | Out-Null

Write-Host '2) Cableando...' -ForegroundColor Cyan
PT POST links @{ device1 = 'R1';  port1 = 'GigabitEthernet0/0'; device2 = 'S1'; port2 = 'GigabitEthernet0/1'; type = 'straight' } | Out-Null
PT POST links @{ device1 = 'PC1'; port1 = 'FastEthernet0';      device2 = 'S1'; port2 = 'FastEthernet0/1';    type = 'straight' } | Out-Null
PT POST links @{ device1 = 'PC2'; port1 = 'FastEthernet0';      device2 = 'S1'; port2 = 'FastEthernet0/2';    type = 'straight' } | Out-Null

Write-Host '3) Configurando R1 por CLI...' -ForegroundColor Cyan
$out = PT POST devices/R1/cli @{ commands = @(
    'enable',
    'configure terminal',
    'hostname R1',
    'interface GigabitEthernet0/0',
    'ip address 192.168.1.1 255.255.255.0',
    'no shutdown',
    'end',
    'show ip interface brief'
) }
$out | ForEach-Object { if (-not $_.ok) { Write-Host "  fallo: $($_.command)" -ForegroundColor Yellow } }
($out | Select-Object -Last 1).output

Write-Host '4) IPs de los PCs...' -ForegroundColor Cyan
PT POST devices/PC1/ip @{ ip = '192.168.1.10'; mask = '255.255.255.0'; gateway = '192.168.1.1' } | Out-Null
PT POST devices/PC2/ip @{ ip = '192.168.1.11'; mask = '255.255.255.0'; gateway = '192.168.1.1' } | Out-Null

Write-Host '5) Ping desde PC1 a R1 (esperando convergencia STP ~35 s)...' -ForegroundColor Cyan
Start-Sleep 35
PT POST devices/PC1/terminal @{ command = 'ping 192.168.1.1' } | Out-Null
Start-Sleep 8
(PT GET 'devices/PC1/terminal').output

Write-Host 'Listo.' -ForegroundColor Green
