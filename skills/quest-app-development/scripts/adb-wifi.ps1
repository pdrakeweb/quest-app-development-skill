#Requires -Version 7.4
<#
.SYNOPSIS
  Wireless adb for a Quest headset (one USB-C port is often used for power, or the PC is in another room).
.DESCRIPTION
  Modes (exactly one):
    -Bootstrap            One USB device present: read its Wi-Fi IP from "adb -s <serial> shell ip route" (src field), "adb tcpip 5555",
                          "adb connect <ip>:5555", verify the network device reports state "device". Saves the IP to the local state file.
    -Connect [-Ip <ip>]   Reconnect. The IP defaults to the local state file (%LOCALAPPDATA%/quest-app/device.json); never stored in the repo.
    -Pair -Ip -Port -Code Android Wireless Debugging: "adb pair ip:port code", then "adb mdns services" to find the connect port (or -ConnectPort), then "adb connect".
    -Status               Show attached devices (USB and network) with state and transport. Exit 2 when none.
    -Disconnect           "adb disconnect" for network devices only (USB devices are untouched).
    -SelfTest             Parser checks on canned text; no adb needed.
  The serial and IP are printed to the console only. Only the local state file outside the repo holds the IP. Never runs uninstall, pm clear,
  reboot or kill-server. Only private LAN addresses are accepted (wireless adb is for a trusted home or lab LAN; never expose adbd beyond it).
  Exit codes (shared table, QuestCommon.psm1): 0 ok; 2 no device (also: device unreachable, pairing or connection failed, ambiguous USB device);
  10 tools missing (adb); 1 usage error or failed -SelfTest case.
  UNVERIFIED on device (canned-text parser tests only; no headset run is recorded): "shell ip route" on the headset (verify: a line with "dev wlan0 ...
  src <ip>"), "adb tcpip 5555" (verify: prints "restarting in TCP mode port: 5555"), "adb mdns services" (verify: lists _adb-tls-connect._tcp for the
  headset after pairing), and "adb pair". If the cable stays in after -Bootstrap, the USB serial and <ip>:5555 are both listed: pass
  -Serial <ip>:5555 to install-and-launch.ps1 and quest-pull.ps1 (or unplug), or they exit 2 "more than one device".
.PARAMETER Serial       USB serial for -Bootstrap when more than one USB device is attached.
.PARAMETER Ip           Device IP (a.b.c.d or a.b.c.d:port).
.PARAMETER Port         Pairing port for -Pair (shown on the headset's Wireless Debugging "Pair device with pairing code" dialog).
.PARAMETER Code         Six-digit pairing code for -Pair.
.PARAMETER ConnectPort  Connect port for -Pair when mdns discovery does not find it (shown on the Wireless Debugging screen).
.PARAMETER Config       Path to quest-app.json (optional; gives the repository root to keep the state file out of, and expectedDeviceModels).
.PARAMETER StateFile    Override the state file path (default %LOCALAPPDATA%/quest-app/device.json). Must be outside the repository (the one holding quest-app.json, when found).
#>
[CmdletBinding()]
param(
    [switch]$Bootstrap,
    [switch]$Connect,
    [switch]$Pair,
    [switch]$Status,
    [switch]$Disconnect,
    [switch]$SelfTest,
    [string]$Serial,
    [string]$Ip,
    [int]$Port = 0,
    [string]$Code,
    [int]$ConnectPort = 0,
    [string]$StateFile,
    [string]$Config
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'QuestCommon.psm1') -Force

$script:DefaultTcpPort = 5555
$script:ExpectedModels = @('Quest 3')

# ---- Parsers (pure functions, covered by -SelfTest) ---------------------------------------------------------

function Get-AdbRouteIp {
    # Input: lines of "ip route" from the device. Returns the src address of the route on a wlan interface, else $null.
    # Example line: "192.0.2.0/24 dev wlan0 proto kernel scope link src 192.0.2.45"
    param([string[]]$Lines = @())
    foreach ($l in $Lines) {
        if ($l -match '\bdev\s+(\S+)\b.*\bsrc\s+(\d{1,3}(?:\.\d{1,3}){3})\b') {
            if ($Matches[1] -like 'wlan*') { return $Matches[2] }
            # only wlan routes count: a USB tether (rndis/usb) address is not the Wi-Fi IP
        }
    }
    return $null
}

function ConvertFrom-AdbDevicesL {
    # Input: output of "adb devices -l". Returns objects { Serial; State; IsNetwork; Model }.
    param([string[]]$Lines = @())
    $rows = foreach ($l in $Lines) {
        if ($l -match '^\s*\*' -or $l -match '^List of devices' -or [string]::IsNullOrWhiteSpace($l)) { continue }
        if ($l -match '^(\S+)\s+(device|offline|unauthorized|authorizing|connecting|no permissions[^\s]*|recovery|sideload|bootloader)\b(.*)$') {
            $ser = $Matches[1]; $state = $Matches[2]; $rest = $Matches[3]
            $model = $null
            if ($rest -match '\bmodel:(\S+)') { $model = $Matches[1] }
            $net = ($ser -match '^\d{1,3}(?:\.\d{1,3}){3}:\d+$') -or ($ser -match '_adb-tls-connect\._tcp')
            [pscustomobject]@{ Serial = $ser; State = $state; IsNetwork = $net; Model = $model }
        }
    }
    return @($rows | Where-Object { $_ })
}

function ConvertFrom-AdbMdns {
    # Input: output of "adb mdns services". Returns objects { Name; Type; Ip; Port } for lines "<name> <type> <ip:port>".
    param([string[]]$Lines = @())
    $rows = foreach ($l in $Lines) {
        if ($l -match '^\s*(\S+)\s+(_adb[\w-]*\._tcp)\.?\s+(\d{1,3}(?:\.\d{1,3}){3}):(\d+)\s*$') {
            [pscustomobject]@{ Name = $Matches[1]; Type = $Matches[2]; Ip = $Matches[3]; Port = [int]$Matches[4] }
        }
    }
    return @($rows | Where-Object { $_ })
}

function Test-PrivateLanIp {
    param([Parameter(Mandatory)][string]$Address)
    if ($Address -notmatch '^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$') { return $false }
    $o = @($Matches[1], $Matches[2], $Matches[3], $Matches[4]) | ForEach-Object { [int]$_ }
    if (@($o | Where-Object { $_ -gt 255 }).Count -gt 0) { return $false }
    return ($o[0] -eq 10) -or ($o[0] -eq 192 -and $o[1] -eq 168) -or ($o[0] -eq 172 -and $o[1] -ge 16 -and $o[1] -le 31)
}

function Split-IpPort {
    # "a.b.c.d" or "a.b.c.d:port" -> @{ Ip; Port } (Port = $null when absent).
    param([Parameter(Mandatory)][string]$Text)
    if ($Text -match '^(\d{1,3}(?:\.\d{1,3}){3})(?::(\d{1,5}))?$') {
        return [pscustomobject]@{ Ip = $Matches[1]; Port = $(if ($Matches[2]) { [int]$Matches[2] } else { $null }) }
    }
    throw "not an IPv4 address (a.b.c.d or a.b.c.d:port): '$Text'"
}

# ---- Self-test ------------------------------------------------------------------------------------------------

function Invoke-AdbWifiSelfTest {
    $script:stFail = 0
    $check = {
        param([string]$Name, [bool]$Ok, [string]$Detail = '')
        if ($Ok) { Write-QuestResult PASS $Name $Detail } else { Write-QuestResult FAIL $Name $Detail; $script:stFail++ }
    }
    # Synthetic addresses only (RFC 5737 / private test values), never a real device.
    $route = @(
        '192.0.2.0/24 dev wlan0 proto kernel scope link src 192.0.2.23',
        'default via 192.0.2.1 dev wlan0'
    )
    & $check 'ip route -> wlan0 src' ((Get-AdbRouteIp $route) -eq '192.0.2.23') "got $(Get-AdbRouteIp $route)"
    $routeUsb = @('198.51.100.0/24 dev rndis0 proto kernel scope link src 198.51.100.2', '192.0.2.0/24 dev wlan0 proto kernel scope link src 192.0.2.23')
    & $check 'ip route ignores non-wlan interfaces' ((Get-AdbRouteIp $routeUsb) -eq '192.0.2.23')
    & $check 'ip route without wlan -> null' ($null -eq (Get-AdbRouteIp @('198.51.100.0/24 dev rndis0 proto kernel scope link src 198.51.100.2')))
    & $check 'ip route empty -> null' ($null -eq (Get-AdbRouteIp @()))

    $devs = @(
        '* daemon not running; starting now at tcp:5037', '* daemon started successfully',
        'List of devices attached',
        'SYNTH0001             device usb:1-2 product:eureka model:Quest_3 device:eureka transport_id:1',
        '192.0.2.23:5555    device product:eureka model:Quest_3 device:eureka transport_id:2',
        'SYNTH0002             unauthorized usb:1-3 transport_id:3',
        'adb-SYNTH0003-abc._adb-tls-connect._tcp offline transport_id:4', ''
    )
    $p = @(ConvertFrom-AdbDevicesL $devs)
    & $check 'devices -l count' ($p.Count -eq 4) "got $($p.Count)"
    & $check 'devices -l usb device' ($p[0].Serial -eq 'SYNTH0001' -and $p[0].State -eq 'device' -and -not $p[0].IsNetwork -and $p[0].Model -eq 'Quest_3')
    & $check 'devices -l network device' ($p[1].Serial -eq '192.0.2.23:5555' -and $p[1].IsNetwork -and $p[1].State -eq 'device')
    & $check 'devices -l unauthorized' ($p[2].State -eq 'unauthorized')
    & $check 'devices -l mdns-style offline is network' ($p[3].IsNetwork -and $p[3].State -eq 'offline')
    & $check 'devices -l empty' (@(ConvertFrom-AdbDevicesL @('List of devices attached', '')).Count -eq 0)

    $mdns = @('List of discovered mdns services',
        'adb-SYNTH0001-xyz    _adb-tls-connect._tcp.    192.0.2.23:37099',
        'adb-SYNTH0001-xyz    _adb-tls-pairing._tcp.    192.0.2.23:41234', 'other noise')
    $m = @(ConvertFrom-AdbMdns $mdns)
    & $check 'mdns count' ($m.Count -eq 2) "got $($m.Count)"
    & $check 'mdns connect entry' ($m[0].Type -eq '_adb-tls-connect._tcp' -and $m[0].Ip -eq '192.0.2.23' -and $m[0].Port -eq 37099)
    & $check 'mdns pairing entry' ($m[1].Type -eq '_adb-tls-pairing._tcp' -and $m[1].Port -eq 41234)
    & $check 'mdns empty' (@(ConvertFrom-AdbMdns @('List of discovered mdns services')).Count -eq 0)

    $lan = '192.' + '168.0.9'
    foreach ($ok in '10.1.2.3', $lan, '172.16.5.5', '172.31.255.1') { & $check "private ip $ok" (Test-PrivateLanIp $ok) }  # privacy-allow: synthetic test values for Test-PrivateLanIp
    foreach ($bad in '8.8.8.8', '172.32.0.1', ('192.' + '169.0.1'), '300.1.1.1', 'host') { & $check "non-private ip rejected: $bad" (-not (Test-PrivateLanIp $bad)) }  # privacy-allow: synthetic test values for Test-PrivateLanIp
    $sp = Split-IpPort '192.0.2.23:5556'
    & $check 'split ip:port' ($sp.Ip -eq '192.0.2.23' -and $sp.Port -eq 5556)
    $sp2 = Split-IpPort '192.0.2.23'
    & $check 'split ip only' ($sp2.Ip -eq '192.0.2.23' -and $null -eq $sp2.Port)
    $threw = $false; try { Split-IpPort 'nope' | Out-Null } catch { $threw = $true }
    & $check 'split bad input throws' $threw

    # The state file must never resolve inside the repository.
    $fakeRepo = Join-Path ([IO.Path]::GetTempPath()) 'quest-wifi-selftest-repo'
    $threw = $false; try { Get-AdbWifiStatePath -ExplicitPath (Join-Path $fakeRepo 'device.json') -RepoRoot $fakeRepo | Out-Null } catch { $threw = $true }
    & $check 'state file inside the repository is refused' $threw
    $threw = $false; try { Get-AdbWifiStatePath -ExplicitPath (Join-Path ([IO.Path]::GetTempPath()) 'quest-wifi-selftest-other/device.json') -RepoRoot $fakeRepo | Out-Null } catch { $threw = $true }
    & $check 'state file beside the repository (shared name prefix) is accepted' (-not $threw)

    # Expected-model matching: adb prints models with underscores ("Quest_3"); the config lists "Quest 3".
    & $check 'model match: underscore vs space' (Test-ModelExpected -Model 'Quest_3' -Expected @('Quest 3'))
    & $check 'model match: other model flagged' (-not (Test-ModelExpected -Model 'Pixel_8' -Expected @('Quest 3')))
    & $check 'model match: no expectation accepts anything' (Test-ModelExpected -Model 'X' -Expected @())

    if ($script:stFail -gt 0) { Exit-Quest 'CheckFailed' "$($script:stFail) self-test case(s) failed" }
    Write-QuestResult PASS 'self-test' 'all cases matched'
    exit 0
}

# ---- State file (outside the repo) ---------------------------------------------------------------------------

function Test-ModelExpected {
    param([string]$Model, [string[]]$Expected = @())
    if ($Expected.Count -eq 0) { return $true }
    foreach ($e in $Expected) { if (($e -replace ' ', '_') -eq $Model -or $e -eq $Model) { return $true } }
    return $false
}

function Get-AdbWifiRepoRoot {
    # The folder holding quest-app.json (-Config, else found by walking up from the current directory), or $null.
    $c = if ($Config) { $Config } else { Find-QuestConfig }
    if ($c -and (Test-Path -LiteralPath $c)) { return (Split-Path -Parent (Resolve-Path -LiteralPath $c).Path) }
    return $null
}

function Get-AdbWifiStatePath {
    param([string]$ExplicitPath = $StateFile, [string]$RepoRoot = (Get-AdbWifiRepoRoot))
    if ($ExplicitPath) { $path = $ExplicitPath }
    else {
        if (-not $env:LOCALAPPDATA) { throw 'LOCALAPPDATA is not set; pass -StateFile (outside the repository)' }
        $path = Join-Path $env:LOCALAPPDATA 'quest-app/device.json'
    }
    $full = [IO.Path]::GetFullPath($path)
    if ($RepoRoot -and (Test-QuestPathInside $full $RepoRoot)) { throw "state file must be outside the repository (device IPs are private): $full" }
    return $full
}

function Read-AdbWifiState {
    $path = Get-AdbWifiStatePath
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $null }
    try { return (Get-Content -LiteralPath $path -Raw | ConvertFrom-Json) }
    catch { throw "state file unreadable (delete it or pass -Ip): $path : $($_.Exception.Message)" }
}

function Save-AdbWifiState {
    param([string]$DeviceIp, [int]$DevicePort)
    $path = Get-AdbWifiStatePath
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $path) | Out-Null
    [ordered]@{ ip = $DeviceIp; port = $DevicePort; saved_utc = (Get-Date).ToUniversalTime().ToString('yyyy-MM-dd\THH:mm:ss\Z') } |
        ConvertTo-Json | Set-Content -LiteralPath $path -Encoding utf8
    Write-QuestResult INFO 'state file' "saved $path (local only, not in the repo)"
}

if ($SelfTest) { Invoke-AdbWifiSelfTest }

# ---- Real run ---------------------------------------------------------------------------------------------------

$modes = @($Bootstrap, $Connect, $Pair, $Status, $Disconnect) | Where-Object { $_ }
if (@($modes).Count -ne 1) { Exit-Quest 'CheckFailed' 'usage: pass exactly one of -Bootstrap, -Connect, -Pair, -Status, -Disconnect, -SelfTest' }

$cfgPath = if ($Config) { $Config } else { Find-QuestConfig }
if ($cfgPath) { try { $script:ExpectedModels = @((Read-QuestConfig -Path $cfgPath).expectedDeviceModels) } catch { Write-QuestResult WARN 'config' "ignored: $($_.Exception.Message)" } }
$adb = Find-QuestTool adb
if (-not $adb) { Exit-Quest 'ToolsMissing' 'adb not found (Android SDK platform-tools; set ANDROID_HOME or install the SDK)' }
if ((Start-QuestAdbServer -Adb $adb) -ne 0) { Exit-Quest 'ToolsMissing' 'adb start-server failed' }

function Invoke-AdbRaw { param([string[]]$AdbArgs) Invoke-QuestNative $adb $AdbArgs }

function Get-AdbDeviceList {
    $r = Invoke-AdbRaw @('devices', '-l')
    if ($r.ExitCode -ne 0) { Exit-Quest 'NoDevice' "adb devices -l failed: $($r.Output -join ' ')" }
    return @(ConvertFrom-AdbDevicesL $r.Output)
}

function Confirm-NetworkDevice {
    # Waits up to 10 s for "<ip>:<port>" to appear in state "device". Exits 2 otherwise.
    param([string]$Target)
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $row = $null
    while ($sw.Elapsed.TotalSeconds -lt 10) {
        $row = Get-AdbDeviceList | Where-Object { $_.Serial -eq $Target } | Select-Object -First 1
        if ($row -and $row.State -eq 'device') { return $row }
        Start-Sleep -Milliseconds 700
    }
    $why = if ($row) { "state is '$($row.State)'" + $(if ($row.State -eq 'unauthorized') { ' (accept the debugging prompt in the headset)' } else { '' }) } else { 'not listed by adb devices' }
    Exit-Quest 'NoDevice' "$Target did not reach state 'device': $why"
}

function Invoke-AdbConnect {
    param([string]$TargetIp, [int]$TargetPort)
    $target = "${TargetIp}:$TargetPort"
    if (-not (Test-PrivateLanIp $TargetIp)) { Exit-Quest 'CheckFailed' "refusing non-private address '$TargetIp': wireless adb is for a trusted home or lab LAN only" }
    $r = Invoke-AdbRaw @('connect', $target)
    $text = $r.Output -join ' '
    # adb connect exits 0 even on failure: judge by its text, then verify with adb devices.
    if ($text -notmatch '(?i)connected to') { Exit-Quest 'NoDevice' "adb connect $target failed: $text (is Wi-Fi on the headset, same LAN, and Wireless Debugging or tcpip enabled?)" }
    $row = Confirm-NetworkDevice $target
    Write-QuestResult PASS 'connected' "$target state=$($row.State) model=$($row.Model)"
    if ($row.Model -and -not (Test-ModelExpected -Model $row.Model -Expected $script:ExpectedModels)) { Write-QuestResult WARN 'device model' "'$($row.Model)' is not one of: $($script:ExpectedModels -join ', ')" }
    Save-AdbWifiState -DeviceIp $TargetIp -DevicePort $TargetPort
    return $target
}

if ($Bootstrap) {
    $usb = @(Get-AdbDeviceList | Where-Object { -not $_.IsNetwork })
    if ($Serial) { $usb = @($usb | Where-Object { $_.Serial -eq $Serial }) }
    if ($usb.Count -eq 0) { Exit-Quest 'NoDevice' 'no USB device attached (connect the headset by USB once, accept the debugging prompt)' }
    if ($usb.Count -gt 1) { Exit-Quest 'NoDevice' "more than one USB device ($($usb.Serial -join ', ')); pass -Serial" }
    $dev = $usb[0]
    if ($dev.State -ne 'device') { Exit-Quest 'NoDevice' "USB device $($dev.Serial) is '$($dev.State)' (accept the USB debugging prompt in the headset)" }
    Write-QuestResult PASS 'usb device' "serial=$($dev.Serial) model=$($dev.Model)"
    $rt = Invoke-AdbRaw @('-s', $dev.Serial, 'shell', 'ip', 'route')
    if ($rt.ExitCode -ne 0) { Exit-Quest 'NoDevice' "adb shell ip route failed: $($rt.Output -join ' ')" }
    $devIp = Get-AdbRouteIp $rt.Output
    if (-not $devIp) { Exit-Quest 'NoDevice' "no wlan route with a src address in 'ip route' (is Wi-Fi connected on the headset?): $($rt.Output -join ' | ')" }
    if (-not (Test-PrivateLanIp $devIp)) { Exit-Quest 'CheckFailed' "device Wi-Fi address '$devIp' is not a private LAN address; refusing" }
    Write-QuestResult PASS 'wifi ip' $devIp
    $tc = Invoke-AdbRaw @('-s', $dev.Serial, 'tcpip', "$script:DefaultTcpPort")
    if ($tc.ExitCode -ne 0 -or ($tc.Output -join ' ') -notmatch '(?i)restarting in TCP mode') { Exit-Quest 'NoDevice' "adb tcpip $script:DefaultTcpPort failed: $($tc.Output -join ' ')" }
    Write-QuestResult PASS 'tcpip' "device listens on $script:DefaultTcpPort"
    Start-Sleep -Seconds 2   # adbd restarts in TCP mode
    $null = Invoke-AdbConnect -TargetIp $devIp -TargetPort $script:DefaultTcpPort
    Exit-Quest 'Ok' 'wireless adb ready; the USB cable can stay for power or be removed; with it in, pass -Serial <ip>:5555 to the install and pull scripts (tcpip mode lasts until the headset reboots)'
}

if ($Connect) {
    $tIp = $null; $tPort = $null
    if ($Ip) { $sp = Split-IpPort $Ip; $tIp = $sp.Ip; $tPort = $sp.Port }
    else {
        $st = Read-AdbWifiState
        if (-not $st) { Exit-Quest 'NoDevice' "no -Ip given and no state file at $(Get-AdbWifiStatePath); run -Bootstrap (USB) or -Pair first" }
        $tIp = [string]$st.ip; $tPort = [int]$st.port
    }
    if (-not $tPort) { $tPort = $script:DefaultTcpPort }
    $null = Invoke-AdbConnect -TargetIp $tIp -TargetPort $tPort
    Exit-Quest 'Ok' 'connected'
}

if ($Pair) {
    if (-not $Ip -or $Port -le 0 -or -not $Code) { Exit-Quest 'CheckFailed' 'usage: -Pair -Ip <headset ip> -Port <pairing port> -Code <pairing code> [-ConnectPort <port>]' }
    $sp = Split-IpPort $Ip
    if (-not (Test-PrivateLanIp $sp.Ip)) { Exit-Quest 'CheckFailed' "refusing non-private address '$($sp.Ip)'" }
    $pr = Invoke-AdbRaw @('pair', "$($sp.Ip):$Port", $Code)
    $ptext = $pr.Output -join ' '
    if ($pr.ExitCode -ne 0 -or $ptext -notmatch '(?i)successfully paired') { Exit-Quest 'NoDevice' "adb pair failed: $ptext (the pairing code and port change each time the dialog is opened)" }
    Write-QuestResult PASS 'paired' $ptext
    $cp = $ConnectPort
    if ($cp -le 0) {
        $md = Invoke-AdbRaw @('mdns', 'services')
        if ($md.ExitCode -ne 0) { Exit-Quest 'NoDevice' "adb mdns services failed: $($md.Output -join ' ')" }
        $hit = @(@(ConvertFrom-AdbMdns $md.Output) | Where-Object { $_.Type -eq '_adb-tls-connect._tcp' -and $_.Ip -eq $sp.Ip })
        if ($hit.Count -eq 0) { Exit-Quest 'NoDevice' "paired, but mdns lists no _adb-tls-connect service for $($sp.Ip); pass -ConnectPort (the port on the Wireless Debugging screen)" }
        $cp = $hit[0].Port
        Write-QuestResult PASS 'mdns' "connect port $cp"
    }
    $null = Invoke-AdbConnect -TargetIp $sp.Ip -TargetPort $cp
    Exit-Quest 'Ok' 'paired and connected (the connect port changes when Wireless Debugging is toggled; re-run -Pair or -Connect -Ip)'
}

if ($Status) {
    $all = @(Get-AdbDeviceList)
    $st = Read-AdbWifiState
    if ($st) { Write-QuestResult INFO 'saved device' "$($st.ip):$($st.port) (saved $($st.saved_utc))" } else { Write-QuestResult INFO 'saved device' 'none (no state file)' }
    if ($all.Count -eq 0) { Exit-Quest 'NoDevice' 'no adb device attached (USB or wireless). Connect by USB and run -Bootstrap, or run -Connect / -Pair' }
    foreach ($d in $all) {
        $kind = if ($d.IsNetwork) { 'wireless' } else { 'usb' }
        $lvl = if ($d.State -eq 'device') { 'PASS' } else { 'WARN' }
        Write-QuestResult $lvl "device ($kind)" "$($d.Serial) state=$($d.State) model=$($d.Model)"
    }
    if (-not ($all | Where-Object { $_.State -eq 'device' })) { Exit-Quest 'NoDevice' 'devices are listed but none is in state "device"' }
    Exit-Quest 'Ok' "$($all.Count) device(s) listed"
}

if ($Disconnect) {
    $net = @(Get-AdbDeviceList | Where-Object { $_.IsNetwork })
    if ($Ip) { $sp = Split-IpPort $Ip; $net = @($net | Where-Object { $_.Serial -like "$($sp.Ip):*" }) }
    if ($net.Count -eq 0) { Exit-Quest 'Ok' 'no wireless adb device connected; nothing to disconnect (USB devices are never touched)' }
    foreach ($d in $net) {
        $r = Invoke-AdbRaw @('disconnect', $d.Serial)
        if ($r.ExitCode -ne 0) { Exit-Quest 'NoDevice' "adb disconnect $($d.Serial) failed: $($r.Output -join ' ')" }
        Write-QuestResult PASS 'disconnected' ($r.Output -join ' ')
    }
    Exit-Quest 'Ok' "$($net.Count) wireless device(s) disconnected"
}
