#requires -Version 5.1
<#
.SYNOPSIS
    Small WinForms utility to change the LAN subnet exposed by a Huawei HiLink modem.

.DESCRIPTION
    Tested workflow for Huawei E3372 HiLink devices exposing:
      - GET  /api/webserver/SesTokInfo
      - GET  /api/dhcp/settings
      - POST /api/dhcp/settings

    The tool retrieves the modem session cookie and CSRF token, reads the current
    DHCP configuration, then sends an updated XML payload.

.NOTES
    Run with only ONE modem connected while changing its subnet.
    The modem may become temporarily unreachable immediately after a successful change.
#>

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

function Write-UiLog {
    param(
        [Parameter(Mandatory)] [System.Windows.Forms.TextBox] $LogBox,
        [Parameter(Mandatory)] [string] $Message,
        [ValidateSet('INFO','SUCCESS','WARN','ERROR')] [string] $Level = 'INFO'
    )

    $timestamp = Get-Date -Format 'HH:mm:ss'
    $line = "[$timestamp][$Level] $Message"
    $LogBox.AppendText($line + [Environment]::NewLine)
    $LogBox.SelectionStart = $LogBox.TextLength
    $LogBox.ScrollToCaret()
}

function Test-IPv4Address {
    param([Parameter(Mandatory)] [string] $Address)

    $parsed = $null
    return [System.Net.IPAddress]::TryParse($Address, [ref] $parsed) -and
           $parsed.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork
}

function Test-NetworkPrefix {
    param([Parameter(Mandatory)] [string] $Prefix)

    if ($Prefix -notmatch '^(\d{1,3})\.(\d{1,3})\.(\d{1,3})$') {
        return $false
    }

    foreach ($part in $Matches[1..3]) {
        if ([int]$part -lt 0 -or [int]$part -gt 255) {
            return $false
        }
    }

    return $true
}

function New-HuaweiSession {
    param(
        [Parameter(Mandatory)] [string] $ModemIp
    )

    if (-not (Test-IPv4Address -Address $ModemIp)) {
        throw "Invalid modem IP address: $ModemIp"
    }

    $baseUrl = "http://$ModemIp"
    $response = Invoke-WebRequest -Uri "$baseUrl/api/webserver/SesTokInfo" -UseBasicParsing
    $xml = [xml]$response.Content

    $sesInfo = [string]$xml.response.SesInfo
    $token   = [string]$xml.response.TokInfo

    if ([string]::IsNullOrWhiteSpace($sesInfo) -or [string]::IsNullOrWhiteSpace($token)) {
        throw "The modem did not return a session cookie or a CSRF token."
    }

    $cookieParts = $sesInfo -split '=', 2
    if ($cookieParts.Count -ne 2) {
        throw "Unexpected cookie format: $sesInfo"
    }

    $webSession = New-Object Microsoft.PowerShell.Commands.WebRequestSession
    $cookie = New-Object System.Net.Cookie($cookieParts[0], $cookieParts[1], '/', $ModemIp)
    $webSession.Cookies.Add($cookie)

    return [pscustomobject]@{
        BaseUrl    = $baseUrl
        WebSession = $webSession
        Headers    = @{ '__RequestVerificationToken' = $token }
    }
}


function Get-HuaweiApiErrorCode {
    param(
        [Parameter(Mandatory)] [xml] $Xml
    )

    $errorNode = $Xml.SelectSingleNode('/error')
    if ($null -eq $errorNode) {
        return $null
    }

    $codeNode = $errorNode.SelectSingleNode('code')
    if ($null -eq $codeNode) {
        return 'UNKNOWN'
    }

    return [string]$codeNode.InnerText
}

function Get-HuaweiDhcpSettings {
    param(
        [Parameter(Mandatory)] [string] $ModemIp
    )

    $session = New-HuaweiSession -ModemIp $ModemIp
    $response = Invoke-WebRequest `
        -Uri "$($session.BaseUrl)/api/dhcp/settings" `
        -WebSession $session.WebSession `
        -Headers $session.Headers `
        -UseBasicParsing

    $xml = [xml]$response.Content
    $apiErrorCode = Get-HuaweiApiErrorCode -Xml $xml
    if ($null -ne $apiErrorCode) {
        throw "The modem refused the DHCP read request. Error code: $apiErrorCode"
    }

    return [pscustomobject]@{
        DhcpIPAddress      = [string]$xml.response.DhcpIPAddress
        DhcpLanNetmask     = [string]$xml.response.DhcpLanNetmask
        DhcpStatus         = [string]$xml.response.DhcpStatus
        DhcpStartIPAddress = [string]$xml.response.DhcpStartIPAddress
        DhcpEndIPAddress   = [string]$xml.response.DhcpEndIPAddress
        DhcpLeaseTime      = [string]$xml.response.DhcpLeaseTime
        DnsStatus          = [string]$xml.response.DnsStatus
        PrimaryDns         = [string]$xml.response.PrimaryDns
        SecondaryDns       = [string]$xml.response.SecondaryDns
        RawXml             = $response.Content
    }
}

function Set-HuaweiDhcpSettings {
    param(
        [Parameter(Mandatory)] [string] $ModemIp,
        [Parameter(Mandatory)] [string] $NewNetworkPrefix
    )

    if (-not (Test-NetworkPrefix -Prefix $NewNetworkPrefix)) {
        throw "Invalid network prefix: $NewNetworkPrefix. Expected example: 192.168.9"
    }

    $session = New-HuaweiSession -ModemIp $ModemIp
    $gateway = "$($NewNetworkPrefix).1"
    $dhcpStart = "$($NewNetworkPrefix).100"
    $dhcpEnd = "$($NewNetworkPrefix).200"

    $body = @"
<?xml version="1.0" encoding="UTF-8"?>
<request>
<DhcpIPAddress>$gateway</DhcpIPAddress>
<DhcpLanNetmask>255.255.255.0</DhcpLanNetmask>
<DhcpStatus>1</DhcpStatus>
<DhcpStartIPAddress>$dhcpStart</DhcpStartIPAddress>
<DhcpEndIPAddress>$dhcpEnd</DhcpEndIPAddress>
<DhcpLeaseTime>86400</DhcpLeaseTime>
<DnsStatus>1</DnsStatus>
<PrimaryDns>$gateway</PrimaryDns>
<SecondaryDns>$gateway</SecondaryDns>
<ShowDnsSetting>1</ShowDnsSetting>
</request>
"@

    $response = Invoke-WebRequest `
        -Uri "$($session.BaseUrl)/api/dhcp/settings" `
        -Method Post `
        -WebSession $session.WebSession `
        -Headers $session.Headers `
        -ContentType 'application/xml' `
        -Body $body `
        -UseBasicParsing

    $xml = [xml]$response.Content
    $apiErrorCode = Get-HuaweiApiErrorCode -Xml $xml
    if ($null -ne $apiErrorCode) {
        throw "The modem refused the DHCP update request. Error code: $apiErrorCode"
    }

    if ([string]$xml.response -ne 'OK') {
        throw "Unexpected modem response: $($response.Content)"
    }

    return $response.Content
}

function Show-DhcpSettingsInLog {
    param(
        [Parameter(Mandatory)] [System.Windows.Forms.TextBox] $LogBox,
        [Parameter(Mandatory)] $Settings
    )

    Write-UiLog -LogBox $LogBox -Level INFO -Message "LAN address       : $($Settings.DhcpIPAddress)"
    Write-UiLog -LogBox $LogBox -Level INFO -Message "Subnet mask       : $($Settings.DhcpLanNetmask)"
    Write-UiLog -LogBox $LogBox -Level INFO -Message "DHCP range        : $($Settings.DhcpStartIPAddress) -> $($Settings.DhcpEndIPAddress)"
    Write-UiLog -LogBox $LogBox -Level INFO -Message "Lease time        : $($Settings.DhcpLeaseTime) seconds"
    Write-UiLog -LogBox $LogBox -Level INFO -Message "Primary DNS       : $($Settings.PrimaryDns)"
    Write-UiLog -LogBox $LogBox -Level INFO -Message "Secondary DNS     : $($Settings.SecondaryDns)"
}

# --- GUI ---------------------------------------------------------------------
$form = New-Object System.Windows.Forms.Form
$form.Text = 'Huawei E3372 HiLink - Subnet changer'
$form.StartPosition = 'CenterScreen'
$form.Size = New-Object System.Drawing.Size(760, 560)
$form.MinimumSize = New-Object System.Drawing.Size(760, 560)
$form.MaximizeBox = $false

$labelIntro = New-Object System.Windows.Forms.Label
$labelIntro.Location = New-Object System.Drawing.Point(18, 16)
$labelIntro.Size = New-Object System.Drawing.Size(710, 44)
$labelIntro.Text = 'Connect only the dongle to modify. Changing the LAN address may temporarily disconnect the modem.'
$form.Controls.Add($labelIntro)

$labelModemIp = New-Object System.Windows.Forms.Label
$labelModemIp.Location = New-Object System.Drawing.Point(18, 74)
$labelModemIp.Size = New-Object System.Drawing.Size(150, 20)
$labelModemIp.Text = 'Current modem IP:'
$form.Controls.Add($labelModemIp)

$textModemIp = New-Object System.Windows.Forms.TextBox
$textModemIp.Location = New-Object System.Drawing.Point(180, 71)
$textModemIp.Size = New-Object System.Drawing.Size(160, 23)
$textModemIp.Text = '192.168.8.1'
$form.Controls.Add($textModemIp)

$labelPrefix = New-Object System.Windows.Forms.Label
$labelPrefix.Location = New-Object System.Drawing.Point(18, 110)
$labelPrefix.Size = New-Object System.Drawing.Size(150, 20)
$labelPrefix.Text = 'New network prefix:'
$form.Controls.Add($labelPrefix)

$textPrefix = New-Object System.Windows.Forms.TextBox
$textPrefix.Location = New-Object System.Drawing.Point(180, 107)
$textPrefix.Size = New-Object System.Drawing.Size(160, 23)
$textPrefix.Text = '192.168.9'
$form.Controls.Add($textPrefix)

$labelExample = New-Object System.Windows.Forms.Label
$labelExample.Location = New-Object System.Drawing.Point(355, 110)
$labelExample.Size = New-Object System.Drawing.Size(360, 20)
$labelExample.Text = 'Example: 192.168.9 creates gateway 192.168.9.1'
$form.Controls.Add($labelExample)

$buttonRead = New-Object System.Windows.Forms.Button
$buttonRead.Location = New-Object System.Drawing.Point(18, 154)
$buttonRead.Size = New-Object System.Drawing.Size(160, 34)
$buttonRead.Text = 'Read configuration'
$form.Controls.Add($buttonRead)

$buttonApply = New-Object System.Windows.Forms.Button
$buttonApply.Location = New-Object System.Drawing.Point(194, 154)
$buttonApply.Size = New-Object System.Drawing.Size(160, 34)
$buttonApply.Text = 'Apply change'
$form.Controls.Add($buttonApply)

$buttonOpenCurrent = New-Object System.Windows.Forms.Button
$buttonOpenCurrent.Location = New-Object System.Drawing.Point(370, 154)
$buttonOpenCurrent.Size = New-Object System.Drawing.Size(160, 34)
$buttonOpenCurrent.Text = 'Open Web interface'
$form.Controls.Add($buttonOpenCurrent)

$buttonClear = New-Object System.Windows.Forms.Button
$buttonClear.Location = New-Object System.Drawing.Point(546, 154)
$buttonClear.Size = New-Object System.Drawing.Size(160, 34)
$buttonClear.Text = 'Clear log'
$form.Controls.Add($buttonClear)

$logBox = New-Object System.Windows.Forms.TextBox
$logBox.Location = New-Object System.Drawing.Point(18, 210)
$logBox.Size = New-Object System.Drawing.Size(688, 290)
$logBox.Multiline = $true
$logBox.ScrollBars = 'Vertical'
$logBox.ReadOnly = $true
$logBox.Font = New-Object System.Drawing.Font('Consolas', 9)
$form.Controls.Add($logBox)

$buttonRead.Add_Click({
    try {
        Write-UiLog -LogBox $logBox -Message 'Reading DHCP configuration...'
        $settings = Get-HuaweiDhcpSettings -ModemIp $textModemIp.Text.Trim()
        Show-DhcpSettingsInLog -LogBox $logBox -Settings $settings
        Write-UiLog -LogBox $logBox -Level SUCCESS -Message 'Read completed.'
    }
    catch {
        Write-UiLog -LogBox $logBox -Level ERROR -Message $_.Exception.Message
    }
})

$buttonApply.Add_Click({
    $modemIp = $textModemIp.Text.Trim()
    $prefix  = $textPrefix.Text.Trim()

    if (-not (Test-IPv4Address -Address $modemIp)) {
        [System.Windows.Forms.MessageBox]::Show('Invalid modem IP address.', 'Error', 'OK', 'Error') | Out-Null
        return
    }

    if (-not (Test-NetworkPrefix -Prefix $prefix)) {
        [System.Windows.Forms.MessageBox]::Show('Invalid network prefix. Example: 192.168.9', 'Error', 'OK', 'Error') | Out-Null
        return
    }

    $targetGateway = "$($prefix).1"
    $confirmation = [System.Windows.Forms.MessageBox]::Show(
        "The modem LAN address will change from $modemIp to $targetGateway.`r`n`r`nConnect only the dongle to modify. Continue?",
        'Confirmation',
        'YesNo',
        'Warning'
    )

    if ($confirmation -ne [System.Windows.Forms.DialogResult]::Yes) {
        Write-UiLog -LogBox $logBox -Level WARN -Message 'Update cancelled by user.'
        return
    }

    try {
        Write-UiLog -LogBox $logBox -Message "Applying network $($prefix).0/24..."
        [void](Set-HuaweiDhcpSettings -ModemIp $modemIp -NewNetworkPrefix $prefix)
        Write-UiLog -LogBox $logBox -Level SUCCESS -Message 'The modem returned OK.'
        Write-UiLog -LogBox $logBox -Level WARN -Message "Unplug and reconnect the dongle. New Web interface: http://$targetGateway"
        $textModemIp.Text = $targetGateway

        [System.Windows.Forms.MessageBox]::Show(
            "Update accepted.`r`n`r`nUnplug and reconnect the dongle.`r`nNew address: http://$targetGateway",
            'Success',
            'OK',
            'Information'
        ) | Out-Null
    }
    catch {
        Write-UiLog -LogBox $logBox -Level ERROR -Message $_.Exception.Message
    }
})

$buttonOpenCurrent.Add_Click({
    try {
        $modemIp = $textModemIp.Text.Trim()
        if (-not (Test-IPv4Address -Address $modemIp)) {
            throw 'Invalid modem IP address.'
        }
        Start-Process "http://$modemIp"
    }
    catch {
        Write-UiLog -LogBox $logBox -Level ERROR -Message $_.Exception.Message
    }
})

$buttonClear.Add_Click({
    $logBox.Clear()
})

Write-UiLog -LogBox $logBox -Message 'Ready. Start by reading the current configuration.'
[void]$form.ShowDialog()
